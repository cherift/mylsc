import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';

import '../../../fuel/domain/models/fuel_request_model.dart';
import '../../../weighing/domain/models/weighing_record_model.dart';
import '../../domain/models/gps_alert_model.dart';
import '../../domain/models/gps_device_model.dart';
import '../../domain/models/gps_track_model.dart';

/// Accès aux données GPS.
///
/// L'app ne parle jamais à WhatsGPS : elle lit ce que les Cloud Functions écrivent
/// dans Firestore (`gps_devices`, `gps_tracks`, `gps_alerts`) et passe par un
/// callable pour marquer les alertes comme lues.
class GpsRepository {
  GpsRepository({FirebaseFirestore? firestore, FirebaseFunctions? functions})
      : _db = firestore ?? FirebaseFirestore.instance,
        _functions = functions ?? FirebaseFunctions.instanceFor(region: 'europe-west1');

  final FirebaseFirestore _db;
  final FirebaseFunctions _functions;

  static const devicesCollection = 'gps_devices';
  static const tracksCollection = 'gps_tracks';
  static const alertsCollection = 'gps_alerts';

  /// Dernier état de toutes les balises (≈ 70 documents, mis à jour chaque minute).
  Stream<List<GpsDeviceModel>> watchDevices() {
    return _db.collection(devicesCollection).snapshots().map(
          (snap) => snap.docs
              .map((d) => GpsDeviceModel.fromJson(d.data(), id: d.id))
              .toList(),
        );
  }

  /// Alertes les plus récentes (le filtrage par flotte se fait côté client pour
  /// éviter un index composite par combinaison de filtres).
  Stream<List<GpsAlertModel>> watchAlerts({int limit = 300}) {
    return _db
        .collection(alertsCollection)
        .orderBy('time', descending: true)
        .limit(limit)
        .snapshots()
        .map(
          (snap) => snap.docs
              .map((d) => GpsAlertModel.fromJson(d.data(), id: d.id))
              .toList(),
        );
  }

  /// Points d'une balise entre [from] et [to] : un document par jour UTC
  /// (`{carId}_{yyyyMMdd}`), lus directement par identifiant.
  Future<GpsTrack> getTrack(String carId, DateTime from, DateTime to) async {
    final days = <String>[];
    var day = DateTime.utc(from.toUtc().year, from.toUtc().month, from.toUtc().day);
    final last = DateTime.utc(to.toUtc().year, to.toUtc().month, to.toUtc().day);
    while (!day.isAfter(last) && days.length < 62) {
      days.add(_dayKey(day));
      day = day.add(const Duration(days: 1));
    }

    final snaps = await Future.wait(
      days.map((d) => _db.collection(tracksCollection).doc('${carId}_$d').get()),
    );

    final points = <GpsTrackPoint>[];
    for (final snap in snaps) {
      final raw = snap.data()?['points'];
      if (raw is! List) continue;
      for (final p in raw) {
        if (p is! Map) continue;
        final point = GpsTrackPoint.fromJson(Map<String, dynamic>.from(p));
        if (!point.time.isBefore(from) && !point.time.isAfter(to)) points.add(point);
      }
    }
    return GpsTrack(points);
  }

  /// Pesées et pleins carburant d'un camion sur la période (requêtes sur `truckId`
  /// seul, filtrées par date côté client : pas d'index composite nécessaire).
  Future<({List<WeighingRecordModel> weighings, List<FuelRequestModel> fuel})> getTruckEvents(
    String truckId,
    DateTime from,
    DateTime to,
  ) async {
    bool inRange(DateTime? t) => t != null && !t.isBefore(from) && !t.isAfter(to);

    final results = await Future.wait([
      _db.collection('weighings').where('truckId', isEqualTo: truckId).get(),
      _db.collection('fuel_requests').where('truckId', isEqualTo: truckId).get(),
    ]);
    final weighings = results[0]
        .docs
        .map((d) => WeighingRecordModel.fromMap(d.data(), d.id))
        .where((w) => inRange(w.createdAt))
        .toList();
    final fuel = results[1]
        .docs
        .map((d) => FuelRequestModel.fromMap(d.data(), d.id))
        .where((f) => f.fulfilledLiters != null && inRange(f.fulfilledAt))
        .toList();
    return (weighings: weighings, fuel: fuel);
  }

  /// Marque des alertes comme lues (contrôle du rôle et de la flotte côté serveur).
  Future<int> markAlertsRead(List<String> alertIds) async {
    if (alertIds.isEmpty) return 0;
    var updated = 0;
    for (var i = 0; i < alertIds.length; i += 200) {
      final chunk = alertIds.sublist(i, i + 200 > alertIds.length ? alertIds.length : i + 200);
      final result = await _functions
          .httpsCallable('markGpsAlertsRead')
          .call<Map<String, dynamic>>({'alertIds': chunk});
      updated += (result.data['updated'] as num?)?.toInt() ?? 0;
    }
    return updated;
  }

  /// Associe manuellement une balise à un camion (G.2.2). La synchronisation
  /// suivante reprend l'association et met à jour `gps_devices`.
  Future<void> linkDeviceToTruck({
    required String carId,
    required String truckId,
  }) async {
    final batch = _db.batch();
    // Une balise ne peut être associée qu'à un seul camion.
    final previous = await _db
        .collection('trucks')
        .where('identifiantGPS', isEqualTo: carId)
        .get();
    for (final doc in previous.docs) {
      if (doc.id != truckId) {
        batch.update(doc.reference, {'identifiantGPS': null, 'fournisseurGPS': null});
      }
    }
    batch.update(_db.collection('trucks').doc(truckId), {
      'identifiantGPS': carId,
      'fournisseurGPS': 'WhatsGPS',
      'updatedAt': FieldValue.serverTimestamp(),
    });
    await batch.commit();
  }

  static String _dayKey(DateTime utcDay) =>
      '${utcDay.year.toString().padLeft(4, '0')}'
      '${utcDay.month.toString().padLeft(2, '0')}'
      '${utcDay.day.toString().padLeft(2, '0')}';
}
