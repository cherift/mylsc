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

bool _inScope(String? fleetId, Set<String>? scope) =>
    scope == null || (fleetId != null && scope.contains(fleetId));

// =============== BALISES ===============

final _allGpsDevicesProvider = StreamProvider<List<GpsDeviceModel>>((ref) {
  return ref.watch(gpsRepositoryProvider).watchDevices();
});

/// Balises visibles, triées : en mouvement d'abord, puis par nom.
final gpsDevicesProvider = Provider<AsyncValue<List<GpsDeviceModel>>>((ref) {
  final scopeAsync = ref.watch(gpsFleetScopeProvider);
  final devicesAsync = ref.watch(_allGpsDevicesProvider);
  return scopeAsync.when(
    loading: () => const AsyncValue.loading(),
    error: AsyncValue.error,
    data: (scope) => devicesAsync.whenData((devices) {
      final visible = devices.where((d) => _inScope(d.fleetId, scope)).toList()
        ..sort((a, b) {
          final byStatus = a.status.index.compareTo(b.status.index);
          return byStatus != 0 ? byStatus : a.displayName.compareTo(b.displayName);
        });
      return visible;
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

/// Balise associée à un camion My LSC.
final gpsDeviceForTruckProvider = Provider.family<GpsDeviceModel?, String>((ref, truckId) {
  final devices = ref.watch(_allGpsDevicesProvider).valueOrNull ?? const [];
  for (final d in devices) {
    if (d.truckId == truckId) return d;
  }
  return null;
});

/// Chauffeur de la vacation en cours, par camion.
final gpsDriverByTruckProvider = Provider<Map<String, String>>((ref) {
  final shifts = ref.watch(activeShiftsStreamProvider).valueOrNull ?? const [];
  return {
    for (final s in shifts)
      if (s.truckId.isNotEmpty && s.driverName.isNotEmpty) s.truckId: s.driverName,
  };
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
  return ref.watch(gpsRepositoryProvider).getTruckEvents(truckId, from, to);
});

// =============== ALERTES ===============

final _allGpsAlertsProvider = StreamProvider<List<GpsAlertModel>>((ref) {
  return ref.watch(gpsRepositoryProvider).watchAlerts();
});

/// Alertes visibles (les alertes système ne sont montrées qu'aux rôles sans
/// restriction de flotte).
final gpsAlertsProvider = Provider<AsyncValue<List<GpsAlertModel>>>((ref) {
  final scopeAsync = ref.watch(gpsFleetScopeProvider);
  final alertsAsync = ref.watch(_allGpsAlertsProvider);
  return scopeAsync.when(
    loading: () => const AsyncValue.loading(),
    error: AsyncValue.error,
    data: (scope) => alertsAsync.whenData(
      (alerts) => alerts
          .where((a) => a.isSystem ? scope == null : _inScope(a.fleetId, scope))
          .toList(),
    ),
  );
});

final gpsUnreadAlertsCountProvider = Provider<int>((ref) {
  final alerts = ref.watch(gpsAlertsProvider).valueOrNull ?? const [];
  return alerts.where((a) => !a.isRead).length;
});
