import 'package:cloud_firestore/cloud_firestore.dart';

import 'gps_device_model.dart';
import 'gps_vehicle_status.dart';

/// État d'un partage, vu de la direction.
enum GpsShareState {
  active,
  expired,
  revoked;

  String get l10nKey => 'gps.share.state.$name';
}

/// Véhicule d'un partage (libellé figé à la création ou à la modification).
class GpsShareVehicle {
  const GpsShareVehicle({required this.carId, required this.label});

  factory GpsShareVehicle.fromJson(Map<String, dynamic> json) =>
      GpsShareVehicle(carId: json['carId']?.toString() ?? '', label: json['label'] as String? ?? '');

  final String carId;
  final String label;

  Map<String, dynamic> toJson() => {'carId': carId, 'label': label};
}

/// Partage du suivi en direct avec une équipe externe (`gps_shares/{id}`), écrit
/// par le callable `manageGpsShare` (direction).
class GpsShareModel {
  const GpsShareModel({
    required this.id,
    required this.name,
    required this.carIds,
    required this.expiresAt,
    this.vehicles = const [],
    this.recipients = const [],
    this.isActive = true,
    this.createdBy,
    this.createdByName,
    this.createdAt,
    this.updatedAt,
    this.lastAccessAt,
    this.lastEmailAt,
    this.accessCount = 0,
    this.lang = 'fr',
  });

  factory GpsShareModel.fromJson(Map<String, dynamic> json, {required String id}) {
    return GpsShareModel(
      id: id,
      name: json['name'] as String? ?? '',
      carIds: (json['carIds'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      vehicles: [
        for (final v in (json['vehicles'] as List?) ?? const [])
          if (v is Map) GpsShareVehicle.fromJson(Map<String, dynamic>.from(v)),
      ],
      recipients: (json['recipients'] as List?)?.whereType<String>().toList() ?? const [],
      expiresAt: _date(json['expiresAt']) ?? DateTime.fromMillisecondsSinceEpoch(0),
      isActive: json['isActive'] as bool? ?? false,
      createdBy: json['createdBy'] as String?,
      createdByName: json['createdByName'] as String?,
      createdAt: _date(json['createdAt']),
      updatedAt: _date(json['updatedAt']),
      lastAccessAt: _date(json['lastAccessAt']),
      lastEmailAt: _date(json['lastEmailAt']),
      accessCount: (json['accessCount'] as num?)?.toInt() ?? 0,
      lang: json['lang'] as String? ?? 'fr',
    );
  }

  /// Langues proposées pour l'e-mail et la page partagée.
  static const languages = ['fr', 'en', 'zh'];

  final String id;
  final String name;
  final List<String> carIds;
  final List<GpsShareVehicle> vehicles;
  final List<String> recipients;
  final DateTime expiresAt;
  final bool isActive;
  final String? createdBy;
  final String? createdByName;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? lastAccessAt;
  final DateTime? lastEmailAt;

  /// Nombre de consultations (au plus une comptée toutes les 5 min).
  final int accessCount;

  /// Langue de l'e-mail et de la page partagée (`fr`, `en`, `zh`).
  final String lang;

  GpsShareState state([DateTime? now]) {
    if (!isActive) return GpsShareState.revoked;
    if (!expiresAt.isAfter(now ?? DateTime.now())) return GpsShareState.expired;
    return GpsShareState.active;
  }

  /// Le lien peut encore être utilisé.
  bool get isUsable => state() == GpsShareState.active;

  Map<String, dynamic> toJson() => {
        'name': name,
        'carIds': carIds,
        'vehicles': [for (final v in vehicles) v.toJson()],
        'recipients': recipients,
        'expiresAt': Timestamp.fromDate(expiresAt),
        'isActive': isActive,
        'accessCount': accessCount,
        'lang': lang,
      };

  GpsShareModel copyWith({
    String? name,
    List<String>? carIds,
    List<GpsShareVehicle>? vehicles,
    List<String>? recipients,
    DateTime? expiresAt,
    bool? isActive,
    String? lang,
  }) {
    return GpsShareModel(
      id: id,
      name: name ?? this.name,
      carIds: carIds ?? this.carIds,
      vehicles: vehicles ?? this.vehicles,
      recipients: recipients ?? this.recipients,
      expiresAt: expiresAt ?? this.expiresAt,
      isActive: isActive ?? this.isActive,
      createdBy: createdBy,
      createdByName: createdByName,
      createdAt: createdAt,
      updatedAt: updatedAt,
      lastAccessAt: lastAccessAt,
      lastEmailAt: lastEmailAt,
      accessCount: accessCount,
      lang: lang ?? this.lang,
    );
  }
}

/// Réponse du callable `manageGpsShare` (création, nouveau mot de passe, renvoi).
class GpsShareResult {
  const GpsShareResult({
    required this.shareId,
    this.url,
    this.password,
    this.emailed = 0,
    this.emailErrors = const [],
  });

  factory GpsShareResult.fromJson(Map<String, dynamic> json) => GpsShareResult(
        shareId: json['shareId']?.toString() ?? '',
        url: json['url'] as String?,
        password: json['password'] as String?,
        emailed: (json['emailed'] as num?)?.toInt() ?? 0,
        emailErrors: (json['emailErrors'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      );

  final String shareId;
  final String? url;

  /// Mot de passe en clair : renvoyé une seule fois, jamais stocké.
  final String? password;
  final int emailed;
  final List<String> emailErrors;
}

/// Session ouverte sur un lien partagé (équipe externe, sans compte).
class GpsSharedSession {
  const GpsSharedSession({
    required this.shareId,
    required this.token,
    required this.sessionExpiresAt,
    required this.name,
    required this.expiresAt,
  });

  factory GpsSharedSession.fromJson(String shareId, Map<String, dynamic> json) => GpsSharedSession(
        shareId: shareId,
        token: json['token'] as String? ?? '',
        sessionExpiresAt: DateTime.fromMillisecondsSinceEpoch((json['sessionExpiresAt'] as num?)?.toInt() ?? 0),
        name: json['name'] as String? ?? '',
        expiresAt: DateTime.fromMillisecondsSinceEpoch((json['expiresAt'] as num?)?.toInt() ?? 0),
      );

  final String shareId;
  final String token;
  final DateTime sessionExpiresAt;
  final String name;
  final DateTime expiresAt;

  bool get isValid => token.isNotEmpty && sessionExpiresAt.isAfter(DateTime.now());

  Map<String, dynamic> toJson() => {
        'token': token,
        'sessionExpiresAt': sessionExpiresAt.millisecondsSinceEpoch,
        'name': name,
        'expiresAt': expiresAt.millisecondsSinceEpoch,
      };
}

/// Positions renvoyées par `gpsSharePositions`.
class GpsSharedSnapshot {
  const GpsSharedSnapshot({
    required this.name,
    required this.expiresAt,
    required this.serverTime,
    required this.vehicles,
  });

  factory GpsSharedSnapshot.fromJson(Map<String, dynamic> json) {
    DateTime? ms(Object? v) => v is num ? DateTime.fromMillisecondsSinceEpoch(v.toInt()) : null;
    return GpsSharedSnapshot(
      name: json['name'] as String? ?? '',
      expiresAt: ms(json['expiresAt']) ?? DateTime.now(),
      serverTime: ms(json['serverTime']) ?? DateTime.now(),
      vehicles: [
        for (final raw in (json['vehicles'] as List?) ?? const [])
          if (raw is Map)
            () {
              final v = Map<String, dynamic>.from(raw);
              final label = v['label'] as String? ?? '';
              return GpsDeviceModel(
                carId: v['carId']?.toString() ?? '',
                name: label,
                plate: v['plate'] as String? ?? '',
                status: GpsVehicleStatus.fromString(v['status'] as String?),
                statusSince: ms(v['statusSince']),
                lat: (v['lat'] as num?)?.toDouble(),
                lon: (v['lon'] as num?)?.toDouble(),
                speed: (v['speed'] as num?)?.toDouble() ?? 0,
                dir: (v['dir'] as num?)?.toDouble() ?? 0,
                online: v['online'] as bool? ?? false,
                pointTime: ms(v['pointTime']),
              );
            }(),
      ],
    );
  }

  final String name;
  final DateTime expiresAt;
  final DateTime serverTime;

  /// Véhicules sous forme de [GpsDeviceModel] (réutilise marqueurs et libellés) ;
  /// seuls les champs publics du partage sont renseignés.
  final List<GpsDeviceModel> vehicles;
}

DateTime? _date(Object? value) {
  if (value is Timestamp) return value.toDate();
  if (value is DateTime) return value;
  if (value is num) return DateTime.fromMillisecondsSinceEpoch(value.toInt());
  return null;
}
