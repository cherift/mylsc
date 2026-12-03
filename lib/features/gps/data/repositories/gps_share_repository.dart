import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';

import '../../domain/models/gps_share_model.dart';

/// Erreur d'accès à un lien partagé, traduite pour l'équipe externe.
enum GpsShareAccessError {
  /// Lien inconnu ou mot de passe incorrect (même message, volontairement).
  invalid,

  /// Trop d'essais : verrouillé 15 min.
  locked,
  expired,
  revoked,

  /// Jeton de session expiré ou invalidé (mot de passe changé) : se reconnecter.
  sessionExpired,
  network;

  String get l10nKey => 'gps.shared.error.$name';
}

class GpsShareAccessException implements Exception {
  const GpsShareAccessException(this.error, [this.message]);

  final GpsShareAccessError error;
  final String? message;

  @override
  String toString() => 'GpsShareAccessException($error, $message)';
}

/// Partages du suivi (direction) et accès au lien partagé (équipe externe).
///
/// Tout passe par des Cloud Functions : la collection `gps_shares` n'est
/// écrite que côté serveur et l'équipe externe n'a pas de compte Firebase.
class GpsShareRepository {
  GpsShareRepository({FirebaseFirestore? firestore, FirebaseFunctions? functions})
      : _db = firestore ?? FirebaseFirestore.instance,
        _functions = functions ?? FirebaseFunctions.instanceFor(region: 'europe-west1');

  final FirebaseFirestore _db;
  final FirebaseFunctions _functions;

  static const sharesCollection = 'gps_shares';

  // =============== DIRECTION ===============

  Stream<List<GpsShareModel>> watchShares() {
    return _db
        .collection(sharesCollection)
        .orderBy('createdAt', descending: true)
        .snapshots()
        .map((snap) => snap.docs.map((d) => GpsShareModel.fromJson(d.data(), id: d.id)).toList());
  }

  Future<GpsShareResult> _manage(Map<String, dynamic> data) async {
    final res = await _functions.httpsCallable('manageGpsShare').call<Map<String, dynamic>>(data);
    return GpsShareResult.fromJson(Map<String, dynamic>.from(res.data));
  }

  /// [password] null : mot de passe généré par le serveur.
  Future<GpsShareResult> createShare({
    required String name,
    required List<String> carIds,
    required List<String> recipients,
    required DateTime expiresAt,
    String? password,
    bool sendEmail = true,
    bool includePassword = false,
    String? lang,
  }) {
    return _manage({
      'action': 'create',
      'name': name,
      'carIds': carIds,
      'recipients': recipients,
      'expiresAt': expiresAt.millisecondsSinceEpoch,
      if (password != null && password.isNotEmpty) 'password': password,
      'sendEmail': sendEmail,
      'includePassword': includePassword,
      if (lang != null) 'lang': lang,
    });
  }

  Future<GpsShareResult> updateShare(
    String shareId, {
    String? name,
    List<String>? carIds,
    List<String>? recipients,
    DateTime? expiresAt,
    String? lang,
  }) {
    return _manage({
      'action': 'update',
      'shareId': shareId,
      if (name != null) 'name': name,
      if (carIds != null) 'carIds': carIds,
      if (recipients != null) 'recipients': recipients,
      if (expiresAt != null) 'expiresAt': expiresAt.millisecondsSinceEpoch,
      if (lang != null) 'lang': lang,
    });
  }

  Future<GpsShareResult> revokeShare(String shareId) => _manage({'action': 'revoke', 'shareId': shareId});

  /// Renvoie le lien (sans mot de passe) à tous les destinataires.
  Future<GpsShareResult> resendShare(String shareId) => _manage({'action': 'resend', 'shareId': shareId});

  /// Nouveau mot de passe : les sessions ouvertes sont coupées.
  Future<GpsShareResult> resetPassword(
    String shareId, {
    String? password,
    bool sendEmail = false,
    bool includePassword = false,
  }) {
    return _manage({
      'action': 'resetPassword',
      'shareId': shareId,
      if (password != null && password.isNotEmpty) 'password': password,
      'sendEmail': sendEmail,
      'includePassword': includePassword,
    });
  }

  // =============== ÉQUIPE EXTERNE ===============

  Future<GpsSharedSession> login(String shareId, String password) async {
    try {
      final res = await _functions
          .httpsCallable('gpsShareLogin')
          .call<Map<String, dynamic>>({'shareId': shareId, 'password': password});
      return GpsSharedSession.fromJson(shareId, Map<String, dynamic>.from(res.data));
    } on FirebaseFunctionsException catch (e) {
      throw _accessError(e);
    }
  }

  Future<GpsSharedSnapshot> positions(GpsSharedSession session) async {
    try {
      final res = await _functions
          .httpsCallable('gpsSharePositions')
          .call<Map<String, dynamic>>({'token': session.token});
      return GpsSharedSnapshot.fromJson(Map<String, dynamic>.from(res.data));
    } on FirebaseFunctionsException catch (e) {
      throw _accessError(e);
    }
  }

  static GpsShareAccessException _accessError(FirebaseFunctionsException e) {
    final details = e.details;
    final reason = details is Map ? details['reason'] : null;
    final error = switch (e.code) {
      'permission-denied' => GpsShareAccessError.invalid,
      'resource-exhausted' => GpsShareAccessError.locked,
      'unauthenticated' => GpsShareAccessError.sessionExpired,
      'failed-precondition' => reason == 'expired' ? GpsShareAccessError.expired : GpsShareAccessError.revoked,
      _ => GpsShareAccessError.network,
    };
    return GpsShareAccessException(error, e.message);
  }
}
