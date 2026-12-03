import 'gps_alert_model.dart';
import 'gps_device_model.dart';

/// Origine d'une statistique journalière.
enum GpsStatSource {
  /// `gps_daily`, importé chaque nuit de WhatsGPS (`mileageStaByDay.do`).
  whatsGps,

  /// Calculé dans l'app à partir de nos points `gps_tracks` (jour en cours,
  /// ou veille avant l'import de 02:00) : chiffres provisoires.
  tracks,
}

/// Statistiques d'une balise pour un jour UTC (`gps_daily/{carId}_{yyyyMMdd}`).
class GpsDailyStatModel {
  const GpsDailyStatModel({
    required this.carId,
    required this.day,
    this.truckId,
    this.fleetId,
    this.km,
    this.overSpeedCount,
    this.stopCount,
    this.source = GpsStatSource.whatsGps,
  });

  factory GpsDailyStatModel.fromJson(Map<String, dynamic> json) {
    return GpsDailyStatModel(
      carId: json['carId']?.toString() ?? '',
      day: parseDayKey(json['day'] as String?) ?? DateTime.utc(1970),
      truckId: json['truckId'] as String?,
      fleetId: json['fleetId'] as String?,
      km: (json['km'] as num?)?.toDouble(),
      overSpeedCount: (json['overSpeedCount'] as num?)?.toInt(),
      stopCount: (json['stopCount'] as num?)?.toInt(),
    );
  }

  final String carId;

  /// Jour UTC (minuit UTC ; la Guinée est en UTC+0).
  final DateTime day;
  final String? truckId;
  final String? fleetId;
  final double? km;
  final int? overSpeedCount;
  final int? stopCount;
  final GpsStatSource source;

  bool get isProvisional => source == GpsStatSource.tracks;

  Map<String, dynamic> toJson() => {
        'carId': carId,
        'day': dayKey(day),
        'truckId': truckId,
        'fleetId': fleetId,
        'km': km,
        'overSpeedCount': overSpeedCount,
        'stopCount': stopCount,
      };

  GpsDailyStatModel copyWith({double? km, int? overSpeedCount, int? stopCount, GpsStatSource? source}) {
    return GpsDailyStatModel(
      carId: carId,
      day: day,
      truckId: truckId,
      fleetId: fleetId,
      km: km ?? this.km,
      overSpeedCount: overSpeedCount ?? this.overSpeedCount,
      stopCount: stopCount ?? this.stopCount,
      source: source ?? this.source,
    );
  }

  /// `yyyyMMdd` (même format que `dayKey` des Cloud Functions).
  static String dayKey(DateTime day) {
    final d = day.toUtc();
    return '${d.year.toString().padLeft(4, '0')}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';
  }

  static DateTime? parseDayKey(String? key) {
    if (key == null || key.length != 8) return null;
    final y = int.tryParse(key.substring(0, 4));
    final m = int.tryParse(key.substring(4, 6));
    final d = int.tryParse(key.substring(6, 8));
    if (y == null || m == null || d == null) return null;
    return DateTime.utc(y, m, d);
  }
}

/// Totaux d'une balise sur la période (ligne de la « Vue d'ensemble »).
class GpsDeviceStatRow {
  const GpsDeviceStatRow({
    required this.device,
    required this.km,
    required this.overSpeedCount,
    required this.stopCount,
    required this.daysWithData,
    required this.provisional,
    this.maxOverSpeed,
    this.maxOverSpeedDuration,
  });

  final GpsDeviceModel device;
  final double km;
  final int overSpeedCount;

  /// Vitesse la plus élevée relevée dans les alarmes d'excès de vitesse (km/h).
  final double? maxOverSpeed;

  /// Durée de l'excès de vitesse à la vitesse maximale (null : non calculée).
  final Duration? maxOverSpeedDuration;
  final int stopCount;

  /// Jours de la période pour lesquels une statistique existe.
  final int daysWithData;

  /// Au moins un jour vient de nos points (chiffres provisoires).
  final bool provisional;

  bool get hasData => daysWithData > 0;
}

/// Récapitulatif des alertes d'une balise sur la période (vue « Alertes » du rapport).
class GpsAlertStatRow {
  GpsAlertStatRow({required this.device, required this.alerts}) {
    for (final a in alerts) {
      byCategory[a.category] = (byCategory[a.category] ?? 0) + 1;
    }
  }

  final GpsDeviceModel device;

  /// Alertes de la balise, les plus récentes d'abord.
  final List<GpsAlertModel> alerts;
  final Map<GpsAlertCategory, int> byCategory = {};

  int get total => alerts.length;
  int get critical => alerts.where((a) => a.critical).length;
  int get unread => alerts.where((a) => !a.isRead).length;
  DateTime? get last => alerts.isEmpty ? null : alerts.first.time;
}

/// Rapport de la période : une ligne par balise, le détail jour par jour et les alertes.
class GpsStatsReport {
  GpsStatsReport({
    required this.from,
    required this.to,
    required this.devices,
    required this.daily,
    List<GpsAlertModel> alerts = const [],
    this.alertsTruncated = false,
  }) : alerts = [...alerts]..sort((a, b) => b.time.compareTo(a.time)) {
    final byCar = <String, List<GpsDailyStatModel>>{};
    for (final s in daily) {
      byCar.putIfAbsent(s.carId, () => []).add(s);
    }
    for (final a in this.alerts) {
      final speed = a.speed;
      if (a.category != GpsAlertCategory.overspeed || a.carId == null || speed == null || speed <= 0) continue;
      final t = a.time.toUtc();
      final dayKey = '${a.carId}_${GpsDailyStatModel.dayKey(DateTime.utc(t.year, t.month, t.day))}';
      if (speed > (_maxOverSpeedByCar[a.carId!] ?? 0)) {
        _maxOverSpeedByCar[a.carId!] = speed;
        _maxOverSpeedAlertByCar[a.carId!] = a;
      }
      if (speed > (_maxOverSpeedByDay[dayKey] ?? 0)) {
        _maxOverSpeedByDay[dayKey] = speed;
        _maxOverSpeedAlertByDay[dayKey] = a;
      }
    }
    rows = [
      for (final d in devices)
        () {
          final stats = byCar[d.carId] ?? const <GpsDailyStatModel>[];
          return GpsDeviceStatRow(
            device: d,
            km: stats.fold(0.0, (sum, s) => sum + (s.km ?? 0)),
            overSpeedCount: stats.fold(0, (sum, s) => sum + (s.overSpeedCount ?? 0)),
            maxOverSpeed: _maxOverSpeedByCar[d.carId],
            maxOverSpeedDuration: _maxOverSpeedAlertByCar[d.carId]?.duration,
            stopCount: stats.fold(0, (sum, s) => sum + (s.stopCount ?? 0)),
            daysWithData: stats.length,
            provisional: stats.any((s) => s.isProvisional),
          );
        }(),
    ];
  }

  final _maxOverSpeedByCar = <String, double>{};
  final _maxOverSpeedByDay = <String, double>{};
  final _maxOverSpeedAlertByCar = <String, GpsAlertModel>{};
  final _maxOverSpeedAlertByDay = <String, GpsAlertModel>{};

  /// Durée de l'excès de vitesse le plus rapide d'une balise un jour donné.
  Duration? maxOverSpeedDurationOn(String carId, DateTime day) =>
      _maxOverSpeedAlertByDay['${carId}_${GpsDailyStatModel.dayKey(day)}']?.duration;

  /// Durée de l'excès de vitesse le plus rapide de la période (toutes balises).
  Duration? get maxOverSpeedDuration {
    GpsAlertModel? best;
    for (final a in _maxOverSpeedAlertByCar.values) {
      if (best == null || (a.speed ?? 0) > (best.speed ?? 0)) best = a;
    }
    return best?.duration;
  }

  /// Vitesse maximale des excès d'une balise un jour donné (alarmes reçues).
  double? maxOverSpeedOn(String carId, DateTime day) =>
      _maxOverSpeedByDay['${carId}_${GpsDailyStatModel.dayKey(day)}'];

  /// Vitesse maximale des excès sur toute la période, toutes balises confondues.
  double? get maxOverSpeed => _maxOverSpeedByCar.values.fold<double?>(null, (m, v) => m == null || v > m ? v : m);

  /// Premier et dernier jour UTC inclus.
  final DateTime from;
  final DateTime to;
  final List<GpsDeviceModel> devices;

  /// Statistiques jour par jour des balises de [devices].
  final List<GpsDailyStatModel> daily;
  late final List<GpsDeviceStatRow> rows;

  /// Alertes des balises de [devices] sur la période (hors alertes système).
  final List<GpsAlertModel> alerts;

  /// La limite de lecture a été atteinte : les plus anciennes alertes manquent.
  final bool alertsTruncated;

  /// Une ligne par balise ayant au moins une alerte ([category] : un seul type).
  List<GpsAlertStatRow> alertRows({GpsAlertCategory? category}) {
    final byCar = <String, List<GpsAlertModel>>{};
    for (final a in alerts) {
      if (a.carId == null || (category != null && a.category != category)) continue;
      byCar.putIfAbsent(a.carId!, () => []).add(a);
    }
    return [
      for (final d in devices)
        if (byCar[d.carId] case final list?) GpsAlertStatRow(device: d, alerts: list),
    ];
  }

  /// Nombre d'alertes par type, du plus fréquent au plus rare.
  List<(GpsAlertCategory, int)> get alertCategories {
    final counts = <GpsAlertCategory, int>{};
    for (final a in alerts) {
      counts[a.category] = (counts[a.category] ?? 0) + 1;
    }
    return [for (final e in counts.entries) (e.key, e.value)]..sort((a, b) => b.$2.compareTo(a.$2));
  }

  double get totalKm => rows.fold(0.0, (sum, r) => sum + r.km);
  int get totalOverSpeed => rows.fold(0, (sum, r) => sum + r.overSpeedCount);
  int get totalStops => rows.fold(0, (sum, r) => sum + r.stopCount);
  bool get hasData => daily.isNotEmpty;
  bool get hasProvisional => daily.any((s) => s.isProvisional);
  int get dayCount => to.difference(from).inDays + 1;
}
