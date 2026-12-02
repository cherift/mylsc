import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:iconsax/iconsax.dart';
import 'package:latlong2/latlong.dart';

/// Type de zone (mêmes valeurs que `functions/src/gps/zones.ts`).
enum GpsZoneType {
  mine('mine', Iconsax.box, Color(0xFFF59E0B)),
  stockage('stockage', Iconsax.archive, Color(0xFF8B5CF6)),
  port('port', Iconsax.ship, Color(0xFF3B82F6)),
  authorized('authorized', Iconsax.shield_tick, Color(0xFF10B981)),
  forbidden('forbidden', Iconsax.shield_cross, Color(0xFFEF4444)),
  other('other', Iconsax.location, Color(0xFF94A3B8));

  const GpsZoneType(this.value, this.icon, this.color);

  final String value;
  final IconData icon;
  final Color color;

  String get l10nKey => 'gps.zones.type.$value';

  /// Alertes proposées par défaut : entrée en zone interdite, sortie de zone autorisée.
  bool get defaultAlertOnEnter => this == GpsZoneType.forbidden;
  bool get defaultAlertOnExit => this == GpsZoneType.authorized;

  static GpsZoneType fromString(String? value) =>
      GpsZoneType.values.firstWhere((t) => t.value == value, orElse: () => GpsZoneType.other);
}

enum GpsZoneShape {
  circle('circle'),
  polygon('polygon');

  const GpsZoneShape(this.value);

  final String value;

  static GpsZoneShape? fromString(String? value) {
    for (final s in GpsZoneShape.values) {
      if (s.value == value) return s;
    }
    return null;
  }
}

/// Zone géographique (`gps_zones/{id}`), créée dans My LSC ou importée de WhatsGPS.
class GpsZoneModel {
  const GpsZoneModel({
    required this.id,
    required this.name,
    required this.type,
    required this.shape,
    this.center,
    this.radiusM,
    this.points = const [],
    this.alertOnEnter = false,
    this.alertOnExit = false,
    this.fleetIds = const [],
    this.source = 'mylsc',
    this.isActive = true,
    this.supported = true,
    this.whatsGpsInAlarm = false,
    this.whatsGpsOutAlarm = false,
    this.speedLimitKmh,
    this.createdBy,
    this.createdByName,
    this.createdAt,
    this.updatedAt,
  });

  factory GpsZoneModel.fromJson(Map<String, dynamic> json, {required String id}) {
    return GpsZoneModel(
      id: id,
      name: json['name'] as String? ?? id,
      type: GpsZoneType.fromString(json['type'] as String?),
      shape: GpsZoneShape.fromString(json['shape'] as String?),
      center: _latLng(json['center']),
      radiusM: (json['radiusM'] as num?)?.toDouble(),
      points: ((json['points'] as List?) ?? const []).map(_latLng).whereType<LatLng>().toList(),
      alertOnEnter: json['alertOnEnter'] as bool? ?? false,
      alertOnExit: json['alertOnExit'] as bool? ?? false,
      fleetIds: (json['fleetIds'] as List?)?.whereType<String>().toList() ?? const [],
      source: json['source'] as String? ?? 'mylsc',
      isActive: json['isActive'] as bool? ?? true,
      supported: json['supported'] as bool? ?? true,
      whatsGpsInAlarm: json['whatsGpsInAlarm'] as bool? ?? false,
      whatsGpsOutAlarm: json['whatsGpsOutAlarm'] as bool? ?? false,
      speedLimitKmh: (json['speedLimitKmh'] as num?)?.toDouble(),
      createdBy: json['createdBy'] as String?,
      createdByName: json['createdByName'] as String?,
      createdAt: _date(json['createdAt']),
      updatedAt: _date(json['updatedAt']),
    );
  }

  final String id;
  final String name;
  final GpsZoneType type;

  /// null : zone WhatsGPS sans géométrie exploitable (zone administrative).
  final GpsZoneShape? shape;
  final LatLng? center;

  /// Rayon d'un cercle, en mètres.
  final double? radiusM;
  final List<LatLng> points;
  final bool alertOnEnter;
  final bool alertOnExit;

  /// Flottes concernées ; vide = tous les camions.
  final List<String> fleetIds;

  /// `mylsc` (dessinée dans l'app) ou `whatsgps` (importée, géométrie en lecture seule).
  final String source;
  final bool isActive;
  final bool supported;
  final bool whatsGpsInAlarm;
  final bool whatsGpsOutAlarm;
  final double? speedLimitKmh;
  final String? createdBy;
  final String? createdByName;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  bool get isFromWhatsGps => source == 'whatsgps';
  Color get color => type.color;

  bool get hasGeometry => switch (shape) {
        GpsZoneShape.circle => center != null && (radiusM ?? 0) > 0,
        GpsZoneShape.polygon => points.length >= 3,
        null => false,
      };

  /// Point d'ancrage de l'étiquette et du recentrage.
  LatLng? get anchor {
    if (shape == GpsZoneShape.circle) return center;
    if (points.isEmpty) return null;
    final lat = points.map((p) => p.latitude).reduce((a, b) => a + b) / points.length;
    final lon = points.map((p) => p.longitude).reduce((a, b) => a + b) / points.length;
    return LatLng(lat, lon);
  }

  /// Emprise de la zone (pour cadrer la carte).
  List<LatLng> get boundsPoints {
    if (shape == GpsZoneShape.circle && center != null && radiusM != null) {
      const distance = Distance();
      return [
        for (final bearing in const [0.0, 90.0, 180.0, 270.0]) distance.offset(center!, radiusM!, bearing),
      ];
    }
    return points;
  }

  /// Surface approximative en hectares.
  double? get areaHa {
    if (!hasGeometry) return null;
    if (shape == GpsZoneShape.circle) return math.pi * radiusM! * radiusM! / 10000;
    final lat0 = points.first.latitude * math.pi / 180;
    const m = 111320.0;
    double sum = 0;
    for (var i = 0; i < points.length; i++) {
      final a = points[i];
      final b = points[(i + 1) % points.length];
      sum += (a.longitude * m * math.cos(lat0)) * (b.latitude * m) -
          (b.longitude * m * math.cos(lat0)) * (a.latitude * m);
    }
    return sum.abs() / 2 / 10000;
  }

  /// Le point est-il dans la zone ? (même calcul que la Cloud Function, sans marge)
  bool contains(LatLng p) {
    if (!hasGeometry) return false;
    if (shape == GpsZoneShape.circle) {
      return const Distance().as(LengthUnit.Meter, center!, p) <= radiusM!;
    }
    var inside = false;
    for (var i = 0, j = points.length - 1; i < points.length; j = i++) {
      final a = points[i];
      final b = points[j];
      if ((a.latitude > p.latitude) != (b.latitude > p.latitude) &&
          p.longitude <
              (b.longitude - a.longitude) * (p.latitude - a.latitude) / (b.latitude - a.latitude) + a.longitude) {
        inside = !inside;
      }
    }
    return inside;
  }

  /// La zone s'applique-t-elle à un camion de cette flotte ?
  bool appliesToFleet(String? fleetId) => fleetIds.isEmpty || (fleetId != null && fleetIds.contains(fleetId));

  Map<String, dynamic> toJson() => {
        'name': name,
        'type': type.value,
        'shape': shape?.value,
        'center': center == null ? null : {'lat': center!.latitude, 'lon': center!.longitude},
        'radiusM': radiusM,
        'points': [
          for (final p in points) {'lat': p.latitude, 'lon': p.longitude},
        ],
        'alertOnEnter': alertOnEnter,
        'alertOnExit': alertOnExit,
        'fleetIds': fleetIds,
        'source': source,
        'isActive': isActive,
      };

  GpsZoneModel copyWith({
    String? name,
    GpsZoneType? type,
    GpsZoneShape? shape,
    LatLng? center,
    double? radiusM,
    List<LatLng>? points,
    bool? alertOnEnter,
    bool? alertOnExit,
    List<String>? fleetIds,
    bool? isActive,
  }) {
    return GpsZoneModel(
      id: id,
      name: name ?? this.name,
      type: type ?? this.type,
      shape: shape ?? this.shape,
      center: center ?? this.center,
      radiusM: radiusM ?? this.radiusM,
      points: points ?? this.points,
      alertOnEnter: alertOnEnter ?? this.alertOnEnter,
      alertOnExit: alertOnExit ?? this.alertOnExit,
      fleetIds: fleetIds ?? this.fleetIds,
      source: source,
      isActive: isActive ?? this.isActive,
      supported: supported,
      whatsGpsInAlarm: whatsGpsInAlarm,
      whatsGpsOutAlarm: whatsGpsOutAlarm,
      speedLimitKmh: speedLimitKmh,
      createdBy: createdBy,
      createdByName: createdByName,
      createdAt: createdAt,
      updatedAt: updatedAt,
    );
  }
}

/// Passage d'un camion dans une zone (`gps_zone_visits/{id}`), écrit par `syncGpsPositions`.
class GpsZoneVisitModel {
  const GpsZoneVisitModel({
    required this.id,
    required this.zoneId,
    required this.carId,
    required this.enterTime,
    this.zoneName,
    this.truckId,
    this.fleetId,
    this.immatriculation,
    this.deviceName,
    this.exitTime,
    this.durationMin,
    this.open = false,
    this.initial = false,
  });

  factory GpsZoneVisitModel.fromJson(Map<String, dynamic> json, {required String id}) {
    return GpsZoneVisitModel(
      id: id,
      zoneId: json['zoneId'] as String? ?? '',
      zoneName: json['zoneName'] as String?,
      carId: json['carId'] as String? ?? '',
      truckId: json['truckId'] as String?,
      fleetId: json['fleetId'] as String?,
      immatriculation: json['immatriculation'] as String?,
      deviceName: json['deviceName'] as String?,
      enterTime: _date(json['enterTime']) ?? DateTime.fromMillisecondsSinceEpoch(0),
      exitTime: _date(json['exitTime']),
      durationMin: (json['durationMin'] as num?)?.toInt(),
      open: json['open'] as bool? ?? false,
      initial: json['initial'] as bool? ?? false,
    );
  }

  final String id;
  final String zoneId;
  final String? zoneName;
  final String carId;
  final String? truckId;
  final String? fleetId;
  final String? immatriculation;
  final String? deviceName;
  final DateTime enterTime;
  final DateTime? exitTime;
  final int? durationMin;

  /// Camion encore dans la zone.
  final bool open;

  /// Camion déjà présent quand la zone a été créée : l'heure d'entrée réelle est antérieure.
  final bool initial;

  String get vehicleLabel => immatriculation ?? deviceName ?? carId;

  /// Durée du passage (en cours : jusqu'à maintenant).
  Duration duration([DateTime? now]) {
    if (durationMin != null && !open) return Duration(minutes: durationMin!);
    return (exitTime ?? now ?? DateTime.now()).difference(enterTime);
  }
}

LatLng? _latLng(Object? v) {
  if (v is! Map) return null;
  final lat = (v['lat'] as num?)?.toDouble();
  final lon = ((v['lon'] ?? v['lng']) as num?)?.toDouble();
  if (lat == null || lon == null) return null;
  return LatLng(lat, lon);
}

DateTime? _date(Object? value) {
  if (value is Timestamp) return value.toDate();
  if (value is DateTime) return value;
  if (value is num) return DateTime.fromMillisecondsSinceEpoch(value.toInt());
  return null;
}
