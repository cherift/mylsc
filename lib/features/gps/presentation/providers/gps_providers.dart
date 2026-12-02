import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../auth/domain/models/permission.dart';
import '../../../auth/domain/models/role.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../fleet/presentation/providers/fleet_providers.dart';
import '../../../fuel/domain/models/fuel_request_model.dart';
import '../../../weighing/domain/models/weighing_record_model.dart';
import '../../../shifts/presentation/providers/shift_providers.dart';
import '../../data/repositories/gps_repository.dart';
import '../../domain/models/gps_alert_model.dart';
import '../../domain/models/gps_device_model.dart';
import '../../domain/models/gps_track_model.dart';
import '../../domain/models/gps_vehicle_status.dart';
import '../../domain/models/gps_zone_model.dart';

// =============== REPOSITORY ===============

final gpsRepositoryProvider = Provider<GpsRepository>((ref) => GpsRepository());

/// Chargement des tuiles de carte (désactivé dans les tests, sans réseau).
final gpsMapTilesEnabledProvider = Provider<bool>((ref) => true);

// =============== PÉRIMÈTRE ===============

/// Flottes visibles par l'utilisateur : `null` = toutes (direction, superviseur
/// général…). Le superviseur flotte ne voit que les camions de ses flottes (T.25.1).
final gpsFleetScopeProvider = Provider<AsyncValue<Set<String>?>>((ref) {
  final user = ref.watch(authControllerProvider).valueOrNull;
  if (user == null) return const AsyncValue.data(<String>{});
  if (user.userRole != UserRole.superviseurFlotte) return const AsyncValue.data(null);
  return ref
      .watch(fleetsBySupervisorProvider(user.id))
      .whenData((fleets) => fleets.map((f) => f.id).toSet());
});

/// L'utilisateur peut associer manuellement une balise à un camion (G.2.2).
final gpsCanLinkTrucksProvider = Provider<bool>((ref) {
  final user = ref.watch(authControllerProvider).valueOrNull;
  return user?.hasPermission(Permission.editVehicles) ?? false;
});

/// Flux construit d'après le périmètre : rien tant qu'il se charge.
Stream<T> _scoped<T>(
  AsyncValue<Set<String>?> scope,
  Stream<T> Function(Set<String>? fleetIds) build,
) {
  return scope.when(
    data: build,
    loading: Stream<T>.empty,
    error: Stream<T>.error,
  );
}

// =============== BALISES ===============

/// Balises lisibles par l'utilisateur, requêtées selon son périmètre (les règles
/// Firestore refusent une lecture de toute la collection à un superviseur flotte).
final _scopedGpsDevicesProvider = StreamProvider<List<GpsDeviceModel>>((ref) {
  final repo = ref.watch(gpsRepositoryProvider);
  return _scoped(ref.watch(gpsFleetScopeProvider), (fleetIds) => repo.watchDevices(fleetIds: fleetIds));
});

/// Balises visibles, triées : en mouvement d'abord, puis par nom.
final gpsDevicesProvider = Provider<AsyncValue<List<GpsDeviceModel>>>((ref) {
  return ref.watch(_scopedGpsDevicesProvider).whenData(
        (devices) => [...devices]
          ..sort((a, b) {
            final byStatus = a.status.index.compareTo(b.status.index);
            return byStatus != 0 ? byStatus : a.displayName.compareTo(b.displayName);
          }),
      );
});

/// Nombre de balises par statut (bandeau de compteurs).
final gpsStatusCountsProvider = Provider<Map<GpsVehicleStatus, int>>((ref) {
  final devices = ref.watch(gpsDevicesProvider).valueOrNull ?? const [];
  final counts = {for (final s in GpsVehicleStatus.values) s: 0};
  for (final d in devices) {
    counts[d.status] = counts[d.status]! + 1;
  }
  return counts;
});

/// Balise associée à un camion My LSC (parmi les balises visibles).
final gpsDeviceForTruckProvider = Provider.family<GpsDeviceModel?, String>((ref, truckId) {
  final devices = ref.watch(gpsDevicesProvider).valueOrNull ?? const [];
  for (final d in devices) {
    if (d.truckId == truckId) return d;
  }
  return null;
});

/// Chauffeurs des vacations actives pour une liste de camions (clé : ids triés,
/// séparés par des virgules, pour ne pas relancer les requêtes à chaque minute).
final _scopedDriversProvider = StreamProvider.family<Map<String, String>, String>((ref, key) {
  final ids = key.isEmpty ? <String>{} : key.split(',').toSet();
  return ref.watch(gpsRepositoryProvider).watchActiveDrivers(ids);
});

/// Chauffeur de la vacation en cours, par camion.
final gpsDriverByTruckProvider = Provider<Map<String, String>>((ref) {
  final scope = ref.watch(gpsFleetScopeProvider).valueOrNull;
  if (scope == null && ref.watch(gpsFleetScopeProvider).hasValue) {
    // Direction, superviseur général : toutes les vacations actives.
    final shifts = ref.watch(activeShiftsStreamProvider).valueOrNull ?? const [];
    return {
      for (final s in shifts)
        if (s.truckId.isNotEmpty && s.driverName.isNotEmpty) s.truckId: s.driverName,
    };
  }
  // Superviseur flotte : uniquement les camions de ses flottes, un par un.
  final devices = ref.watch(gpsDevicesProvider).valueOrNull ?? const [];
  final ids = {for (final d in devices) if (d.truckId != null) d.truckId!}.toList()..sort();
  return ref.watch(_scopedDriversProvider(ids.join(','))).valueOrNull ?? const {};
});

// =============== HISTORIQUE ===============

/// Trajet d'une balise sur une période : `(carId, début, fin)`.
final gpsTrackProvider =
    FutureProvider.autoDispose.family<GpsTrack, (String, DateTime, DateTime)>((ref, query) {
  final (carId, from, to) = query;
  return ref.watch(gpsRepositoryProvider).getTrack(carId, from, to);
});

/// Pesées et pleins d'un camion sur une période : `(truckId, début, fin)`.
final gpsTruckEventsProvider = FutureProvider.autoDispose.family<
    ({List<WeighingRecordModel> weighings, List<FuelRequestModel> fuel}),
    (String, DateTime, DateTime)>((ref, query) {
  final (truckId, from, to) = query;
  // Superviseur flotte : la requête carburant doit porter sur sa flotte (règle `fuel_requests`).
  final scoped = ref.read(gpsFleetScopeProvider).valueOrNull != null;
  final fleetId = scoped ? ref.read(gpsDeviceForTruckProvider(truckId))?.fleetId : null;
  return ref.watch(gpsRepositoryProvider).getTruckEvents(truckId, from, to, fleetId: fleetId);
});

// =============== ALERTES ===============

final _scopedGpsAlertsProvider = StreamProvider<List<GpsAlertModel>>((ref) {
  final repo = ref.watch(gpsRepositoryProvider);
  return _scoped(ref.watch(gpsFleetScopeProvider), (fleetIds) => repo.watchAlerts(fleetIds: fleetIds));
});

/// Alertes visibles. Les alertes système (sans flotte) ne remontent que pour les
/// rôles sans restriction de flotte : la requête par flotte les exclut d'elle-même.
final gpsAlertsProvider = Provider<AsyncValue<List<GpsAlertModel>>>((ref) {
  return ref.watch(_scopedGpsAlertsProvider);
});

final gpsUnreadAlertsCountProvider = Provider<int>((ref) {
  final alerts = ref.watch(gpsAlertsProvider).valueOrNull ?? const [];
  return alerts.where((a) => !a.isRead).length;
});

// =============== ZONES (G.8) ===============

/// Gestion des zones (création, modification) : mêmes rôles que la règle `gps_zones`.
final gpsCanManageZonesProvider = Provider<bool>((ref) {
  final role = ref.watch(authControllerProvider).valueOrNull?.userRole;
  return role == UserRole.direction ||
      role == UserRole.superviseurGeneral ||
      role == UserRole.responsableOperations;
});

final _gpsZonesStreamProvider = StreamProvider<List<GpsZoneModel>>((ref) {
  return ref.watch(gpsRepositoryProvider).watchZones();
});

/// Zones actives visibles : un superviseur flotte ne voit que celles qui
/// concernent ses flottes (ou tous les camions).
final gpsZonesProvider = Provider<AsyncValue<List<GpsZoneModel>>>((ref) {
  final scope = ref.watch(gpsFleetScopeProvider).valueOrNull;
  return ref.watch(_gpsZonesStreamProvider).whenData((zones) {
    if (scope == null) return zones;
    return zones.where((z) => z.fleetIds.isEmpty || z.fleetIds.any(scope.contains)).toList();
  });
});

final gpsZoneByIdProvider = Provider.family<GpsZoneModel?, String>((ref, id) {
  final zones = ref.watch(gpsZonesProvider).valueOrNull ?? const [];
  for (final z in zones) {
    if (z.id == id) return z;
  }
  return null;
});

/// Affichage des zones sur les cartes (Suivi, Lecture).
final gpsShowZonesProvider = StateProvider<bool>((ref) => true);

/// Camions actuellement dans une zone (d'après la dernière synchronisation).
final gpsDevicesInZoneProvider = Provider.family<List<GpsDeviceModel>, String>((ref, zoneId) {
  final devices = ref.watch(gpsDevicesProvider).valueOrNull ?? const [];
  return devices.where((d) => d.zoneIds.contains(zoneId)).toList();
});

/// Nombre de camions présents, par zone.
final gpsZoneOccupancyProvider = Provider<Map<String, int>>((ref) {
  final devices = ref.watch(gpsDevicesProvider).valueOrNull ?? const [];
  final counts = <String, int>{};
  for (final d in devices) {
    for (final id in d.zoneIds) {
      counts[id] = (counts[id] ?? 0) + 1;
    }
  }
  return counts;
});

/// Derniers passages dans une zone, selon le périmètre de l'utilisateur.
final gpsZoneVisitsProvider = StreamProvider.autoDispose.family<List<GpsZoneVisitModel>, String>((ref, zoneId) {
  final repo = ref.watch(gpsRepositoryProvider);
  return _scoped(ref.watch(gpsFleetScopeProvider), (fleetIds) => repo.watchZoneVisits(zoneId, fleetIds: fleetIds));
});
