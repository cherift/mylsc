import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:latlong2/latlong.dart';

import 'gps_vehicle_status.dart';

/// Dernier état connu d'une balise GPS (`gps_devices/{carId}`).
///
/// Écrit uniquement par la Cloud Function `syncGpsPositions` (chaque minute).
class GpsDeviceModel {
  const GpsDeviceModel({
    required this.carId,
    required this.name,
    required this.plate,
    required this.status,
    this.imei,
    this.groupId,
    this.groupName,
    this.activated = true,
    this.truckId,
    this.fleetId,
    this.immatriculation,
    this.numeroInterneFlotte,
    this.statusSince,
    this.lat,
    this.lon,
    this.speed = 0,
    this.dir = 0,
    this.accStatus = -1,
    this.online = false,
    this.pointTime,
    this.heartTime,
    this.staticTime,
    this.alarm = '',
    this.voltage,
    this.todayKm,
    this.totalKm,
    this.updatedAt,
    this.zoneIds = const [],
    this.zoneSince = const {},
  });

  factory GpsDeviceModel.fromJson(Map<String, dynamic> json, {String? id}) {
    return GpsDeviceModel(
      carId: id ?? json['carId'] as String? ?? '',
      imei: json['imei'] as String?,
      name: json['name'] as String? ?? '',
      plate: json['plate'] as String? ?? '',
      groupId: json['groupId']?.toString(),
      groupName: json['groupName'] as String?,
      activated: json['activated'] as bool? ?? true,
      truckId: json['truckId'] as String?,
      fleetId: json['fleetId'] as String?,
      immatriculation: json['immatriculation'] as String?,
      numeroInterneFlotte: json['numeroInterneFlotte'] as String?,
      status: GpsVehicleStatus.fromString(json['status'] as String?),
      statusSince: _date(json['statusSince']),
      lat: (json['lat'] as num?)?.toDouble(),
      lon: (json['lon'] as num?)?.toDouble(),
      speed: (json['speed'] as num?)?.toDouble() ?? 0,
      dir: (json['dir'] as num?)?.toDouble() ?? 0,
      accStatus: (json['accStatus'] as num?)?.toInt() ?? -1,
      online: json['online'] as bool? ?? false,
      pointTime: _date(json['pointTime']),
      heartTime: _date(json['heartTime']),
      staticTime: _date(json['staticTime']),
      alarm: json['alarm'] as String? ?? '',
      voltage: (json['voltage'] as num?)?.toDouble(),
      todayKm: (json['todayKm'] as num?)?.toDouble(),
      totalKm: (json['totalKm'] as num?)?.toDouble(),
      updatedAt: _date(json['updatedAt']),
      zoneIds: (json['zoneIds'] as List?)?.whereType<String>().toList() ?? const [],
      zoneSince: {
        for (final v in (json['zoneVisits'] as List?) ?? const [])
          if (v is Map && v['zoneId'] is String && _date(v['since']) != null)
            v['zoneId'] as String: _date(v['since'])!,
      },
    );
  }

  final String carId;
  final String? imei;

  /// Nom dans la console WhatsGPS, ex. `514 BL-3578-02`.
  final String name;
  final String plate;
  final String? groupId;
  final String? groupName;
  final bool activated;

  /// Camion My LSC associé (null = balise non associée).
  final String? truckId;
  final String? fleetId;
  final String? immatriculation;
  final String? numeroInterneFlotte;

  final GpsVehicleStatus status;
  final DateTime? statusSince;
  final double? lat;
  final double? lon;

  /// km/h
  final double speed;

  /// Cap en degrés (0 = nord).
  final double dir;

  /// -1 inconnu, 0 contact coupé, 1 contact mis.
  final int accStatus;
  final bool online;
  final DateTime? pointTime;
  final DateTime? heartTime;
  final DateTime? staticTime;
  final String alarm;

  /// Tension d'alimentation (V).
  final double? voltage;
  final double? todayKm;
  final double? totalKm;
  final DateTime? updatedAt;

  /// Zones (`gps_zones`) dans lesquelles se trouve le camion (G.8).
  final List<String> zoneIds;

  /// Heure d'entrée dans chaque zone, par identifiant de zone.
  final Map<String, DateTime> zoneSince;

  bool get hasPosition => lat != null && lon != null;
  LatLng? get position => hasPosition ? LatLng(lat!, lon!) : null;
  bool get isLinked => truckId != null;

  /// Libellé principal : n° interne + immatriculation My LSC, sinon nom WhatsGPS.
  String get displayName {
    if (isLinked) {
      final parts = [
        if ((numeroInterneFlotte ?? '').isNotEmpty) numeroInterneFlotte,
        if ((immatriculation ?? '').isNotEmpty) immatriculation,
      ];
      if (parts.isNotEmpty) return parts.join(' · ');
    }
    return name.isNotEmpty ? name : plate;
  }

  /// Texte utilisé par la recherche (plaque, n° interne, IMEI, nom console).
  String get searchText => [
        name,
        plate,
        imei ?? '',
        immatriculation ?? '',
        numeroInterneFlotte ?? '',
      ].join(' ').toLowerCase();

  Map<String, dynamic> toJson() => {
        'carId': carId,
        'imei': imei,
        'name': name,
        'plate': plate,
        'groupId': groupId,
        'groupName': groupName,
        'activated': activated,
        'truckId': truckId,
        'fleetId': fleetId,
        'immatriculation': immatriculation,
        'numeroInterneFlotte': numeroInterneFlotte,
        'status': status.value,
        'statusSince': statusSince,
        'lat': lat,
        'lon': lon,
        'speed': speed,
        'dir': dir,
        'accStatus': accStatus,
        'online': online,
        'pointTime': pointTime,
        'heartTime': heartTime,
        'staticTime': staticTime,
        'alarm': alarm,
        'voltage': voltage,
        'todayKm': todayKm,
        'totalKm': totalKm,
        'zoneIds': zoneIds,
      };

  GpsDeviceModel copyWith({
    String? truckId,
    String? fleetId,
    GpsVehicleStatus? status,
    double? lat,
    double? lon,
    double? speed,
    double? dir,
  }) {
    return GpsDeviceModel(
      carId: carId,
      imei: imei,
      name: name,
      plate: plate,
      groupId: groupId,
      groupName: groupName,
      activated: activated,
      truckId: truckId ?? this.truckId,
      fleetId: fleetId ?? this.fleetId,
      immatriculation: immatriculation,
      numeroInterneFlotte: numeroInterneFlotte,
      status: status ?? this.status,
      statusSince: statusSince,
      lat: lat ?? this.lat,
      lon: lon ?? this.lon,
      speed: speed ?? this.speed,
      dir: dir ?? this.dir,
      accStatus: accStatus,
      online: online,
      pointTime: pointTime,
      heartTime: heartTime,
      staticTime: staticTime,
      alarm: alarm,
      voltage: voltage,
      todayKm: todayKm,
      totalKm: totalKm,
      updatedAt: updatedAt,
      zoneIds: zoneIds,
      zoneSince: zoneSince,
    );
  }
}

DateTime? _date(Object? value) {
  if (value is Timestamp) return value.toDate();
  if (value is DateTime) return value;
  if (value is num) return DateTime.fromMillisecondsSinceEpoch(value.toInt());
  return null;
}
