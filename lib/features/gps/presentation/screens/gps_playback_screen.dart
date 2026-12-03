import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax/iconsax.dart';
import 'package:latlong2/latlong.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/i18n/app_localizations.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../weighing/domain/models/weighing_record_model.dart';
import '../../domain/models/gps_device_model.dart';
import '../../domain/models/gps_timeline_event.dart';
import '../../domain/models/gps_track_model.dart';
import '../../domain/models/gps_vehicle_status.dart';
import '../providers/gps_providers.dart';
import '../widgets/gps_format.dart';
import '../widgets/gps_map_layers.dart';
import '../widgets/gps_zone_layers.dart';
import '../widgets/gps_truck_marker.dart';

/// Périodes prédéfinies de la Lecture (comme le portail WhatsGPS).
enum GpsPeriod {
  today,
  last24h,
  yesterday,
  thisWeek,
  lastWeek,
  thisMonth,
  lastMonth,
  custom;

  String get l10nKey => 'gps.period.$name';

  /// Bornes en heure locale ; `custom` est géré par l'écran.
  (DateTime, DateTime) range(DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    final weekStart = today.subtract(Duration(days: today.weekday - 1));
    switch (this) {
      case GpsPeriod.today:
      case GpsPeriod.custom:
        return (today, now);
      case GpsPeriod.last24h:
        return (now.subtract(const Duration(hours: 24)), now);
      case GpsPeriod.yesterday:
        return (today.subtract(const Duration(days: 1)), today.subtract(const Duration(milliseconds: 1)));
      case GpsPeriod.thisWeek:
        return (weekStart, now);
      case GpsPeriod.lastWeek:
        return (weekStart.subtract(const Duration(days: 7)), weekStart.subtract(const Duration(milliseconds: 1)));
      case GpsPeriod.thisMonth:
        return (DateTime(now.year, now.month), now);
      case GpsPeriod.lastMonth:
        return (DateTime(now.year, now.month - 1), DateTime(now.year, now.month).subtract(const Duration(milliseconds: 1)));
    }
  }
}

/// Lecture d'un trajet : tracé, arrêts, pesées / pleins, animation et indicateurs.
class GpsPlaybackScreen extends ConsumerStatefulWidget {
  const GpsPlaybackScreen({required this.device, super.key, this.initialRange});

  final GpsDeviceModel device;

  /// Période à ouvrir (depuis les Statistiques) ; par défaut, aujourd'hui.
  final DateTimeRange? initialRange;

  @override
  ConsumerState<GpsPlaybackScreen> createState() => _GpsPlaybackScreenState();
}

class _GpsPlaybackScreenState extends ConsumerState<GpsPlaybackScreen> {
  static const _speeds = [1, 2, 4, 8, 16];

  final _map = MapController();
  Timer? _timer;

  GpsPeriod _period = GpsPeriod.today;
  late DateTime _from;
  late DateTime _to;
  GpsMapStyle _style = GpsMapStyle.hybrid;
  bool _mapReady = false;
  bool _follow = true;
  bool _playing = false;
  int _speed = 4;

  /// Position de lecture, en index de point (fractionnaire pour l'interpolation).
  double _cursor = 0;
  GpsTrack? _fittedTrack;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialRange;
    if (initial != null) {
      _period = GpsPeriod.custom;
      _from = initial.start;
      _to = initial.end;
      return;
    }
    final (from, to) = _period.range(DateTime.now());
    _from = from;
    _to = to;
  }

  @override
  void dispose() {
    _timer?.cancel();
    _map.dispose();
    super.dispose();
  }

  (String, DateTime, DateTime) get _query => (widget.device.carId, _from, _to);

  Future<void> _setPeriod(GpsPeriod p) async {
    var range = p.range(DateTime.now());
    if (p == GpsPeriod.custom) {
      final picked = await showDateRangePicker(
        context: context,
        firstDate: DateTime.now().subtract(const Duration(days: 365)),
        lastDate: DateTime.now(),
        initialDateRange: DateTimeRange(start: _from, end: _to),
      );
      if (picked == null) return;
      final end = DateTime(picked.end.year, picked.end.month, picked.end.day, 23, 59, 59);
      range = (picked.start, end.isAfter(DateTime.now()) ? DateTime.now() : end);
    }
    _pause();
    setState(() {
      _period = p;
      _from = range.$1;
      _to = range.$2;
      _cursor = 0;
      _fittedTrack = null;
    });
  }

  void _togglePlay(GpsTrack track) {
    if (_playing) {
      _pause();
      return;
    }
    if (_cursor >= track.points.length - 1) _cursor = 0;
    setState(() => _playing = true);
    _timer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!mounted) return;
      setState(() {
        // ×1 = un point (≈ 1 min de trajet) par seconde.
        _cursor = (_cursor + 0.1 * _speed).clamp(0, (track.points.length - 1).toDouble());
        if (_cursor >= track.points.length - 1) _pause(notify: false);
      });
      if (_follow && _mapReady) _map.move(_positionAt(track), _map.camera.zoom);
    });
  }

  void _pause({bool notify = true}) {
    _timer?.cancel();
    _timer = null;
    if (notify && mounted) {
      setState(() => _playing = false);
    } else {
      _playing = false;
    }
  }

  void _seekToTime(GpsTrack track, DateTime time) {
    var best = 0;
    for (var i = 0; i < track.points.length; i++) {
      if (track.points[i].time.difference(time).abs() <
          track.points[best].time.difference(time).abs()) {
        best = i;
      }
    }
    setState(() => _cursor = best.toDouble());
    if (_mapReady) _map.move(track.points[best].position, 15);
  }

  LatLng _positionAt(GpsTrack track) {
    final i = _cursor.floor().clamp(0, track.points.length - 1);
    final j = (i + 1).clamp(0, track.points.length - 1);
    final t = _cursor - i;
    final a = track.points[i].position;
    final b = track.points[j].position;
    return LatLng(a.latitude + (b.latitude - a.latitude) * t, a.longitude + (b.longitude - a.longitude) * t);
  }

  void _fit(GpsTrack track) {
    if (!_mapReady || track.isEmpty) return;
    _fittedTrack = track;
    final pts = track.points.map((p) => p.position).toList();
    if (pts.length == 1) {
      _map.move(pts.first, 15);
      return;
    }
    _map.fitCamera(CameraFit.bounds(bounds: LatLngBounds.fromPoints(pts), padding: const EdgeInsets.all(60)));
  }

  List<GpsTimelineEvent> _events(AppLocalizations l10n) {
    final truckId = widget.device.truckId;
    if (truckId == null) return const [];
    final data = ref.watch(gpsTruckEventsProvider((truckId, _from, _to))).valueOrNull;
    if (data == null) return const [];
    final events = <GpsTimelineEvent>[
      for (final w in data.weighings)
        GpsTimelineEvent(
          type: switch (w.location) {
            WeighingLocation.mine => GpsTimelineEventType.weighingMine,
            WeighingLocation.port => GpsTimelineEventType.weighingPort,
            WeighingLocation.storage => GpsTimelineEventType.weighingStorage,
          },
          time: w.createdAt,
          title: '${l10n.translate('gps.event.weighing')} ${w.location.label}',
          detail: [
            '${w.weight.toStringAsFixed(1)} t',
            if ((w.ticketNumber ?? '').isNotEmpty) '${l10n.translate('gps.event.ticket')} ${w.ticketNumber}',
            if ((w.clientName ?? '').isNotEmpty) w.clientName!,
          ].join(' · '),
        ),
      for (final f in data.fuel)
        GpsTimelineEvent(
          type: GpsTimelineEventType.fuel,
          time: f.fulfilledAt!,
          title: l10n.translate('gps.event.fuel'),
          detail: '${f.fulfilledLiters!.toStringAsFixed(0)} L',
        ),
    ]..sort((a, b) => a.time.compareTo(b.time));
    return events;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final trackAsync = ref.watch(gpsTrackProvider(_query));
    final events = _events(l10n);

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.backgroundSecondary,
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.translate('gps.playback.title'), style: const TextStyle(fontSize: 16)),
            Text(
              widget.device.displayName,
              style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
          ],
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(52),
          child: _PeriodBar(period: _period, from: _from, to: _to, onSelected: _setPeriod),
        ),
      ),
      body: SafeArea(
        top: false,
        child: trackAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(child: Text('${l10n.translate('gps.loadError')}\n$e')),
          data: (track) {
            if (_fittedTrack != track && _mapReady) {
              WidgetsBinding.instance.addPostFrameCallback((_) => _fit(track));
            }
            return LayoutBuilder(
              builder: (context, c) {
                final wide = c.maxWidth >= AppConstants.desktopBreakpoint * 0.75;
                final map = _buildMapArea(track, events);
                final side = _SidePanel(
                  track: track,
                  events: events,
                  cursorTime: track.isEmpty ? null : track.points[_cursor.floor()].time,
                  onSeek: (t) => _seekToTime(track, t),
                );
                if (wide) {
                  return Row(
                    children: [
                      Expanded(child: map),
                      Container(
                        width: 360,
                        decoration: const BoxDecoration(
                          color: AppColors.backgroundSecondary,
                          border: Border(left: BorderSide(color: AppColors.surfaceBorder)),
                        ),
                        child: side,
                      ),
                    ],
                  );
                }
                return Column(
                  children: [
                    Expanded(flex: 3, child: map),
                    Expanded(
                      flex: 2,
                      child: ColoredBox(color: AppColors.backgroundSecondary, child: side),
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }

  Widget _buildMapArea(GpsTrack track, List<GpsTimelineEvent> events) {
    final l10n = AppLocalizations.of(context);
    final hasTrack = track.points.isNotEmpty;
    final cursorIndex = hasTrack ? _cursor.floor().clamp(0, track.points.length - 1) : 0;
    final current = hasTrack ? track.points[cursorIndex] : null;
    final traveled = hasTrack
        ? [...track.points.take(cursorIndex + 1).map((p) => p.position), _positionAt(track)]
        : <LatLng>[];

    return Stack(
      children: [
        FlutterMap(
          mapController: _map,
          options: MapOptions(
            initialCenter: widget.device.position ?? gpsDefaultCenter,
            initialZoom: 12,
            maxZoom: 19,
            backgroundColor: AppColors.background,
            interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
            onMapReady: () => setState(() => _mapReady = true),
            onPositionChanged: (_, hasGesture) {
              if (hasGesture && _follow && _playing) setState(() => _follow = false);
            },
          ),
          children: [
            if (ref.watch(gpsMapTilesEnabledProvider)) ...gpsTileLayers(_style),
            if (ref.watch(gpsShowZonesProvider))
              ...gpsZoneLayers(ref.watch(gpsZonesProvider).valueOrNull ?? const []),
            if (hasTrack)
              PolylineLayer(
                polylines: [
                  for (final seg in track.segments)
                    Polyline(
                      points: seg,
                      strokeWidth: 4,
                      color: AppColors.primaryLight.withValues(alpha: 0.75),
                      borderStrokeWidth: 1.5,
                      borderColor: Colors.black45,
                    ),
                  if (traveled.length > 1)
                    Polyline(points: traveled, strokeWidth: 5, color: AppColors.accent),
                ],
              ),
            if (hasTrack)
              MarkerLayer(
                markers: [
                  _flag(track.points.first.position, Iconsax.flag, AppColors.success),
                  _flag(track.points.last.position, Iconsax.flag, AppColors.error),
                  for (final s in track.stops) _stopMarker(s),
                  for (final e in events)
                    if (track.nearestTo(e.time) case final p?) _eventMarker(e, p.position),
                  if (current != null)
                    Marker(
                      point: _positionAt(track),
                      width: 46,
                      height: 46,
                      child: GpsTruckDot(
                        status: current.speed > 3 ? GpsVehicleStatus.enMouvement : GpsVehicleStatus.arrete,
                        heading: current.dir,
                        selected: true,
                      ),
                    ),
                ],
              ),
            GpsMapAttribution(style: _style),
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
                icon: Iconsax.location_tick,
                tooltip: l10n.translate('gps.playback.follow'),
                active: _follow,
                onPressed: () => setState(() => _follow = !_follow),
              ),
              const SizedBox(height: 8),
              GpsMapButton(
                icon: Iconsax.maximize_4,
                tooltip: l10n.translate('gps.fitAll'),
                onPressed: () => _fit(track),
              ),
            ],
          ),
        ),
        if (!hasTrack)
          Center(
            child: Container(
              margin: const EdgeInsets.all(24),
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: AppColors.surface.withValues(alpha: 0.95),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Iconsax.routing, color: AppColors.textTertiary, size: 32),
                  const SizedBox(height: 10),
                  Text(
                    l10n.translate('gps.playback.noTrack'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
          ),
        if (hasTrack)
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: _PlayerBar(
              track: track,
              cursor: _cursor,
              playing: _playing,
              speed: _speed,
              speeds: _speeds,
              onPlay: () => _togglePlay(track),
              onSpeed: (s) => setState(() => _speed = s),
              onSeek: (v) {
                setState(() => _cursor = v);
                if (_follow && _mapReady) _map.move(_positionAt(track), _map.camera.zoom);
              },
            ),
          ),
      ],
    );
  }

  Marker _flag(LatLng p, IconData icon, Color color) => Marker(
        point: p,
        child: Container(
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2),
          ),
          child: Icon(icon, size: 15, color: Colors.white),
        ),
      );

  Marker _stopMarker(GpsStop s) => Marker(
        point: s.position,
        width: 26,
        height: 26,
        child: Tooltip(
          message: '${GpsFormat.time(s.start)} – ${GpsFormat.time(s.end)} · ${GpsFormat.duration(s.duration)}',
          child: Container(
            decoration: BoxDecoration(
              color: AppColors.error,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: Colors.white, width: 1.5),
            ),
            alignment: Alignment.center,
            child: const Text('P', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13)),
          ),
        ),
      );

  Marker _eventMarker(GpsTimelineEvent e, LatLng p) => Marker(
        point: p,
        child: Tooltip(
          message: '${e.title} · ${GpsFormat.time(e.time)}${e.detail == null ? '' : '\n${e.detail}'}',
          child: Container(
            decoration: BoxDecoration(
              color: e.type.color,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 2),
              boxShadow: [BoxShadow(color: e.type.color.withValues(alpha: 0.5), blurRadius: 8)],
            ),
            child: Icon(e.type.icon, size: 15, color: Colors.white),
          ),
        ),
      );
}

// ─── Barre de période ────────────────────────────────────────────────────────

class _PeriodBar extends StatelessWidget {
  const _PeriodBar({
    required this.period,
    required this.from,
    required this.to,
    required this.onSelected,
  });

  final GpsPeriod period;
  final DateTime from;
  final DateTime to;
  final ValueChanged<GpsPeriod> onSelected;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return SizedBox(
      height: 52,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
        children: [
          for (final p in GpsPeriod.values)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                selected: p == period,
                onSelected: (_) => onSelected(p),
                avatar: p == GpsPeriod.custom ? const Icon(Iconsax.calendar_1, size: 16) : null,
                label: Text(
                  p == GpsPeriod.custom && period == GpsPeriod.custom
                      ? '${GpsFormat.day(from)} → ${GpsFormat.day(to)}'
                      : l10n.translate(p.l10nKey),
                ),
                showCheckmark: false,
                selectedColor: AppColors.primary,
                backgroundColor: AppColors.surface,
                labelStyle: TextStyle(
                  color: p == period ? Colors.white : AppColors.textSecondary,
                  fontSize: 12.5,
                ),
                side: BorderSide(color: p == period ? AppColors.primary : AppColors.surfaceBorder),
              ),
            ),
        ],
      ),
    );
  }
}

// ─── Lecteur ─────────────────────────────────────────────────────────────────

class _PlayerBar extends StatelessWidget {
  const _PlayerBar({
    required this.track,
    required this.cursor,
    required this.playing,
    required this.speed,
    required this.speeds,
    required this.onPlay,
    required this.onSpeed,
    required this.onSeek,
  });

  final GpsTrack track;
  final double cursor;
  final bool playing;
  final int speed;
  final List<int> speeds;
  final VoidCallback onPlay;
  final ValueChanged<int> onSpeed;
  final ValueChanged<double> onSeek;

  @override
  Widget build(BuildContext context) {
    final point = track.points[cursor.floor().clamp(0, track.points.length - 1)];
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 8, 14, 8),
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.surfaceBorder),
        boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 18)],
      ),
      child: Row(
        children: [
          IconButton.filled(
            onPressed: onPlay,
            style: IconButton.styleFrom(backgroundColor: AppColors.primary),
            icon: Icon(playing ? Iconsax.pause : Iconsax.play, color: Colors.white),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                    overlayShape: SliderComponentShape.noOverlay,
                  ),
                  child: Slider(
                    value: cursor.clamp(0, (track.points.length - 1).toDouble()),
                    max: (track.points.length - 1).clamp(1, 1 << 30).toDouble(),
                    activeColor: AppColors.accent,
                    inactiveColor: AppColors.surfaceBorder,
                    onChanged: onSeek,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        GpsFormat.dateTimeSec(point.time),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: AppColors.textPrimary, fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        GpsFormat.speed(point.speed),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: point.speed > 3 ? AppColors.success : AppColors.textTertiary,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const Spacer(),
                    PopupMenuButton<int>(
                      tooltip: '',
                      color: AppColors.surface,
                      initialValue: speed,
                      onSelected: onSpeed,
                      itemBuilder: (_) => [for (final s in speeds) PopupMenuItem(value: s, child: Text('×$s'))],
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: AppColors.surfaceLight,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '×$speed',
                          style: const TextStyle(color: AppColors.textPrimary, fontSize: 12, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ─── Panneau latéral : indicateurs + chronologie ─────────────────────────────

class _SidePanel extends StatelessWidget {
  const _SidePanel({
    required this.track,
    required this.events,
    required this.cursorTime,
    required this.onSeek,
  });

  final GpsTrack track;
  final List<GpsTimelineEvent> events;
  final DateTime? cursorTime;
  final ValueChanged<DateTime> onSeek;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final stats = [
      (Iconsax.routing_2, l10n.translate('gps.playback.distance'), GpsFormat.km(track.distanceKm)),
      (Iconsax.timer_1, l10n.translate('gps.playback.drivingTime'), GpsFormat.duration(track.drivingTime)),
      (Iconsax.speedometer, l10n.translate('gps.playback.maxSpeed'), GpsFormat.speed(track.maxSpeed)),
      (Iconsax.status_up, l10n.translate('gps.playback.avgSpeed'), GpsFormat.speed(track.averageSpeed)),
      (Iconsax.stop_circle, l10n.translate('gps.playback.stops'), '${track.stops.length}'),
      (Iconsax.gps, l10n.translate('gps.playback.points'), '${track.points.length}'),
    ];

    // Chronologie : arrêts + événements métier, triés par heure.
    final timeline = <(DateTime, Widget)>[
      for (final s in track.stops)
        (
          s.start,
          _TimelineTile(
            icon: Iconsax.stop_circle,
            color: AppColors.error,
            title: '${l10n.translate('gps.playback.stop')} · ${GpsFormat.duration(s.duration)}',
            subtitle: '${GpsFormat.time(s.start)} – ${GpsFormat.time(s.end)}',
            onTap: () => onSeek(s.start),
          ),
        ),
      for (final e in events)
        (
          e.time,
          _TimelineTile(
            icon: e.type.icon,
            color: e.type.color,
            title: e.title,
            subtitle: [GpsFormat.dateTime(e.time), if (e.detail != null) e.detail!].join(' · '),
            onTap: () => onSeek(e.time),
          ),
        ),
    ]..sort((a, b) => a.$1.compareTo(b.$1));

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        LayoutBuilder(
          builder: (context, c) {
            final w = (c.maxWidth - 16) / 3;
            return Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (icon, label, value) in stats)
                  Container(
                    width: w,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.surfaceBorder),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(icon, size: 15, color: AppColors.textTertiary),
                        const SizedBox(height: 6),
                        Text(
                          value,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.w700, fontSize: 14),
                        ),
                        Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: AppColors.textTertiary, fontSize: 10.5),
                        ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 18),
        Text(
          l10n.translate('gps.playback.timeline'),
          style: const TextStyle(color: AppColors.textSecondary, fontWeight: FontWeight.w700, fontSize: 12.5),
        ),
        const SizedBox(height: 8),
        if (timeline.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              l10n.translate('gps.playback.noEvents'),
              style: const TextStyle(color: AppColors.textTertiary, fontSize: 12.5),
            ),
          )
        else
          for (final (_, tile) in timeline) tile,
        const SizedBox(height: 12),
        Text(
          l10n.translate('gps.playback.sourceNote'),
          style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
        ),
      ],
    );
  }
}

class _TimelineTile extends StatelessWidget {
  const _TimelineTile({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(color: color.withValues(alpha: 0.16), shape: BoxShape.circle),
              child: Icon(icon, size: 15, color: color),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(color: AppColors.textPrimary, fontSize: 13, fontWeight: FontWeight.w600)),
                  Text(subtitle, style: const TextStyle(color: AppColors.textTertiary, fontSize: 11.5)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
