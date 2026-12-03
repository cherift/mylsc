import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax/iconsax.dart';
import 'package:latlong2/latlong.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/i18n/app_localizations.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../auth/presentation/providers/auth_providers.dart';
import '../../../fleet/presentation/providers/fleet_providers.dart';
import '../../domain/models/gps_zone_model.dart';
import '../providers/gps_providers.dart';
import '../widgets/gps_map_layers.dart';
import '../widgets/gps_zone_layers.dart';

/// Création / modification d'une zone : tracé sur la carte (cercle ou polygone)
/// et paramètres (type, alertes, flottes). Pour une zone importée de WhatsGPS,
/// la géométrie est en lecture seule.
class GpsZoneEditorScreen extends ConsumerStatefulWidget {
  const GpsZoneEditorScreen({super.key, this.zone, this.initialCenter});

  /// null : nouvelle zone.
  final GpsZoneModel? zone;

  /// Centre de carte proposé pour une nouvelle zone.
  final LatLng? initialCenter;

  @override
  ConsumerState<GpsZoneEditorScreen> createState() => _GpsZoneEditorScreenState();
}

class _GpsZoneEditorScreenState extends ConsumerState<GpsZoneEditorScreen> {
  static const _minRadius = 50.0;
  static const _maxRadius = 5000.0;

  final _map = MapController();
  late final TextEditingController _name = TextEditingController(text: widget.zone?.name ?? '');

  late GpsZoneType _type = widget.zone?.type ?? GpsZoneType.mine;
  late GpsZoneShape _shape = widget.zone?.shape ?? GpsZoneShape.circle;
  late LatLng? _center = widget.zone?.center;
  late double _radius = (widget.zone?.radiusM ?? 300).clamp(_minRadius, _maxRadius);
  late final List<LatLng> _points = [...?widget.zone?.points];
  late bool _alertOnEnter = widget.zone?.alertOnEnter ?? _type.defaultAlertOnEnter;
  late bool _alertOnExit = widget.zone?.alertOnExit ?? _type.defaultAlertOnExit;
  late final Set<String> _fleetIds = {...?widget.zone?.fleetIds};
  GpsMapStyle _style = GpsMapStyle.hybrid;
  bool _saving = false;
  bool _fitted = false;

  bool get _isNew => widget.zone == null;
  bool get _geometryEditable => !(widget.zone?.isFromWhatsGps ?? false);

  @override
  void dispose() {
    _name.dispose();
    _map.dispose();
    super.dispose();
  }

  GpsZoneModel get _draft => GpsZoneModel(
        id: widget.zone?.id ?? '',
        name: _name.text.trim(),
        type: _type,
        shape: _shape,
        center: _shape == GpsZoneShape.circle ? _center : null,
        radiusM: _shape == GpsZoneShape.circle ? _radius : null,
        points: _shape == GpsZoneShape.polygon ? List.unmodifiable(_points) : const [],
        alertOnEnter: _alertOnEnter,
        alertOnExit: _alertOnExit,
        fleetIds: _fleetIds.toList()..sort(),
        source: widget.zone?.source ?? 'mylsc',
      );

  void _onMapTap(LatLng p) {
    if (!_geometryEditable) return;
    setState(() {
      if (_shape == GpsZoneShape.circle) {
        _center = p;
      } else {
        _points.add(p);
      }
    });
  }

  void _undo() => setState(() {
        if (_shape == GpsZoneShape.polygon && _points.isNotEmpty) {
          _points.removeLast();
        } else if (_shape == GpsZoneShape.circle) {
          _center = null;
        }
      });

  void _clear() => setState(() {
        _points.clear();
        _center = null;
      });

  void _setType(GpsZoneType type) {
    setState(() {
      // Nouvelle zone : alertes par défaut du type (modifiables ensuite).
      if (_isNew) {
        _alertOnEnter = type.defaultAlertOnEnter;
        _alertOnExit = type.defaultAlertOnExit;
      }
      _type = type;
    });
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final draft = _draft;
    String? error;
    if (draft.name.isEmpty) {
      error = l10n.translate('gps.zones.editor.nameRequired');
    } else if (_geometryEditable && !draft.hasGeometry) {
      error = l10n.translate(
        _shape == GpsZoneShape.circle ? 'gps.zones.editor.centerRequired' : 'gps.zones.editor.pointsRequired',
      );
    }
    if (error != null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(error), backgroundColor: AppColors.error));
      return;
    }

    final user = ref.read(authControllerProvider).valueOrNull;
    if (user == null) return;
    setState(() => _saving = true);
    try {
      final repo = ref.read(gpsRepositoryProvider);
      if (_isNew) {
        await repo.createZone(draft, userId: user.id, userName: user.fullName);
      } else {
        await repo.updateZone(draft, userId: user.id);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.translate('gps.zones.editor.saved'))));
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${l10n.translate('gps.zones.editor.saveError')} $e'), backgroundColor: AppColors.error),
      );
    }
  }

  void _fitInitial() {
    if (_fitted) return;
    _fitted = true;
    final zone = widget.zone;
    final fit = zone == null ? null : gpsZonesFit([zone], padding: const EdgeInsets.all(60));
    if (fit != null) {
      _map.fitCamera(fit);
    } else if (widget.initialCenter != null) {
      _map.move(widget.initialCenter!, 14);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.backgroundSecondary,
        title: Text(l10n.translate(_isNew ? 'gps.zones.editor.newTitle' : 'gps.zones.editor.editTitle')),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: _saving
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Iconsax.tick_circle, size: 18),
              label: Text(l10n.translate('gps.zones.editor.save')),
            ),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= AppConstants.mobileBreakpoint;
          if (wide) {
            return Row(
              children: [
                Expanded(child: _buildMap()),
                SizedBox(
                  width: 360,
                  // Material (et non un fond coloré) : effets des interrupteurs visibles.
                  child: Material(
                    color: AppColors.backgroundSecondary,
                    shape: const Border(left: BorderSide(color: AppColors.surfaceBorder)),
                    child: _buildForm(),
                  ),
                ),
              ],
            );
          }
          return Column(
            children: [
              SizedBox(height: constraints.maxHeight * 0.52, child: _buildMap()),
              Expanded(
                child: Material(
                  color: AppColors.backgroundSecondary,
                  shape: const Border(top: BorderSide(color: AppColors.surfaceBorder)),
                  child: _buildForm(),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  // ─── Carte ─────────────────────────────────────────────────────────────────

  Widget _buildMap() {
    final l10n = AppLocalizations.of(context);
    final others = (ref.watch(gpsZonesProvider).valueOrNull ?? const <GpsZoneModel>[])
        .where((z) => z.id != widget.zone?.id)
        .toList();
    final devices = ref.watch(gpsDevicesProvider).valueOrNull ?? const [];
    final draft = _draft;

    return Stack(
      children: [
        FlutterMap(
          mapController: _map,
          options: MapOptions(
            initialCenter: widget.initialCenter ?? gpsDefaultCenter,
            initialZoom: widget.initialCenter != null ? 14 : gpsDefaultZoom,
            minZoom: 3,
            maxZoom: 19,
            backgroundColor: AppColors.background,
            interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
            onMapReady: () => WidgetsBinding.instance.addPostFrameCallback((_) => _fitInitial()),
            onTap: (_, p) => _onMapTap(p),
          ),
          children: [
            if (ref.watch(gpsMapTilesEnabledProvider)) ...gpsTileLayers(_style),
            // Autres zones, pour éviter les chevauchements involontaires.
            ...gpsZoneLayers(others),
            // Camions, en petits points : aide à placer la zone (ex. sur un site).
            CircleLayer(
              circles: [
                for (final d in devices)
                  if (d.position != null)
                    CircleMarker(
                      point: d.position!,
                      radius: 4,
                      color: Colors.white.withValues(alpha: 0.85),
                      borderColor: Colors.black54,
                      borderStrokeWidth: 1,
                    ),
              ],
            ),
            if (_shape == GpsZoneShape.circle && _center != null)
              CircleLayer(
                circles: [
                  CircleMarker(
                    point: _center!,
                    radius: _radius,
                    useRadiusInMeter: true,
                    color: _type.color.withValues(alpha: 0.25),
                    borderColor: _type.color,
                    borderStrokeWidth: 3,
                  ),
                ],
              ),
            if (_shape == GpsZoneShape.polygon && _points.length >= 2)
              PolygonLayer(
                polygons: [
                  Polygon(
                    points: _points,
                    color: _type.color.withValues(alpha: _points.length >= 3 ? 0.25 : 0),
                    borderColor: _type.color,
                    borderStrokeWidth: 3,
                  ),
                ],
              ),
            MarkerLayer(
              markers: [
                if (_shape == GpsZoneShape.circle && _center != null) _handle(_center!, primary: true),
                if (_shape == GpsZoneShape.polygon)
                  for (var i = 0; i < _points.length; i++) _handle(_points[i], primary: i == 0),
              ],
            ),
            GpsMapAttribution(style: _style),
          ],
        ),
        Positioned(
          top: 12,
          left: 12,
          right: 64,
          child: _geometryEditable ? _buildToolbar(l10n) : _ReadOnlyBanner(text: l10n.translate('gps.zones.editor.whatsGpsGeometry')),
        ),
        Positioned(
          top: 12,
          right: 12,
          child: GpsMapStyleButton(style: _style, onChanged: (s) => setState(() => _style = s)),
        ),
        if (draft.areaHa != null)
          Positioned(
            bottom: 22,
            right: 12,
            child: _ReadOnlyBanner(text: '${draft.areaHa!.toStringAsFixed(1)} ha'),
          ),
      ],
    );
  }

  Marker _handle(LatLng p, {required bool primary}) => Marker(
        point: p,
        width: 16,
        height: 16,
        child: Container(
          decoration: BoxDecoration(
            color: primary ? _type.color : Colors.white,
            shape: BoxShape.circle,
            border: Border.all(color: primary ? Colors.white : _type.color, width: 2.5),
            boxShadow: const [BoxShadow(color: Colors.black45, blurRadius: 4)],
          ),
        ),
      );

  Widget _buildToolbar(AppLocalizations l10n) {
    final hint = _shape == GpsZoneShape.circle
        ? l10n.translate('gps.zones.editor.circleHint')
        : l10n.translate('gps.zones.editor.polygonHint').replaceAll('{n}', '${_points.length}');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Material(
              color: AppColors.surface.withValues(alpha: 0.95),
              borderRadius: BorderRadius.circular(22),
              child: SegmentedButton<GpsZoneShape>(
                segments: [
                  ButtonSegment(
                    value: GpsZoneShape.circle,
                    icon: const Icon(Iconsax.record_circle, size: 16),
                    label: Text(l10n.translate('gps.zones.shape.circle')),
                  ),
                  ButtonSegment(
                    value: GpsZoneShape.polygon,
                    icon: const Icon(Iconsax.shapes, size: 16),
                    label: Text(l10n.translate('gps.zones.shape.polygon')),
                  ),
                ],
                selected: {_shape},
                showSelectedIcon: false,
                onSelectionChanged: (s) => setState(() => _shape = s.first),
              ),
            ),
            GpsMapButton(icon: Iconsax.undo, tooltip: l10n.translate('gps.zones.editor.undo'), onPressed: _undo),
            GpsMapButton(icon: Iconsax.trash, tooltip: l10n.translate('gps.zones.editor.clear'), onPressed: _clear),
          ],
        ),
        const SizedBox(height: 8),
        _ReadOnlyBanner(text: hint),
      ],
    );
  }

  // ─── Formulaire ────────────────────────────────────────────────────────────

  Widget _buildForm() {
    final l10n = AppLocalizations.of(context);
    final fleets = ref.watch(allFleetsProvider).valueOrNull ?? const [];
    final zone = widget.zone;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (zone?.isFromWhatsGps ?? false) ...[
          _NoteCard(
            icon: Iconsax.info_circle,
            text: [
              l10n.translate('gps.zones.editor.whatsGpsNote'),
              if (zone!.whatsGpsInAlarm || zone.whatsGpsOutAlarm) l10n.translate('gps.zones.editor.whatsGpsAlarmsNote'),
            ].join('\n'),
          ),
          const SizedBox(height: 14),
        ],
        TextField(
          controller: _name,
          enabled: _geometryEditable,
          decoration: InputDecoration(labelText: l10n.translate('gps.zones.editor.name')),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 14),
        DropdownButtonFormField<GpsZoneType>(
          initialValue: _type,
          decoration: InputDecoration(labelText: l10n.translate('gps.zones.editor.type')),
          dropdownColor: AppColors.surface,
          items: [
            for (final t in GpsZoneType.values)
              DropdownMenuItem(
                value: t,
                child: Row(
                  children: [
                    Icon(t.icon, size: 18, color: t.color),
                    const SizedBox(width: 10),
                    Text(l10n.translate(t.l10nKey)),
                  ],
                ),
              ),
          ],
          onChanged: (t) => t == null ? null : _setType(t),
        ),
        const SizedBox(height: 6),
        Text(
          l10n.translate('gps.zones.typeHint.${_type.value}'),
          style: const TextStyle(color: AppColors.textTertiary, fontSize: 12),
        ),
        if (_geometryEditable && _shape == GpsZoneShape.circle) ...[
          const SizedBox(height: 18),
          Row(
            children: [
              Text(l10n.translate('gps.zones.editor.radius'), style: const TextStyle(color: AppColors.textSecondary)),
              const Spacer(),
              Text(
                _radius >= 1000 ? '${(_radius / 1000).toStringAsFixed(2)} km' : '${_radius.round()} m',
                style: const TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          Slider(
            value: _radius,
            min: _minRadius,
            max: _maxRadius,
            divisions: 99,
            onChanged: (v) => setState(() => _radius = v),
          ),
        ],
        const SizedBox(height: 10),
        Text(l10n.translate('gps.zones.editor.alerts'), style: const TextStyle(color: AppColors.textSecondary)),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _alertOnEnter,
          onChanged: (v) => setState(() => _alertOnEnter = v),
          title: Text(l10n.translate('gps.zones.editor.alertOnEnter')),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _alertOnExit,
          onChanged: (v) => setState(() => _alertOnExit = v),
          title: Text(l10n.translate('gps.zones.editor.alertOnExit')),
        ),
        const SizedBox(height: 10),
        Text(l10n.translate('gps.zones.editor.fleets'), style: const TextStyle(color: AppColors.textSecondary)),
        const SizedBox(height: 4),
        Text(
          l10n.translate('gps.zones.editor.fleetsHint'),
          style: const TextStyle(color: AppColors.textTertiary, fontSize: 12),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilterChip(
              label: Text(l10n.translate('gps.zones.allFleets')),
              selected: _fleetIds.isEmpty,
              onSelected: (_) => setState(_fleetIds.clear),
            ),
            for (final f in fleets.where((f) => f.isActive))
              FilterChip(
                label: Text(f.name),
                selected: _fleetIds.contains(f.id),
                onSelected: (on) => setState(() => on ? _fleetIds.add(f.id) : _fleetIds.remove(f.id)),
              ),
          ],
        ),
        const SizedBox(height: 18),
        _NoteCard(icon: Iconsax.timer_1, text: l10n.translate('gps.zones.editor.delayNote')),
      ],
    );
  }
}

class _ReadOnlyBanner extends StatelessWidget {
  const _ReadOnlyBanner({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 12)),
    );
  }
}

class _NoteCard extends StatelessWidget {
  const _NoteCard({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.info.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.info.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: AppColors.info),
          const SizedBox(width: 10),
          Expanded(
            child: Text(text, style: const TextStyle(color: AppColors.textSecondary, fontSize: 12.5, height: 1.4)),
          ),
        ],
      ),
    );
  }
}
