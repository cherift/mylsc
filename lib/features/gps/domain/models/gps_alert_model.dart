import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:iconsax/iconsax.dart';
import 'package:latlong2/latlong.dart';

/// Catégorie d'alerte (voir `functions/src/gps/alarm_types.ts`).
enum GpsAlertCategory {
  overspeed('overspeed', Iconsax.speedometer, Color(0xFFEF4444)),
  geofenceIn('geofenceIn', Iconsax.login, Color(0xFF3B82F6)),
  geofenceOut('geofenceOut', Iconsax.logout, Color(0xFFF97316)),
  powerCut('powerCut', Iconsax.flash_slash, Color(0xFFEF4444)),
  tamper('tamper', Iconsax.danger, Color(0xFFEF4444)),
  lowBattery('lowBattery', Iconsax.battery_disable, Color(0xFFF59E0B)),
  offline('offline', Iconsax.wifi_square, Color(0xFF6B7280)),
  fatigue('fatigue', Iconsax.eye_slash, Color(0xFFF59E0B)),
  fuel('fuel', Iconsax.gas_station, Color(0xFFEF4444)),
  ignition('ignition', Iconsax.key, Color(0xFF10B981)),
  sos('sos', Iconsax.warning_2, Color(0xFFDC2626)),
  movement('movement', Iconsax.routing, Color(0xFF8B5CF6)),
  collision('collision', Iconsax.car, Color(0xFFDC2626)),
  syncFailure('syncFailure', Iconsax.cloud_cross, Color(0xFF9CA3AF)),
  other('other', Iconsax.notification, Color(0xFF9CA3AF));

  const GpsAlertCategory(this.value, this.icon, this.color);

  final String value;
  final IconData icon;
  final Color color;

  String get l10nKey => 'gps.alertCategory.$value';

  static GpsAlertCategory fromString(String? value) {
    return GpsAlertCategory.values.firstWhere(
      (c) => c.value == value,
      orElse: () => GpsAlertCategory.other,
    );
  }
}

/// Alerte GPS (`gps_alerts/{id}`) : alarme WhatsGPS ou alerte système.
class GpsAlertModel {
  const GpsAlertModel({
    required this.id,
    required this.category,
    required this.label,
    required this.time,
    this.source = 'whatsgps',
    this.alarmType,
    this.critical = false,
    this.carId,
    this.deviceName,
    this.truckId,
    this.fleetId,
    this.immatriculation,
    this.lat,
    this.lon,
    this.speed,
    this.fenceName,
    this.remark,
    this.message,
    this.isRead = false,
    this.readBy,
    this.durationSec,
    this.durationStatus,
  });

  factory GpsAlertModel.fromJson(Map<String, dynamic> json, {required String id}) {
    final time = json['time'];
    return GpsAlertModel(
      id: id,
      source: json['source'] as String? ?? 'whatsgps',
      alarmType: (json['alarmType'] as num?)?.toInt(),
      category: GpsAlertCategory.fromString(json['category'] as String?),
      label: json['label'] as String? ?? '',
      critical: json['critical'] as bool? ?? false,
      carId: json['carId'] as String?,
      deviceName: json['deviceName'] as String?,
      truckId: json['truckId'] as String?,
      fleetId: json['fleetId'] as String?,
      immatriculation: json['immatriculation'] as String?,
      lat: (json['lat'] as num?)?.toDouble(),
      lon: (json['lon'] as num?)?.toDouble(),
      speed: (json['speed'] as num?)?.toDouble(),
      fenceName: json['fenceName'] as String?,
      remark: json['remark'] as String?,
      message: json['message'] as String?,
      time: time is Timestamp ? time.toDate() : DateTime.now(),
      isRead: json['isRead'] as bool? ?? false,
      readBy: json['readBy'] as String?,
      durationSec: (json['durationSec'] as num?)?.toInt(),
      durationStatus: json['durationStatus'] as String?,
    );
  }

  final String id;
  final String source;
  final int? alarmType;
  final GpsAlertCategory category;

  /// Libellé français fourni par la Cloud Function (repli si pas de traduction).
  final String label;
  final bool critical;
  final String? carId;
  final String? deviceName;
  final String? truckId;
  final String? fleetId;
  final String? immatriculation;
  final double? lat;
  final double? lon;
  final double? speed;
  final String? fenceName;

  /// Contexte WhatsGPS : vitesse limite (excès de vitesse) ou nom de zone.
  final String? remark;
  final String? message;
  final DateTime time;
  final bool isRead;
  final String? readBy;

  /// Durée de l'alerte, calculée par les Cloud Functions (`alert_durations.ts`) :
  /// épisode d'excès de vitesse ou passage en zone.
  final int? durationSec;

  /// `pending` (en cours / pas encore calculée), `done`, `none` (sans durée).
  final String? durationStatus;

  Duration? get duration => durationSec == null ? null : Duration(seconds: durationSec!);

  /// L'épisode n'est pas terminé (camion encore en excès ou dans la zone).
  bool get durationPending => durationStatus == 'pending';

  bool get isSystem => source == 'system';
  LatLng? get position => lat != null && lon != null ? LatLng(lat!, lon!) : null;
  String get vehicleLabel => immatriculation ?? deviceName ?? '—';

  /// Vitesse limite quand l'alarme est un excès de vitesse (`remark` = "50").
  double? get speedLimit =>
      category == GpsAlertCategory.overspeed ? double.tryParse(remark ?? '') : null;

  /// Nom de zone éventuel (`fenceName`, ou `remark` « TRANSPORT TBA,206628 »).
  String? get zoneName {
    if ((fenceName ?? '').isNotEmpty) return fenceName;
    final r = remark ?? '';
    if (r.isEmpty || double.tryParse(r) != null) return null;
    return r.split(',').first.trim();
  }

  Map<String, dynamic> toJson() => {
        'source': source,
        'alarmType': alarmType,
        'category': category.value,
        'label': label,
        'critical': critical,
        'carId': carId,
        'deviceName': deviceName,
        'truckId': truckId,
        'fleetId': fleetId,
        'immatriculation': immatriculation,
        'lat': lat,
        'lon': lon,
        'speed': speed,
        'fenceName': fenceName,
        'remark': remark,
        'message': message,
        'time': Timestamp.fromDate(time),
        'isRead': isRead,
        'readBy': readBy,
      };

  GpsAlertModel copyWith({bool? isRead}) => GpsAlertModel(
        id: id,
        source: source,
        alarmType: alarmType,
        category: category,
        label: label,
        critical: critical,
        carId: carId,
        deviceName: deviceName,
        truckId: truckId,
        fleetId: fleetId,
        immatriculation: immatriculation,
        lat: lat,
        lon: lon,
        speed: speed,
        fenceName: fenceName,
        remark: remark,
        message: message,
        time: time,
        isRead: isRead ?? this.isRead,
        readBy: readBy,
      );
}
