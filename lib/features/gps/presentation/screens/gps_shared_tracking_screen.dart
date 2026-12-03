import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax/iconsax.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/i18n/app_localizations.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/pdf_branding.dart';
import '../../data/repositories/gps_share_repository.dart';
import '../../domain/models/gps_device_model.dart';
import '../../domain/models/gps_share_model.dart';
import '../../domain/models/gps_vehicle_status.dart';
import '../providers/gps_providers.dart';
import '../widgets/gps_format.dart';
import '../widgets/gps_map_layers.dart';
import '../widgets/gps_truck_marker.dart';

/// Page publique d'un lien de suivi partagé (`/?suivi={shareId}`) : l'équipe
/// externe saisit le mot de passe, puis voit en direct les véhicules du partage.
/// Aucune connexion Firebase : tout passe par les callables `gpsShareLogin` et
/// `gpsSharePositions`. Rafraîchissement toutes les 30 s.
class GpsSharedTrackingScreen extends ConsumerStatefulWidget {
  const GpsSharedTrackingScreen({required this.shareId, super.key});

  final String shareId;

  static const refreshEvery = Duration(seconds: 30);

  @override
  ConsumerState<GpsSharedTrackingScreen> createState() => _GpsSharedTrackingScreenState();
}

class _GpsSharedTrackingScreenState extends ConsumerState<GpsSharedTrackingScreen> {
  final _password = TextEditingController();
  final _map = MapController();
  Timer? _timer;

  GpsSharedSession? _session;
  GpsSharedSnapshot? _snapshot;
  GpsShareAccessError? _error;
  DateTime? _lastUpdate;
  bool _loggingIn = false;
  bool _restoring = true;
  bool _obscure = true;
  bool _mapReady = false;
  bool _fitted = false;
  bool _showLabels = true;
  String? _selectedCarId;
  GpsMapStyle _style = GpsMapStyle.hybrid;
  final _tiles = GpsTileLayersMemo();

  String get _prefsKey => 'gps_share_session_${widget.shareId}';

  @override
  void initState() {
    super.initState();
    _restoreSession();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _password.dispose();
    _map.dispose();
    super.dispose();
  }

  // =============== SESSION ===============

  /// Session gardée dans le navigateur (confort : pas de mot de passe à chaque
  /// rechargement). Le stockage peut être indisponible : on redemande alors le mot de passe.
  Future<void> _restoreSession() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw != null) {
        final session = GpsSharedSession.fromJson(widget.shareId, Map<String, dynamic>.from(jsonDecode(raw) as Map));
        if (session.isValid) {
          _session = session;
          unawaited(_refresh());
          _startTimer();
        }
      }
    } catch (_) {
      // Stockage indisponible ou illisible : connexion manuelle.
    }
    if (mounted) setState(() => _restoring = false);
  }

  Future<void> _saveSession(GpsSharedSession? session) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (session == null) {
        await prefs.remove(_prefsKey);
      } else {
        await prefs.setString(_prefsKey, jsonEncode(session.toJson()));
      }
    } catch (_) {
      // Sans stockage, la session ne dure que le temps de l'onglet.
    }
  }

  Future<void> _login() async {
    final password = _password.text.trim();
    if (password.isEmpty || _loggingIn) return;
    setState(() {
      _loggingIn = true;
      _error = null;
    });
    try {
      final session = await ref.read(gpsShareRepositoryProvider).login(widget.shareId, password);
      _session = session;
      _password.clear();
      await _saveSession(session);
      await _refresh();
      _startTimer();
    } on GpsShareAccessException catch (e) {
      if (mounted) setState(() => _error = e.error);
    } catch (_) {
      if (mounted) setState(() => _error = GpsShareAccessError.network);
    } finally {
      if (mounted) setState(() => _loggingIn = false);
    }
  }

  void _logout({GpsShareAccessError? reason}) {
    _timer?.cancel();
    unawaited(_saveSession(null));
    setState(() {
      _session = null;
      _snapshot = null;
      _error = reason;
      _fitted = false;
      _mapReady = false;
      _selectedCarId = null;
    });
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(GpsSharedTrackingScreen.refreshEvery, (_) => _refresh());
  }

  Future<void> _refresh() async {
    final session = _session;
    if (session == null) return;
    if (!session.isValid) return _logout(reason: GpsShareAccessError.sessionExpired);
    try {
      final snapshot = await ref.read(gpsShareRepositoryProvider).positions(session);
      if (!mounted) return;
      setState(() {
        _snapshot = snapshot;
        _lastUpdate = DateTime.now();
        _error = null;
      });
      _fitIfNeeded();
    } on GpsShareAccessException catch (e) {
      if (!mounted) return;
      if (e.error == GpsShareAccessError.network) {
        setState(() => _error = e.error);
      } else {
        _logout(reason: e.error);
      }
    } catch (_) {
      // Réseau momentanément indisponible : on garde les dernières positions.
      if (mounted) setState(() => _error = GpsShareAccessError.network);
    }
  }

  // =============== CARTE ===============

  List<GpsDeviceModel> get _vehicles {
    final list = [...?_snapshot?.vehicles]..sort((a, b) {
        final byStatus = a.status.index.compareTo(b.status.index);
        return byStatus != 0 ? byStatus : a.displayName.compareTo(b.displayName);
      });
    return list;
  }

  void _fitIfNeeded() {
    if (_fitted || !_mapReady) return;
    final points = [
      for (final v in _vehicles)
        if (v.position != null) v.position!
    ];
    if (points.isEmpty) return;
    _fitted = true;
    _fitPoints(points);
  }

  void _fitPoints(List<LatLng> points) {
    if (!_mapReady || points.isEmpty) return;
    if (points.length == 1) {
      _map.move(points.first, 14);
    } else {
      _map.fitCamera(
          CameraFit.bounds(bounds: LatLngBounds.fromPoints(points), padding: const EdgeInsets.all(56), maxZoom: 15));
    }
  }

  void _select(GpsDeviceModel v, {bool closeSheet = false}) {
    setState(() => _selectedCarId = v.carId);
    if (v.position != null && _mapReady) _map.move(v.position!, _map.camera.zoom < 13 ? 14 : _map.camera.zoom);
    if (closeSheet) Navigator.of(context).maybePop();
  }

  // =============== INTERFACE ===============

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: _restoring
            ? const Center(child: CircularProgressIndicator())
            : _session == null
                ? _buildLogin(context)
                : _buildTracking(context),
      ),
    );
  }

  /// Logo de l'app + « My LSC by Sogela ». [compact] : logo seul (mobile).
  Widget _brand({bool compact = false}) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Fond blanc : le logo bleu reste lisible sur le thème sombre.
          Container(
            width: 36,
            height: 36,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10)),
            child: Image.asset(PdfBranding.logoAsset, fit: BoxFit.contain),
          ),
          if (!compact) ...[
            const SizedBox(width: 10),
            const Flexible(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: AppConstants.appName,
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                    ),
                    TextSpan(
                      text: ' ${AppConstants.companyBrand}',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      );

  Widget _buildLogin(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final error = _error;
    final blocking = error == GpsShareAccessError.expired || error == GpsShareAccessError.revoked;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppColors.surfaceBorder),
            ),
            child: AutofillGroup(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(alignment: Alignment.centerLeft, child: _brand()),
                  const SizedBox(height: 22),
                  Text(
                    l10n.translate('gps.shared.title'),
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    l10n.translate('gps.shared.loginHint'),
                    style: const TextStyle(color: AppColors.textSecondary, fontSize: 13.5, height: 1.4),
                  ),
                  const SizedBox(height: 20),
                  if (!blocking) ...[
                    TextField(
                      controller: _password,
                      obscureText: _obscure,
                      autofocus: true,
                      autofillHints: const [AutofillHints.password],
                      onSubmitted: (_) => _login(),
                      decoration: InputDecoration(
                        labelText: l10n.translate('gps.shared.password'),
                        prefixIcon: const Icon(Iconsax.lock, size: 18),
                        suffixIcon: IconButton(
                          tooltip: l10n.translate(_obscure ? 'gps.shared.showPassword' : 'gps.shared.hidePassword'),
                          icon: Icon(_obscure ? Iconsax.eye : Iconsax.eye_slash, size: 18),
                          onPressed: () => setState(() => _obscure = !_obscure),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],
                  if (error != null)
                    Container(
                      margin: const EdgeInsets.only(bottom: 14),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppColors.error.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        children: [
                          const Icon(Iconsax.warning_2, size: 18, color: AppColors.error),
                          const SizedBox(width: 8),
                          Expanded(child: Text(l10n.translate(error.l10nKey), style: const TextStyle(fontSize: 13))),
                        ],
                      ),
                    ),
                  if (!blocking)
                    FilledButton(
                      onPressed: _loggingIn ? null : _login,
                      style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
                      child: _loggingIn
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : Text(l10n.translate('gps.shared.open')),
                    ),
                  const SizedBox(height: 16),
                  Text(
                    l10n.translate('gps.shared.privacy'),
                    style: const TextStyle(color: AppColors.textTertiary, fontSize: 11.5, height: 1.35),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTracking(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final vehicles = _vehicles;
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= AppConstants.tabletBreakpoint;
        final header = _buildHeader(l10n, wide);
        final map = _buildMap(l10n, vehicles, wide);
        if (wide) {
          return Column(
            children: [
              header,
              Expanded(
                child: Row(
                  children: [
                    Container(
                      width: 340,
                      decoration: const BoxDecoration(
                        color: AppColors.backgroundSecondary,
                        border: Border(right: BorderSide(color: AppColors.surfaceBorder)),
                      ),
                      child: _buildList(l10n, vehicles),
                    ),
                    Expanded(child: map),
                  ],
                ),
              ),
            ],
          );
        }
        return Column(children: [header, Expanded(child: map)]);
      },
    );
  }

  Widget _buildHeader(AppLocalizations l10n, bool wide) {
    final snapshot = _snapshot;
    final name = snapshot?.name ?? _session?.name ?? '';
    final expires = snapshot?.expiresAt ?? _session?.expiresAt;
    final counts = <GpsVehicleStatus, int>{};
    for (final v in _vehicles) {
      counts[v.status] = (counts[v.status] ?? 0) + 1;
    }
    return Container(
      padding: EdgeInsets.fromLTRB(wide ? 18 : 12, 10, 8, 10),
      decoration: const BoxDecoration(
        color: AppColors.backgroundSecondary,
        border: Border(bottom: BorderSide(color: AppColors.surfaceBorder)),
      ),
      child: Row(
        children: [
          _brand(compact: !wide),
          SizedBox(width: wide ? 18 : 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name,
                    overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                const SizedBox(height: 2),
                Text(
                  [
                    l10n.translate('gps.shared.vehicles').replaceAll('{n}', '${_vehicles.length}'),
                    if (_lastUpdate != null) '${l10n.translate('gps.updated')} ${GpsFormat.time(_lastUpdate)}',
                    if (expires != null && wide) '${l10n.translate('gps.shared.until')} ${GpsFormat.dateTime(expires)}',
                  ].join(' · '),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: _error == GpsShareAccessError.network ? AppColors.warning : AppColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          if (wide)
            for (final s in GpsVehicleStatus.values)
              if ((counts[s] ?? 0) > 0)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Tooltip(
                    message: l10n.translate(s.l10nKey),
                    child: Chip(
                      visualDensity: VisualDensity.compact,
                      avatar: Icon(s.icon, size: 15, color: s.color),
                      label: Text('${counts[s]}'),
                    ),
                  ),
                ),
          IconButton(
            tooltip: l10n.translate('gps.shared.refresh'),
            icon: const Icon(Iconsax.refresh, size: 20),
            onPressed: _refresh,
          ),
          IconButton(
            tooltip: l10n.translate('gps.shared.logout'),
            icon: const Icon(Iconsax.logout, size: 20),
            onPressed: _logout,
          ),
        ],
      ),
    );
  }

  Widget _buildList(AppLocalizations l10n, List<GpsDeviceModel> vehicles, {bool inSheet = false}) {
    if (_snapshot == null) return const Center(child: CircularProgressIndicator());
    if (vehicles.isEmpty) {
      return Center(
        child: Text(l10n.translate('gps.noVehicle'), style: const TextStyle(color: AppColors.textSecondary)),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(10),
      itemCount: vehicles.length,
      separatorBuilder: (_, __) => const SizedBox(height: 6),
      itemBuilder: (context, i) {
        final v = vehicles[i];
        final selected = v.carId == _selectedCarId;
        final details = [
          l10n.translate(v.status.l10nKey),
          if (v.statusSince != null) GpsFormat.duration(DateTime.now().difference(v.statusSince!)),
          if (v.status == GpsVehicleStatus.enMouvement) GpsFormat.speed(v.speed),
        ];
        return Material(
          color: selected ? AppColors.surfaceLight : AppColors.surface,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _select(v, closeSheet: inSheet),
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Row(
                children: [
                  Icon(v.status.icon, color: v.status.color, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          v.displayName,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                        ),
                        Text(
                          details.join(' · '),
                          style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  Text(GpsFormat.time(v.pointTime),
                      style: const TextStyle(color: AppColors.textTertiary, fontSize: 11.5)),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  void _openSheet(AppLocalizations l10n) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.backgroundSecondary,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.6,
        child: _buildList(l10n, _vehicles, inSheet: true),
      ),
    );
  }

  Widget _buildMap(AppLocalizations l10n, List<GpsDeviceModel> vehicles, bool wide) {
    final positioned = vehicles.where((v) => v.position != null).toList();
    final selected = vehicles.where((v) => v.carId == _selectedCarId).firstOrNull;
    return Stack(
      children: [
        FlutterMap(
          mapController: _map,
          options: MapOptions(
            initialCenter: gpsDefaultCenter,
            initialZoom: gpsDefaultZoom,
            minZoom: 3,
            maxZoom: 19,
            backgroundColor: AppColors.background,
            interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
            onMapReady: () {
              _mapReady = true;
              _fitIfNeeded();
            },
            onTap: (_, __) {
              if (_selectedCarId != null) setState(() => _selectedCarId = null);
            },
          ),
          children: [
            if (ref.watch(gpsMapTilesEnabledProvider)) ..._tiles.of(_style),
            MarkerLayer(
              markers: [
                for (final v in positioned)
                  gpsTruckMarker(
                    device: v,
                    point: v.position!,
                    selected: v.carId == _selectedCarId,
                    showLabel: _showLabels,
                    onTap: () => _select(v),
                  ),
              ],
            ),
          ],
        ),
        Positioned(
          top: 12,
          right: 12,
          child: Column(
            children: [
              GpsMapStyleButton(style: _style, onChanged: (s) => setState(() => _style = s)),
              const SizedBox(height: 8),
              GpsMapButton(
                icon: Iconsax.tag,
                tooltip: l10n.translate('gps.toggleLabels'),
                active: _showLabels,
                onPressed: () => setState(() => _showLabels = !_showLabels),
              ),
              const SizedBox(height: 8),
              GpsMapButton(
                icon: Iconsax.maximize_4,
                tooltip: l10n.translate('gps.fitAll'),
                onPressed: () => _fitPoints([for (final v in positioned) v.position!]),
              ),
            ],
          ),
        ),
        Positioned(left: 8, bottom: 8, child: GpsMapAttribution(style: _style)),
        if (selected != null)
          Positioned(
            left: 12,
            right: wide ? null : 12,
            bottom: wide ? 36 : 76,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: _SelectedCard(vehicle: selected, onClose: () => setState(() => _selectedCarId = null)),
            ),
          ),
        if (!wide)
          Positioned(
            left: 12,
            right: 12,
            bottom: 24,
            child: FilledButton.icon(
              onPressed: () => _openSheet(l10n),
              icon: const Icon(Iconsax.truck, size: 18),
              label: Text(l10n.translate('gps.shared.vehicles').replaceAll('{n}', '${vehicles.length}')),
              style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 13)),
            ),
          ),
      ],
    );
  }
}

class _SelectedCard extends StatelessWidget {
  const _SelectedCard({required this.vehicle, required this.onClose});

  final GpsDeviceModel vehicle;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final v = vehicle;
    Widget row(String label, String value) => Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Row(
            children: [
              SizedBox(
                width: 110,
                child: Text(label, style: const TextStyle(color: AppColors.textTertiary, fontSize: 12)),
              ),
              Expanded(child: Text(value, style: const TextStyle(fontSize: 12.5))),
            ],
          ),
        );
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 12),
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.97),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.surfaceBorder),
        boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 18, offset: Offset(0, 6))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(v.status.icon, color: v.status.color, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(v.displayName,
                    overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
              IconButton(
                  onPressed: onClose, icon: const Icon(Icons.close, size: 18), visualDensity: VisualDensity.compact),
            ],
          ),
          row(
            l10n.translate('gps.shared.status'),
            [
              l10n.translate(v.status.l10nKey),
              if (v.statusSince != null) GpsFormat.duration(DateTime.now().difference(v.statusSince!)),
            ].join(' · '),
          ),
          row(l10n.translate('gps.speed'), GpsFormat.speed(v.speed)),
          row(l10n.translate('gps.lastFix'),
              '${GpsFormat.dateTime(v.pointTime)} (${GpsFormat.ago(l10n, v.pointTime)})'),
          if (v.position != null) row(l10n.translate('gps.coordinates'), GpsFormat.coords(v.lat!, v.lon!)),
        ],
      ),
    );
  }
}
