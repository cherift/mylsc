import 'package:intl/intl.dart';

import '../../../../core/i18n/app_localizations.dart';
import '../../domain/models/gps_alert_model.dart';

/// Mise en forme commune des écrans GPS.
class GpsFormat {
  GpsFormat._();

  static final _time = DateFormat('HH:mm');
  static final _dateTime = DateFormat('dd/MM/yyyy HH:mm');
  static final _dateTimeSec = DateFormat('dd/MM HH:mm:ss');
  static final _day = DateFormat('dd/MM/yyyy');
  static final _km = NumberFormat('#,##0.0', 'fr');

  static String time(DateTime? t) => t == null ? '—' : _time.format(t.toLocal());
  static String dateTime(DateTime? t) => t == null ? '—' : _dateTime.format(t.toLocal());
  static String dateTimeSec(DateTime? t) => t == null ? '—' : _dateTimeSec.format(t.toLocal());
  static String day(DateTime? t) => t == null ? '—' : _day.format(t.toLocal());

  static String km(double? value) => value == null ? '—' : '${_km.format(value)} km';
  static String speed(double value) => '${value.round()} km/h';

  /// 2 h 05, 12 min, 3 j 4 h
  static String duration(Duration d) {
    if (d.inMinutes < 1) return '< 1 min';
    if (d.inHours < 1) return '${d.inMinutes} min';
    if (d.inDays < 1) {
      return '${d.inHours} h ${(d.inMinutes % 60).toString().padLeft(2, '0')}';
    }
    return '${d.inDays} j ${d.inHours % 24} h';
  }

  /// Durée exacte : « 45 s », « 3 min 20 s », « 1 h 05 min », « 2 j 3 h ».
  static String preciseDuration(Duration d) {
    final s = d.inSeconds;
    if (s < 60) return '$s s';
    if (d.inHours < 1) {
      final sec = s % 60;
      return sec == 0 ? '${d.inMinutes} min' : '${d.inMinutes} min ${sec.toString().padLeft(2, '0')} s';
    }
    if (d.inDays < 1) return '${d.inHours} h ${(d.inMinutes % 60).toString().padLeft(2, '0')} min';
    return '${d.inDays} j ${d.inHours % 24} h';
  }

  /// « il y a 3 min », « il y a 2 h 05 »
  static String ago(AppLocalizations l10n, DateTime? t) {
    if (t == null) return '—';
    final d = DateTime.now().difference(t);
    if (d.inSeconds < 60) return l10n.translate('gps.justNow');
    return l10n.translate('gps.ago').replaceAll('{d}', duration(d));
  }

  /// Durée d'une alerte (excès de vitesse, passage en zone) : « 4 min »,
  /// « en cours » si l'épisode n'est pas terminé, null si sans objet.
  static String? alertDuration(AppLocalizations l10n, GpsAlertModel a) {
    final d = a.duration;
    if (d != null) return preciseDuration(d);
    if (a.durationPending) return l10n.translate('gps.alerts.durationOngoing');
    return null;
  }

  /// Point cardinal à partir du cap (0 = N).
  static String heading(double dir) {
    const labels = ['N', 'NE', 'E', 'SE', 'S', 'SO', 'O', 'NO'];
    return labels[((dir % 360) / 45).round() % 8];
  }

  static String coords(double lat, double lon) =>
      '${lat.toStringAsFixed(6)}, ${lon.toStringAsFixed(6)}';
}
