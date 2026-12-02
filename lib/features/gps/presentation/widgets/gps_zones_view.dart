import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax/iconsax.dart';
import 'package:latlong2/latlong.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/i18n/app_localizations.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../domain/models/gps_device_model.dart';
import '../../domain/models/gps_zone_model.dart';
import '../providers/gps_providers.dart';
import '../screens/gps_zone_editor_screen.dart';
import 'gps_format.dart';
import 'gps_map_layers.dart';
import 'gps_truck_marker.dart';
import 'gps_zone_layers.dart';

/// Onglet « Zones » (G.8) : liste des zones, carte, camions présents et passages.
class GpsZonesView extends ConsumerStatefulWidget {
  const GpsZonesView({super.key});

  @override
  ConsumerState<GpsZonesView> createState() => _GpsZonesViewState();
}

class _GpsZonesViewState extends ConsumerState<GpsZonesView> {
  final _map = MapController();
  final _search = TextEditingController();
  String? _selectedId;
  GpsZoneType? _typeFilter;
  String _query = '';
  GpsMapStyle _style = GpsMapStyle.hybrid;
  bool _mapReady = false;
  bool _initialFitDone = false;
  bool _refreshing = false;

  @override
  void dispose() {
    _search.dispose();
    _map.dispose();
    super.dispose();
  }

  List<GpsZoneModel> _filtered(List<GpsZoneModel> zones) {
    final q = _query.trim().toLowerCase();
    return zones
        .where((z) => _typeFilter == null || z.type == _typeFilter)
        .where((z) => q.isEmpty || z.name.toLowerCase().contains(q))
        .toList();
  }

  void _select(GpsZoneModel zone, {required bool wide}) {
    if (!wide) {
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _GpsZoneDetailPage(zoneId: zone.id)));
      return;
    }
    setState(() => _selectedId = zone.id);
    final fit = gpsZonesFit([zone], padding: const EdgeInsets.fromLTRB(60, 60, 420, 60));
    if (fit != null && _mapReady) _map.fitCamera(fit);
  }

  void _fitAll(List<GpsZoneModel> zones) {
    final fit = gpsZonesFit(zones);
    if (fit != null && _mapReady) _map.fitCamera(fit);
  }

  Future<void> _openEditor([GpsZoneModel? zone]) async {
    LatLng? center;
    if (zone == null && _mapReady) center = _map.camera.center;
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => GpsZoneEditorScreen(zone: zone, initialCenter: center)),
    );
  }

  Future<void> _refreshWhatsGps() async {
    final l10n = AppLocalizations.of(context);
    setState(() => _refreshing = true);
    try {
      final done = await ref.read(gpsRepositoryProvider).refreshWhatsGpsZones();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.translate(done ? 'gps.zones.refreshDone' : 'gps.zones.refreshSkipped'))),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${l10n.translate('gps.zones.refreshError')} $e'), backgroundColor: AppColors.error),
      );
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final zonesAsync = ref.watch(gpsZonesProvider);
    final canManage = ref.watch(gpsCanManageZonesProvider);

    return zonesAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('${l10n.translate('gps.loadError')}\n$e', textAlign: TextAlign.center)),
      data: (zones) {
        final filtered = _filtered(zones);
        final selected = zones.where((z) => z.id == _selectedId).firstOrNull;
        if (!_initialFitDone && _mapReady && zones.isNotEmpty) {
          _initialFitDone = true;
          WidgetsBinding.instance.addPostFrameCallback((_) => _fitAll(zones));
        }

        return LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= AppConstants.mobileBreakpoint;
            final list = _buildList(context, zones, filtered, canManage, wide);
            if (!wide) return list;
            final panelWidth = constraints.maxWidth >= AppConstants.desktopBreakpoint ? 380.0 : 340.0;
            return Row(
              children: [
                Container(
                  width: constraints.maxWidth >= AppConstants.desktopBreakpoint ? 380 : 320,
                  decoration: const BoxDecoration(
                    color: AppColors.backgroundSecondary,
                    border: Border(right: BorderSide(color: AppColors.surfaceBorder)),
                  ),
                  child: list,
                ),
                Expanded(
                  child: Stack(
                    children: [
                      _buildMap(zones, selected),
                      Positioned(
                        top: 14,
                        right: selected == null ? 14 : panelWidth + 28,
                        child: Column(
                          children: [
                            GpsMapStyleButton(style: _style, onChanged: (s) => setState(() => _style = s)),
                            const SizedBox(height: 8),
                            GpsMapButton(
                              icon: Iconsax.maximize_4,
                              tooltip: l10n.translate('gps.fitAll'),
                              onPressed: () => _fitAll(zones),
                            ),
                          ],
                        ),
                      ),
                      if (selected != null)
                        Positioned(
                          top: 14,
                          right: 14,
                          bottom: 14,
                          width: panelWidth,
                          child: Container(
                            decoration: BoxDecoration(
                              color: AppColors.surface.withValues(alpha: 0.97),
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(color: AppColors.surfaceBorder),
                              boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 24, offset: Offset(0, 8))],
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: GpsZoneDetailPanel(
                              key: ValueKey(selected.id),
                              zone: selected,
                              onClose: () => setState(() => _selectedId = null),
                              onEdit: canManage ? () => _openEditor(selected) : null,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildList(
    BuildContext context,
    List<GpsZoneModel> all,
    List<GpsZoneModel> filtered,
    bool canManage,
    bool wide,
  ) {
    final l10n = AppLocalizations.of(context);
    final occupancy = ref.watch(gpsZoneOccupancyProvider);
    final hasWhatsGps = all.any((z) => z.isFromWhatsGps);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _search,
                  onChanged: (v) => setState(() => _query = v),
                  style: const TextStyle(fontSize: 13.5),
                  decoration: InputDecoration(
                    isDense: true,
                    prefixIcon: const Icon(Iconsax.search_normal, size: 18),
                    hintText: l10n.translate('gps.zones.searchHint'),
                  ),
                ),
              ),
              if (canManage) ...[
                const SizedBox(width: 6),
                IconButton(
                  tooltip: l10n.translate('gps.zones.refreshWhatsGps'),
                  onPressed: _refreshing ? null : _refreshWhatsGps,
                  icon: _refreshing
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Iconsax.refresh, size: 20),
                ),
                IconButton.filled(
                  tooltip: l10n.translate('gps.zones.newZone'),
                  onPressed: _openEditor,
                  icon: const Icon(Iconsax.add, size: 20),
                ),
              ],
            ],
          ),
        ),
        SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            children: [
              _TypeChip(
                label: '${l10n.translate('gps.total')} (${all.length})',
                selected: _typeFilter == null,
                color: AppColors.primary,
                onTap: () => setState(() => _typeFilter = null),
              ),
              for (final t in GpsZoneType.values)
                if (all.any((z) => z.type == t))
                  _TypeChip(
                    label: '${l10n.translate(t.l10nKey)} (${all.where((z) => z.type == t).length})',
                    icon: t.icon,
                    color: t.color,
                    selected: _typeFilter == t,
                    onTap: () => setState(() => _typeFilter = _typeFilter == t ? null : t),
                  ),
            ],
          ),
        ),
        Expanded(
          child: all.isEmpty
              ? _EmptyZones(canManage: canManage, onCreate: _openEditor)
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(10, 4, 10, 16),
                  itemCount: filtered.length + (hasWhatsGps ? 1 : 0),
                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                  itemBuilder: (context, i) {
                    if (i == filtered.length) {
                      return Padding(
                        padding: const EdgeInsets.all(8),
                        child: Text(
                          l10n.translate('gps.zones.whatsGpsFooter'),
                          style: const TextStyle(color: AppColors.textTertiary, fontSize: 11.5),
                        ),
                      );
                    }
                    final z = filtered[i];
                    return _ZoneTile(
                      zone: z,
                      count: occupancy[z.id] ?? 0,
                      selected: z.id == _selectedId,
                      onTap: () => _select(z, wide: wide),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildMap(List<GpsZoneModel> zones, GpsZoneModel? selected) {
    final devices = ref.watch(gpsDevicesProvider).valueOrNull ?? const [];
    return FlutterMap(
      mapController: _map,
      options: MapOptions(
        initialCenter: gpsDefaultCenter,
        initialZoom: gpsDefaultZoom,
        minZoom: 3,
        maxZoom: 19,
        backgroundColor: AppColors.background,
        interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
        onMapReady: () => setState(() => _mapReady = true),
      ),
      children: [
        if (ref.watch(gpsMapTilesEnabledProvider)) ...gpsTileLayers(_style),
        ...gpsZoneLayers(
          zones,
          highlightId: selected?.id,
          onTapLabel: (z) => _select(z, wide: true),
        ),
        MarkerLayer(
          markers: [
            for (final d in devices)
              if (d.position != null)
                gpsTruckMarker(
                  device: d,
                  point: d.position!,
                  selected: false,
                  showLabel: false,
                  onTap: () {},
                ),
          ],
        ),
        GpsMapAttribution(style: _style),
      ],
    );
  }
}

/// Détail d'une zone : présents, statistiques et derniers passages.
class GpsZoneDetailPanel extends ConsumerWidget {
  const GpsZoneDetailPanel({
    required this.zone,
    super.key,
    this.onClose,
    this.onEdit,
    this.scrollController,
  });

  final GpsZoneModel zone;
  final VoidCallback? onClose;
  final VoidCallback? onEdit;
  final ScrollController? scrollController;

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(l10n.translate('gps.zones.deleteTitle')),
        content: Text(l10n.translate('gps.zones.deleteBody').replaceAll('{name}', zone.name)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.translate('common.cancel'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.translate('gps.zones.delete')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final user = ref.read(authControllerProvider).valueOrNull;
    if (user == null) return;
    await ref.read(gpsRepositoryProvider).deactivateZone(zone.id, userId: user.id);
    onClose?.call();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final inside = ref.watch(gpsDevicesInZoneProvider(zone.id));
    final visitsAsync = ref.watch(gpsZoneVisitsProvider(zone.id));
    final visits = visitsAsync.valueOrNull ?? const <GpsZoneVisitModel>[];
    final canManage = ref.watch(gpsCanManageZonesProvider);

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final todayVisits = visits.where((v) => !v.enterTime.isBefore(today)).length;
    final closed = visits.where((v) => !v.open && !v.initial).toList();
    final avg = closed.isEmpty
        ? null
        : Duration(minutes: (closed.map((v) => v.duration().inMinutes).reduce((a, b) => a + b) / closed.length).round());

    return ListView(
      controller: scrollController,
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: zone.color.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(12)),
              child: Icon(zone.type.icon, color: zone.color, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    zone.name,
                    style: const TextStyle(color: AppColors.textPrimary, fontSize: 17, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      _Badge(text: l10n.translate(zone.type.l10nKey), color: zone.color),
                      if (zone.isFromWhatsGps) const _Badge(text: 'WhatsGPS', color: AppColors.info),
                      if (zone.alertOnEnter) _Badge(text: l10n.translate('gps.zones.alertEnterShort'), color: AppColors.warning),
                      if (zone.alertOnExit) _Badge(text: l10n.translate('gps.zones.alertExitShort'), color: AppColors.warning),
                    ],
                  ),
                ],
              ),
            ),
            if (onClose != null)
              IconButton(onPressed: onClose, icon: const Icon(Icons.close, size: 20), tooltip: l10n.translate('common.close')),
          ],
        ),
        if (canManage && onEdit != null) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: onEdit,
                  icon: const Icon(Iconsax.edit_2, size: 16),
                  label: Text(l10n.translate('gps.zones.edit')),
                ),
              ),
              if (!zone.isFromWhatsGps) ...[
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(foregroundColor: AppColors.error),
                  onPressed: () => _delete(context, ref),
                  icon: const Icon(Iconsax.trash, size: 16),
                  label: Text(l10n.translate('gps.zones.delete')),
                ),
              ],
            ],
          ),
        ],
        if (!zone.hasGeometry) ...[
          const SizedBox(height: 12),
          Text(l10n.translate('gps.zones.noGeometry'), style: const TextStyle(color: AppColors.warning, fontSize: 12.5)),
        ],
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(child: _Stat(label: l10n.translate('gps.zones.insideNow'), value: '${inside.length}')),
            const SizedBox(width: 8),
            Expanded(child: _Stat(label: l10n.translate('gps.zones.visitsToday'), value: '$todayVisits')),
            const SizedBox(width: 8),
            Expanded(
              child: _Stat(
                label: l10n.translate('gps.zones.avgDuration'),
                value: avg == null ? '—' : GpsFormat.duration(avg),
              ),
            ),
          ],
        ),
        if (zone.areaHa != null || zone.fleetIds.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            [
              if (zone.areaHa != null) '${zone.areaHa!.toStringAsFixed(1)} ha',
              if (zone.shape == GpsZoneShape.circle && zone.radiusM != null)
                '${l10n.translate('gps.zones.editor.radius')} ${zone.radiusM!.round()} m',
              l10n.translate(zone.fleetIds.isEmpty ? 'gps.zones.allFleets' : 'gps.zones.someFleets')
                  .replaceAll('{n}', '${zone.fleetIds.length}'),
            ].join(' · '),
            style: const TextStyle(color: AppColors.textTertiary, fontSize: 12),
          ),
        ],
        const SizedBox(height: 18),
        _SectionTitle(l10n.translate('gps.zones.vehiclesInside')),
        if (inside.isEmpty)
          _Muted(l10n.translate('gps.zones.noVehicleInside'))
        else
          for (final d in inside) _InsideRow(device: d, since: d.zoneSince[zone.id]),
        const SizedBox(height: 18),
        _SectionTitle(l10n.translate('gps.zones.recentVisits')),
        if (visitsAsync.isLoading)
          const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator()))
        else if (visits.isEmpty)
          _Muted(l10n.translate('gps.zones.noVisit'))
        else
          for (final v in visits.take(50)) _VisitRow(visit: v),
      ],
    );
  }
}

/// Détail plein écran sur mobile : carte de la zone + panneau.
class _GpsZoneDetailPage extends ConsumerWidget {
  const _GpsZoneDetailPage({required this.zoneId});

  final String zoneId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final zone = ref.watch(gpsZoneByIdProvider(zoneId));
    final l10n = AppLocalizations.of(context);
    if (zone == null) {
      return Scaffold(appBar: AppBar(), body: Center(child: Text(l10n.translate('gps.zones.notFound'))));
    }
    final canManage = ref.watch(gpsCanManageZonesProvider);
    final devices = ref.watch(gpsDevicesInZoneProvider(zone.id));
    final fit = gpsZonesFit([zone], padding: const EdgeInsets.all(30));

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(backgroundColor: AppColors.backgroundSecondary, title: Text(zone.name)),
      body: Column(
        children: [
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.34,
            child: FlutterMap(
              options: MapOptions(
                initialCenter: zone.anchor ?? gpsDefaultCenter,
                initialZoom: 14,
                initialCameraFit: fit,
                backgroundColor: AppColors.background,
                interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
              ),
              children: [
                if (ref.watch(gpsMapTilesEnabledProvider)) ...gpsTileLayers(GpsMapStyle.hybrid),
                ...gpsZoneLayers([zone], highlightId: zone.id),
                MarkerLayer(
                  markers: [
                    for (final d in devices)
                      if (d.position != null)
                        gpsTruckMarker(device: d, point: d.position!, selected: false, showLabel: true, onTap: () {}),
                  ],
                ),
                const GpsMapAttribution(style: GpsMapStyle.hybrid),
              ],
            ),
          ),
          Expanded(
            child: ColoredBox(
              color: AppColors.backgroundSecondary,
              child: GpsZoneDetailPanel(
                zone: zone,
                onEdit: canManage
                    ? () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => GpsZoneEditorScreen(zone: zone)))
                    : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─── Éléments ────────────────────────────────────────────────────────────────

class _ZoneTile extends StatelessWidget {
  const _ZoneTile({required this.zone, required this.count, required this.selected, required this.onTap});

  final GpsZoneModel zone;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Material(
      color: selected ? AppColors.primary.withValues(alpha: 0.14) : AppColors.surface,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: selected ? AppColors.primary : AppColors.surfaceBorder),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(color: zone.color.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(10)),
                child: Icon(zone.type.icon, color: zone.color, size: 18),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      zone.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      [
                        l10n.translate(zone.type.l10nKey),
                        if (zone.isFromWhatsGps) 'WhatsGPS',
                        if (zone.alertOnEnter || zone.alertOnExit) l10n.translate('gps.zones.withAlerts'),
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: AppColors.textTertiary, fontSize: 11.5),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Tooltip(
                message: l10n.translate('gps.zones.insideNow'),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: count > 0 ? AppColors.success.withValues(alpha: 0.15) : AppColors.surfaceLight,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Iconsax.truck, size: 13, color: count > 0 ? AppColors.success : AppColors.textTertiary),
                      const SizedBox(width: 4),
                      Text(
                        '$count',
                        style: TextStyle(
                          color: count > 0 ? AppColors.success : AppColors.textTertiary,
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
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
    );
  }
}

class _TypeChip extends StatelessWidget {
  const _TypeChip({required this.label, required this.selected, required this.color, required this.onTap, this.icon});

  final String label;
  final bool selected;
  final Color color;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: selected ? color.withValues(alpha: 0.2) : AppColors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: selected ? color : AppColors.surfaceBorder),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[Icon(icon, size: 13, color: color), const SizedBox(width: 5)],
              Text(label, style: TextStyle(color: selected ? AppColors.textPrimary : AppColors.textSecondary, fontSize: 12)),
            ],
          ),
        ),
      ),
    );
  }
}

class _InsideRow extends StatelessWidget {
  const _InsideRow({required this.device, this.since});

  final GpsDeviceModel device;
  final DateTime? since;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: device.status.color, shape: BoxShape.circle)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(device.displayName, style: const TextStyle(color: AppColors.textPrimary, fontSize: 13)),
          ),
          if (since != null)
            Text(
              GpsFormat.duration(DateTime.now().difference(since!)),
              style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
            ),
        ],
      ),
    );
  }
}

class _VisitRow extends StatelessWidget {
  const _VisitRow({required this.visit});

  final GpsZoneVisitModel visit;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final enter = visit.initial ? '≤ ${GpsFormat.dateTime(visit.enterTime)}' : GpsFormat.dateTime(visit.enterTime);
    final exit = visit.open ? l10n.translate('gps.zones.stillInside') : GpsFormat.time(visit.exitTime);
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.backgroundSecondary,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: visit.open ? AppColors.success.withValues(alpha: 0.5) : AppColors.surfaceBorder),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(visit.vehicleLabel, style: const TextStyle(color: AppColors.textPrimary, fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text('$enter → $exit', style: const TextStyle(color: AppColors.textTertiary, fontSize: 11.5)),
              ],
            ),
          ),
          Text(
            GpsFormat.duration(visit.duration()),
            style: TextStyle(
              color: visit.open ? AppColors.success : AppColors.textSecondary,
              fontWeight: FontWeight.w600,
              fontSize: 12.5,
            ),
          ),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.backgroundSecondary,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.surfaceBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value, style: const TextStyle(color: AppColors.textPrimary, fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          Text(label, maxLines: 2, style: const TextStyle(color: AppColors.textTertiary, fontSize: 11)),
        ],
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(6)),
      child: Text(text, style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w600)),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(text, style: const TextStyle(color: AppColors.textSecondary, fontSize: 12.5, fontWeight: FontWeight.w600)),
    );
  }
}

class _Muted extends StatelessWidget {
  const _Muted(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Text(text, style: const TextStyle(color: AppColors.textTertiary, fontSize: 12.5)),
    );
  }
}

class _EmptyZones extends StatelessWidget {
  const _EmptyZones({required this.canManage, required this.onCreate});

  final bool canManage;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Iconsax.location_add, size: 40, color: AppColors.primary),
            const SizedBox(height: 14),
            Text(
              l10n.translate('gps.zones.emptyTitle'),
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.textPrimary, fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              l10n.translate('gps.zones.emptyBody'),
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.textSecondary, height: 1.4),
            ),
            if (canManage) ...[
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: onCreate,
                icon: const Icon(Iconsax.add, size: 18),
                label: Text(l10n.translate('gps.zones.newZone')),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
