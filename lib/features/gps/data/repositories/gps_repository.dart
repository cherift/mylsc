import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';

import '../../../fuel/domain/models/fuel_request_model.dart';
import '../../../weighing/domain/models/weighing_record_model.dart';
import '../../domain/models/gps_alert_model.dart';
import '../../domain/models/gps_daily_stat_model.dart';
import '../../domain/models/gps_device_model.dart';
import '../../domain/models/gps_track_model.dart';
import '../../domain/models/gps_zone_model.dart';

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
  static const zonesCollection = 'gps_zones';
  static const zoneVisitsCollection = 'gps_zone_visits';
  static const dailyCollection = 'gps_daily';

  /// Dernier état des balises (≈ 70 documents, mis à jour chaque minute).
  ///
  /// [fleetIds] null : toute la flotte (direction, superviseur général). Sinon,
  /// une requête `fleetId ==` par flotte : les règles Firestore n'autorisent pas
  /// un superviseur flotte à lire la collection entière (une requête qui pourrait
  /// renvoyer un document interdit est refusée en bloc, elle n'est pas filtrée).
  Stream<List<GpsDeviceModel>> watchDevices({Set<String>? fleetIds}) {
    List<GpsDeviceModel> parse(QuerySnapshot<Map<String, dynamic>> snap) =>
        snap.docs.map((d) => GpsDeviceModel.fromJson(d.data(), id: d.id)).toList();

    final col = _db.collection(devicesCollection);
    if (fleetIds == null) return col.snapshots().map(parse);
    return mergeLatest([
      for (final id in fleetIds) col.where('fleetId', isEqualTo: id).snapshots().map(parse),
    ]);
  }

  /// Alertes les plus récentes. Superviseur flotte : une requête par flotte
  /// (index composite `gps_alerts` fleetId ↑ time ↓), sans les alertes système.
  Stream<List<GpsAlertModel>> watchAlerts({Set<String>? fleetIds, int limit = 300}) {
    List<GpsAlertModel> parse(QuerySnapshot<Map<String, dynamic>> snap) =>
        snap.docs.map((d) => GpsAlertModel.fromJson(d.data(), id: d.id)).toList();

    final col = _db.collection(alertsCollection);
    if (fleetIds == null) {
      return col.orderBy('time', descending: true).limit(limit).snapshots().map(parse);
    }
    return mergeLatest([
      for (final id in fleetIds)
        col
            .where('fleetId', isEqualTo: id)
            .orderBy('time', descending: true)
            .limit(limit)
            .snapshots()
            .map(parse),
    ]).map((alerts) => alerts..sort((a, b) => b.time.compareTo(a.time)));
  }

  /// Chauffeur de la vacation active, par camion, pour une liste de camions
  /// (requête `truckId ==` + `status == active` par camion, autorisée au
  /// superviseur de la flotte du camion).
  Stream<Map<String, String>> watchActiveDrivers(Set<String> truckIds) {
    if (truckIds.isEmpty) return Stream.value(const {});
    final col = _db.collection('shifts');
    return mergeLatest([
      for (final id in truckIds)
        col
            .where('truckId', isEqualTo: id)
            .where('status', isEqualTo: 'active')
            .limit(1)
            .snapshots()
            .map((snap) => [
                  for (final d in snap.docs)
                    if ((d.data()['driverName'] as String? ?? '').isNotEmpty)
                      MapEntry(id, d.data()['driverName'] as String),
                ]),
    ]).map(Map<String, String>.fromEntries);
  }

  /// Combine plusieurs flux de listes : à chaque émission, la concaténation des
  /// dernières valeurs connues. Une erreur sur un flux (flotte supprimée, droit
  /// retiré) n'empêche pas les autres de s'afficher : ce flux compte pour vide.
  @visibleForTesting
  static Stream<List<T>> mergeLatest<T>(List<Stream<List<T>>> streams) {
    if (streams.isEmpty) return Stream.value(<T>[]);
    late StreamController<List<T>> controller;
    final latest = List<List<T>?>.filled(streams.length, null);
    final subs = <StreamSubscription<List<T>>>[];

    void emit() {
      // On attend la première valeur de chaque flux pour éviter un affichage partiel.
      if (latest.any((l) => l == null)) return;
      controller.add([for (final l in latest) ...l!]);
    }

    controller = StreamController<List<T>>(
      onListen: () {
        for (var i = 0; i < streams.length; i++) {
          subs.add(streams[i].listen(
            (value) {
              latest[i] = value;
              emit();
            },
            onError: (Object _) {
              latest[i] = <T>[];
              emit();
            },
          ));
        }
      },
      onCancel: () async {
        for (final s in subs) {
          await s.cancel();
        }
        await controller.close();
      },
    );
    return controller.stream;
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

    // Un jour illisible (document absent refusé par des règles strictes, flotte
    // changée) ne doit pas empêcher d'afficher les autres jours.
    final snaps = await Future.wait(
      days.map((d) async {
        try {
          return await _db.collection(tracksCollection).doc('${carId}_$d').get();
        } on FirebaseException {
          return null;
        }
      }),
    );

    final points = <GpsTrackPoint>[];
    for (final snap in snaps) {
      final raw = snap?.data()?['points'];
      if (raw is! List) continue;
      for (final p in raw) {
        if (p is! Map) continue;
        final point = GpsTrackPoint.fromJson(Map<String, dynamic>.from(p));
        if (!point.time.isBefore(from) && !point.time.isAfter(to)) points.add(point);
      }
    }
    return GpsTrack(points);
  }

  /// Statistiques journalières importées de WhatsGPS (`gps_daily`) entre deux
  /// jours UTC inclus. Superviseur flotte : une requête par flotte (index
  /// `gps_daily` fleetId ↑ day ↑), comme pour les balises.
  Future<List<GpsDailyStatModel>> getDailyStats(DateTime fromDay, DateTime toDay, {Set<String>? fleetIds}) async {
    final from = GpsDailyStatModel.dayKey(fromDay);
    final to = GpsDailyStatModel.dayKey(toDay);
    Query<Map<String, dynamic>> range(Query<Map<String, dynamic>> q) =>
        q.where('day', isGreaterThanOrEqualTo: from).where('day', isLessThanOrEqualTo: to);

    final col = _db.collection(dailyCollection);
    final queries = fleetIds == null
        ? [range(col)]
        : [for (final id in fleetIds) range(col.where('fleetId', isEqualTo: id))];
    final snaps = await Future.wait(queries.map((q) => q.get()));
    return [
      for (final snap in snaps)
        for (final doc in snap.docs) GpsDailyStatModel.fromJson(doc.data()),
    ];
  }

  /// Alertes d'une période, les plus récentes d'abord, au plus [limit] par requête.
  /// Superviseur flotte : une requête par flotte (index `gps_alerts` fleetId ↑ time ↓).
  Future<List<GpsAlertModel>> getAlerts(DateTime from, DateTime to, {Set<String>? fleetIds, int limit = 3000}) async {
    Query<Map<String, dynamic>> range(Query<Map<String, dynamic>> q) => q
        .where('time', isGreaterThanOrEqualTo: Timestamp.fromDate(from))
        .where('time', isLessThan: Timestamp.fromDate(to))
        .orderBy('time', descending: true)
        .limit(limit);

    final col = _db.collection(alertsCollection);
    final queries = fleetIds == null
        ? [range(col)]
        : [for (final id in fleetIds) range(col.where('fleetId', isEqualTo: id))];
    final snaps = await Future.wait(queries.map((q) => q.get()));
    return [
      for (final snap in snaps)
        for (final doc in snap.docs) GpsAlertModel.fromJson(doc.data(), id: doc.id),
    ];
  }

  /// Pesées et pleins carburant d'un camion sur la période (requêtes sur `truckId`,
  /// filtrées par date côté client : pas d'index composite nécessaire).
  ///
  /// [fleetId] : pour un superviseur flotte, la règle `fuel_requests` porte sur
  /// `fleetId` ; la requête doit donc le contraindre aussi, sinon elle est refusée.
  /// Une source illisible donne une liste vide plutôt qu'une erreur.
  Future<({List<WeighingRecordModel> weighings, List<FuelRequestModel> fuel})> getTruckEvents(
    String truckId,
    DateTime from,
    DateTime to, {
    String? fleetId,
  }) async {
    bool inRange(DateTime? t) => t != null && !t.isBefore(from) && !t.isAfter(to);

    Future<List<QueryDocumentSnapshot<Map<String, dynamic>>>> safe(Query<Map<String, dynamic>> q) async {
      try {
        return (await q.get()).docs;
      } on FirebaseException {
        return const [];
      }
    }

    var fuelQuery = _db.collection('fuel_requests').where('truckId', isEqualTo: truckId);
    if (fleetId != null) fuelQuery = fuelQuery.where('fleetId', isEqualTo: fleetId);

    final results = await Future.wait([
      safe(_db.collection('weighings').where('truckId', isEqualTo: truckId)),
      safe(fuelQuery),
    ]);
    final weighings = results[0]
        .map((d) => WeighingRecordModel.fromMap(d.data(), d.id))
        .where((w) => inRange(w.createdAt))
        .toList();
    final fuel = results[1]
        .map((d) => FuelRequestModel.fromMap(d.data(), d.id))
        .where((f) => f.fulfilledLiters != null && inRange(f.fulfilledAt))
        .toList();
    return (weighings: weighings, fuel: fuel);
  }

  // ─── Zones (G.8) ───────────────────────────────────────────────────────────

  /// Zones actives (My LSC et WhatsGPS), quelques dizaines de documents.
  Stream<List<GpsZoneModel>> watchZones() {
    return _db
        .collection(zonesCollection)
        .where('isActive', isEqualTo: true)
        .snapshots()
        .map((snap) => snap.docs.map((d) => GpsZoneModel.fromJson(d.data(), id: d.id)).toList()
          ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())));
  }

  /// Crée une zone dessinée dans l'app. Les entrées/sorties sont calculées par
  /// `syncGpsPositions` (prise en compte en 2 minutes au plus).
  Future<String> createZone(GpsZoneModel zone, {required String userId, required String userName}) async {
    final ref = await _db.collection(zonesCollection).add({
      ...zone.toJson(),
      'source': 'mylsc',
      'isActive': true,
      'createdBy': userId,
      'createdByName': userName,
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
      'updatedBy': userId,
    });
    return ref.id;
  }

  /// Met à jour une zone. Pour une zone WhatsGPS, seuls le type, les alertes et
  /// les flottes sont modifiables (la géométrie vient du portail).
  Future<void> updateZone(GpsZoneModel zone, {required String userId}) {
    final data = zone.isFromWhatsGps
        ? {
            'type': zone.type.value,
            'alertOnEnter': zone.alertOnEnter,
            'alertOnExit': zone.alertOnExit,
            'fleetIds': zone.fleetIds,
          }
        : zone.toJson();
    return _db.collection(zonesCollection).doc(zone.id).update({
      ...data,
      'updatedAt': FieldValue.serverTimestamp(),
      'updatedBy': userId,
    });
  }

  /// Supprime une zone My LSC (désactivation : ses passages restent consultables).
  Future<void> deactivateZone(String zoneId, {required String userId}) {
    return _db.collection(zonesCollection).doc(zoneId).update({
      'isActive': false,
      'updatedAt': FieldValue.serverTimestamp(),
      'updatedBy': userId,
    });
  }

  /// Derniers passages dans une zone. Superviseur flotte : une requête par flotte
  /// (index `gps_zone_visits` zoneId ↑ fleetId ↑ enterTime ↓).
  Stream<List<GpsZoneVisitModel>> watchZoneVisits(String zoneId, {Set<String>? fleetIds, int limit = 100}) {
    List<GpsZoneVisitModel> parse(QuerySnapshot<Map<String, dynamic>> snap) =>
        snap.docs.map((d) => GpsZoneVisitModel.fromJson(d.data(), id: d.id)).toList();

    final base = _db.collection(zoneVisitsCollection).where('zoneId', isEqualTo: zoneId);
    if (fleetIds == null) {
      return base.orderBy('enterTime', descending: true).limit(limit).snapshots().map(parse);
    }
    return mergeLatest([
      for (final id in fleetIds)
        base
            .where('fleetId', isEqualTo: id)
            .orderBy('enterTime', descending: true)
            .limit(limit)
            .snapshots()
            .map(parse),
    ]).map((visits) => visits..sort((a, b) => b.enterTime.compareTo(a.enterTime)));
  }

  /// Importe tout de suite les zones du portail WhatsGPS (1 appel du quota).
  /// Renvoie false si un import a eu lieu il y a moins de 2 minutes.
  Future<bool> refreshWhatsGpsZones() async {
    final result = await _functions.httpsCallable('refreshGpsZones').call<Map<String, dynamic>>();
    return result.data['skipped'] != true;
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
