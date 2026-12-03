import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax/iconsax.dart';
import 'package:latlong2/latlong.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/i18n/app_localizations.dart';
import '../../../../core/theme/app_theme.dart';
import '../../domain/models/gps_device_model.dart';
import '../../domain/models/gps_vehicle_status.dart';
import '../providers/gps_providers.dart';
import 'gps_format.dart';
import 'gps_map_layers.dart';
import 'gps_status_bar.dart';
import 'gps_truck_marker.dart';
import 'gps_vehicle_list.dart';
import 'gps_vehicle_panel.dart';
import 'gps_zone_layers.dart';

/// Suivi en temps réel : compteurs, liste groupée, carte et fiche du camion.
/// Desktop/tablette : liste à gauche, carte au centre, fiche à droite.
/// Mobile : carte plein écran + panneau glissant (liste ou fiche).
class GpsLiveView extends ConsumerStatefulWidget {
  const GpsLiveView({super.key});

  @override
  ConsumerState<GpsLiveView> createState() => _GpsLiveViewState();
}

class _GpsLiveViewState extends ConsumerState<GpsLiveView> with AutomaticKeepAliveClientMixin {
  final _map = MapController();
  final _tiles = GpsTileLayersMemo();
  final _search = TextEditingController();
  Timer? _ticker;

  String? _selectedCarId;
  GpsVehicleStatus? _statusFilter;
  String _query = '';
  GpsMapStyle _style = GpsMapMemory.style ?? GpsMapStyle.hybrid;
  bool _showLabels = true;
  bool _mapReady = false;
  bool _initialFitDone = false;

  /// Préférences de carte lues (vue et fond) : la carte s'ouvre directement
  /// sur la dernière vue, sans passer par la vue par défaut puis un recadrage.
  bool _memoryReady = GpsMapMemory.isLoaded;

  /// La carte reste en mémoire quand on change d'onglet (pas de rechargement).
  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    if (!_memoryReady) {
      GpsMapMemory.load().whenComplete(() {
        if (!mounted) return;
        setState(() {
          _memoryReady = true;
          _style = GpsMapMemory.style ?? _style;
        });
      });
    }
    // Rafraîchit les « il y a … » et l'indicateur de fraîcheur.
    _ticker = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _search.dispose();
    _map.dispose();
    super.dispose();
  }

  List<GpsDeviceModel> _filtered(List<GpsDeviceModel> devices) {
    final q = _query.trim().toLowerCase();
    final drivers = ref.read(gpsDriverByTruckProvider);
    return devices.where((d) {
      if (_statusFilter != null && d.status != _statusFilter) return false;
      if (q.isEmpty) return true;
      final driver = d.truckId == null ? '' : (drivers[d.truckId] ?? '').toLowerCase();
      return d.searchText.contains(q) || driver.contains(q);
    }).toList();
  }

  void _select(GpsDeviceModel d, {bool move = true}) {
    setState(() => _selectedCarId = d.carId);
    final p = d.position;
    if (move && p != null && _mapReady) {
      _map.move(p, math.max(_map.camera.zoom, 14));
    }
  }

  void _fitAll(List<GpsDeviceModel> devices) {
    if (!_mapReady) return;
    final points = devices.map((d) => d.position).whereType<LatLng>().toList();
    if (points.isEmpty) return;
    if (points.length == 1) {
      _map.move(points.first, 14);
      return;
    }
    _map.fitCamera(
      CameraFit.bounds(
        bounds: LatLngBounds.fromPoints(points),
        padding: const EdgeInsets.all(70),
        maxZoom: 15,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l10n = AppLocalizations.of(context);
    final devicesAsync = ref.watch(gpsDevicesProvider);

    if (devicesAsync.hasError && !devicesAsync.hasValue) {
      return Center(
        child: Text('${l10n.translate('gps.loadError')}\n${devicesAsync.error}', textAlign: TextAlign.center),
      );
    }
    // La carte s'affiche tout de suite (les tuiles se chargent en parallèle
    // des positions) ; les camions apparaissent dès la première réponse.
    final loading = !devicesAsync.hasValue;
    final devices = devicesAsync.valueOrNull ?? const <GpsDeviceModel>[];
    if (!loading && devices.isEmpty) return const _NoDataState();

    final filtered = _filtered(devices);
    final selected = devices.where((d) => d.carId == _selectedCarId).firstOrNull;

    // Premier cadrage sur les camions, seulement sans vue mémorisée.
    if (!_initialFitDone && _mapReady && !loading) {
      _initialFitDone = true;
      if (!GpsMapMemory.hasCamera) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _fitAll(devices));
      }
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= AppConstants.mobileBreakpoint;
        return wide
            ? _buildWide(context, devices, filtered, selected, constraints.maxWidth, loading: loading)
            : _buildMobile(context, devices, filtered, selected, loading: loading);
      },
    );
  }

  // ─── Desktop / tablette ────────────────────────────────────────────────────

  Widget _buildWide(
    BuildContext context,
    List<GpsDeviceModel> all,
    List<GpsDeviceModel> filtered,
    GpsDeviceModel? selected,
    double width, {
    required bool loading,
  }) {
    final sidebarWidth = width >= AppConstants.desktopBreakpoint ? 380.0 : 320.0;
    final panelWidth = width >= AppConstants.desktopBreakpoint ? 380.0 : 340.0;

    return Row(
      children: [
        Container(
          width: sidebarWidth,
          decoration: const BoxDecoration(
            color: AppColors.backgroundSecondary,
            border: Border(right: BorderSide(color: AppColors.surfaceBorder)),
          ),
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GpsStatusBar(
                selected: _statusFilter,
                compact: true,
                onSelected: (s) => setState(() => _statusFilter = s),
              ),
              const SizedBox(height: 12),
              _SearchField(controller: _search, onChanged: (v) => setState(() => _query = v)),
              const SizedBox(height: 4),
              _FreshnessLine(devices: all),
              Expanded(
                child: GpsVehicleList(
                  devices: filtered,
                  selectedCarId: _selectedCarId,
                  onSelected: _select,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: Stack(
            children: [
              _buildMap(filtered, selected, loading: loading),
              Positioned(
                top: 14,
                right: selected == null ? 14 : panelWidth + 28,
                child: _buildMapControls(filtered),
              ),
              if (selected != null)
                Positioned(
                  top: 14,
                  right: 14,
                  bottom: 14,
                  width: panelWidth,
                  child: _FloatingCard(
                    child: GpsVehiclePanel(
                      key: ValueKey(selected.carId),
                      device: selected,
                      onClose: () => setState(() => _selectedCarId = null),
                      onCenter: () => _select(selected),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  // ─── Mobile ────────────────────────────────────────────────────────────────

  Widget _buildMobile(
    BuildContext context,
    List<GpsDeviceModel> all,
    List<GpsDeviceModel> filtered,
    GpsDeviceModel? selected, {
    required bool loading,
  }) {
    return Stack(
      children: [
        _buildMap(filtered, selected, loading: loading),
        Positioned(
          top: 10,
          left: 12,
          right: 12,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GpsStatusBar(
                selected: _statusFilter,
                compact: true,
                onSelected: (s) => setState(() => _statusFilter = s),
              ),
              const SizedBox(height: 8),
              Align(alignment: Alignment.centerRight, child: _buildMapControls(filtered)),
            ],
          ),
        ),
        DraggableScrollableSheet(
          key: ValueKey(selected?.carId ?? 'list'),
          initialChildSize: selected == null ? 0.32 : 0.5,
          minChildSize: 0.14,
          maxChildSize: 0.92,
          snap: true,
          builder: (context, scroll) => Container(
            decoration: const BoxDecoration(
              color: AppColors.backgroundSecondary,
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
              boxShadow: [BoxShadow(color: Colors.black54, blurRadius: 16)],
            ),
            child: Column(
              children: [
                const SizedBox(height: 8),
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.surfaceBorder,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Expanded(
                  child: selected != null
                      ? GpsVehiclePanel(
                          device: selected,
                          scrollController: scroll,
                          onClose: () => setState(() => _selectedCarId = null),
                          onCenter: () => _select(selected),
                        )
                      : Padding(
                          padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                          child: Column(
                            children: [
                              _SearchField(controller: _search, onChanged: (v) => setState(() => _query = v)),
                              _FreshnessLine(devices: all),
                              Expanded(
                                child: GpsVehicleList(
                                  devices: filtered,
                                  selectedCarId: _selectedCarId,
                                  onSelected: _select,
                                  controller: scroll,
                                ),
                              ),
                            ],
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ─── Carte ─────────────────────────────────────────────────────────────────

  Widget _buildMap(List<GpsDeviceModel> devices, GpsDeviceModel? selected, {required bool loading}) {
    // Vue mémorisée pas encore lue (quelques millisecondes au premier
    // affichage) : on attend pour ne pas charger les tuiles de la vue par défaut.
    if (!_memoryReady) return const ColoredBox(color: AppColors.background, child: SizedBox.expand());

    final positioned = devices.where((d) => d.hasPosition).toList();
    // Le camion sélectionné est dessiné en dernier (au-dessus des autres).
    positioned.sort((a, b) => (a.carId == _selectedCarId ? 1 : 0) - (b.carId == _selectedCarId ? 1 : 0));

    return Stack(
      children: [
        FlutterMap(
          mapController: _map,
          options: MapOptions(
            initialCenter: GpsMapMemory.center ?? gpsDefaultCenter,
            initialZoom: GpsMapMemory.zoom ?? gpsDefaultZoom,
            minZoom: 3,
            maxZoom: 19,
            backgroundColor: AppColors.background,
            interactionOptions: const InteractionOptions(
              flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
            ),
            onMapReady: () => setState(() => _mapReady = true),
            onPositionChanged: (camera, _) => GpsMapMemory.rememberCamera(camera.center, camera.zoom),
            onMapEvent: (event) {
              final settled = event is MapEventMoveEnd ||
                  event is MapEventFlingAnimationEnd ||
                  event is MapEventDoubleTapZoomEnd ||
                  event is MapEventScrollWheelZoom ||
                  (event is MapEventMove && event.source == MapEventSource.mapController);
              if (settled) unawaited(GpsMapMemory.persistCamera());
            },
            onTap: (_, __) {
              if (_selectedCarId != null) setState(() => _selectedCarId = null);
            },
          ),
          children: [
            if (ref.watch(gpsMapTilesEnabledProvider)) ..._tiles.of(_style),
            if (ref.watch(gpsShowZonesProvider))
              ...gpsZoneLayers(ref.watch(gpsZonesProvider).valueOrNull ?? const [], showLabels: _showLabels),
            MarkerLayer(
              markers: [
                for (final d in positioned)
                  gpsTruckMarker(
                    device: d,
                    point: d.position!,
                    selected: d.carId == _selectedCarId,
                    showLabel: _showLabels,
                    onTap: () => _select(d, move: false),
                  ),
              ],
            ),
            GpsMapAttribution(style: _style),
          ],
        ),
        if (loading) const Align(alignment: Alignment.bottomCenter, child: _LoadingChip()),
      ],
    );
  }

  Widget _buildMapControls(List<GpsDeviceModel> devices) {
    final l10n = AppLocalizations.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        GpsMapStyleButton(
          style: _style,
          onChanged: (s) {
            setState(() => _style = s);
            unawaited(GpsMapMemory.saveStyle(s));
          },
        ),
        const SizedBox(height: 8),
        GpsMapButton(
          icon: Iconsax.tag,
          tooltip: l10n.translate('gps.toggleLabels'),
          active: _showLabels,
          onPressed: () => setState(() => _showLabels = !_showLabels),
        ),
        const SizedBox(height: 8),
        GpsMapButton(
          icon: Iconsax.location_tick,
          tooltip: l10n.translate('gps.zones.toggle'),
          active: ref.watch(gpsShowZonesProvider),
          onPressed: () => ref.read(gpsShowZonesProvider.notifier).state = !ref.read(gpsShowZonesProvider),
        ),
        const SizedBox(height: 8),
        GpsMapButton(
          icon: Iconsax.maximize_4,
          tooltip: l10n.translate('gps.fitAll'),
          onPressed: () => _fitAll(devices),
        ),
        const SizedBox(height: 8),
        GpsMapButton(
          icon: Iconsax.add,
          tooltip: l10n.translate('gps.zoomIn'),
          onPressed: () => _map.move(_map.camera.center, _map.camera.zoom + 1),
        ),
        const SizedBox(height: 8),
        GpsMapButton(
          icon: Iconsax.minus,
          tooltip: l10n.translate('gps.zoomOut'),
          onPressed: () => _map.move(_map.camera.center, _map.camera.zoom - 1),
        ),
      ],
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.controller, required this.onChanged});

  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return TextField(
      controller: controller,
      onChanged: onChanged,
      style: const TextStyle(fontSize: 13.5),
      decoration: InputDecoration(
        isDense: true,
        prefixIcon: const Icon(Iconsax.search_normal, size: 18),
        hintText: l10n.translate('gps.searchHint'),
        suffixIcon: controller.text.isEmpty
            ? null
            : IconButton(
                icon: const Icon(Icons.close, size: 18),
                onPressed: () {
                  controller.clear();
                  onChanged('');
                },
              ),
      ),
    );
  }
}

/// « Mis à jour il y a 40 s » + alerte si la synchronisation semble arrêtée.
class _FreshnessLine extends StatelessWidget {
  const _FreshnessLine({required this.devices});

  final List<GpsDeviceModel> devices;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    DateTime? latest;
    for (final d in devices) {
      final u = d.updatedAt;
      if (u != null && (latest == null || u.isAfter(latest))) latest = u;
    }
    final stale = latest == null || DateTime.now().difference(latest) > const Duration(minutes: 5);
    final color = stale ? AppColors.warning : AppColors.success;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Container(width: 7, height: 7, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              stale
                  ? l10n.translate('gps.syncStale')
                  : '${l10n.translate('gps.updated')} ${GpsFormat.ago(l10n, latest)}',
              style: TextStyle(color: stale ? AppColors.warning : AppColors.textTertiary, fontSize: 11.5),
            ),
          ),
          Text(
            '${devices.where((d) => d.hasPosition).length}/${devices.length} ${l10n.translate('gps.located')}',
            style: const TextStyle(color: AppColors.textTertiary, fontSize: 11.5),
          ),
        ],
      ),
    );
  }
}

class _FloatingCard extends StatelessWidget {
  const _FloatingCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.97),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.surfaceBorder),
        boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 24, offset: Offset(0, 8))],
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

/// Aucune balise dans Firestore : la synchronisation n'a pas encore tourné.
/// Pastille « Chargement des positions… » posée sur la carte.
class _LoadingChip extends StatelessWidget {
  const _LoadingChip();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 28),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.95),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.surfaceBorder),
        boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 10)],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: 10),
          Text(l10n.translate('gps.loadingPositions'), style: const TextStyle(fontSize: 12.5)),
        ],
      ),
    );
  }
}

class _NoDataState extends StatelessWidget {
  const _NoDataState();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Iconsax.gps, size: 40, color: AppColors.primary),
              ),
              const SizedBox(height: 20),
              Text(
                l10n.translate('gps.noDataTitle'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.textPrimary, fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Text(
                l10n.translate('gps.noDataBody'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.textSecondary, height: 1.4),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
