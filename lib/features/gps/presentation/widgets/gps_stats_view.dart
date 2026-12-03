import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/i18n/app_localizations.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../fleet/domain/models/fleet_model.dart';
import '../../domain/models/gps_alert_model.dart';
import '../../domain/models/gps_daily_stat_model.dart';
import '../../domain/models/gps_device_model.dart';
import '../providers/gps_providers.dart';
import '../screens/gps_playback_screen.dart';
import 'gps_format.dart';
import 'gps_report_alerts.dart';
import 'gps_stats_export.dart';

enum _StatsView { overview, daily, alerts }

enum _SortColumn { vehicle, fleet, date, km, overSpeed, maxSpeed, maxSpeedDuration, stops }

/// Ligne affichée (vue d'ensemble : une par balise ; par jour : une par balise et par jour).
class _Row {
  const _Row({
    required this.device,
    required this.km,
    required this.overSpeed,
    required this.stops,
    required this.hasData,
    required this.provisional,
    this.maxSpeed,
    this.maxSpeedDuration,
    this.day,
  });

  final GpsDeviceModel device;
  final DateTime? day;
  final double km;
  final int overSpeed;

  /// Vitesse maximale des excès (km/h), d'après les alarmes reçues.
  final double? maxSpeed;

  /// Durée de l'excès de vitesse le plus rapide (calculée par le serveur).
  final Duration? maxSpeedDuration;
  final int stops;
  final bool hasData;
  final bool provisional;
}

/// Onglet « Rapports » (G.7) : vue d'ensemble de la flotte (km, excès de vitesse,
/// arrêts), kilométrage jour par jour et récapitulatif des alertes, avec exports.
class GpsStatsView extends ConsumerStatefulWidget {
  const GpsStatsView({super.key});

  /// Période maximale (comme le portail WhatsGPS : un mois).
  static const maxDays = 31;

  @override
  ConsumerState<GpsStatsView> createState() => _GpsStatsViewState();
}

class _GpsStatsViewState extends ConsumerState<GpsStatsView> {
  static const _pageSize = 20;
  static const _periods = [
    GpsPeriod.today,
    GpsPeriod.yesterday,
    GpsPeriod.thisWeek,
    GpsPeriod.lastWeek,
    GpsPeriod.thisMonth,
    GpsPeriod.lastMonth,
    GpsPeriod.custom,
  ];
  static final _dayFormat = DateFormat('dd/MM/yyyy');
  static final _kmFormat = NumberFormat('#,##0.0', 'fr');
  static final _countFormat = NumberFormat('#,##0', 'fr');

  final _search = TextEditingController();
  GpsPeriod _period = GpsPeriod.today;
  late DateTime _fromDay;
  late DateTime _toDay;
  String? _fleetId;
  String _query = '';
  _StatsView _view = _StatsView.overview;
  GpsAlertCategory? _alertCategory;
  _SortColumn _sort = _SortColumn.km;
  bool _ascending = false;
  int _page = 0;

  @override
  void initState() {
    super.initState();
    _applyPeriod(GpsPeriod.today);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  static DateTime _utcDay(DateTime t) => DateTime.utc(t.year, t.month, t.day);

  GpsStatsQuery get _statsQuery => (fromDay: _fromDay, toDay: _toDay, fleetId: _fleetId);

  void _applyPeriod(GpsPeriod p) {
    final (from, to) = p.range(DateTime.now());
    _period = p;
    _fromDay = _utcDay(from);
    _toDay = _utcDay(to);
    _page = 0;
  }

  Future<void> _selectPeriod(GpsPeriod p) async {
    if (p != GpsPeriod.custom) {
      setState(() => _applyPeriod(p));
      return;
    }
    final l10n = AppLocalizations.of(context);
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: now.subtract(const Duration(days: 365)),
      lastDate: now,
      initialDateRange: DateTimeRange(
        start: DateTime(_fromDay.year, _fromDay.month, _fromDay.day),
        end: DateTime(_toDay.year, _toDay.month, _toDay.day),
      ),
    );
    if (picked == null || !mounted) return;
    var start = _utcDay(picked.start);
    final end = _utcDay(picked.end);
    if (end.difference(start).inDays + 1 > GpsStatsView.maxDays) {
      start = end.subtract(const Duration(days: GpsStatsView.maxDays - 1));
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(l10n.translate('gps.stats.maxRange'))));
    }
    setState(() {
      _period = GpsPeriod.custom;
      _fromDay = start;
      _toDay = end;
      _page = 0;
    });
  }

  void _reset() {
    _search.clear();
    setState(() {
      _applyPeriod(GpsPeriod.today);
      _fleetId = null;
      _query = '';
      _alertCategory = null;
      _sort = _SortColumn.km;
      _ascending = false;
    });
  }

  void _setSort(_SortColumn c) {
    setState(() {
      if (_sort == c) {
        _ascending = !_ascending;
      } else {
        _sort = c;
        _ascending = c == _SortColumn.vehicle || c == _SortColumn.fleet;
      }
      _page = 0;
    });
  }

  String get _periodLabel => _fromDay == _toDay
      ? _dayFormat.format(_fromDay)
      : '${_dayFormat.format(_fromDay)} → ${_dayFormat.format(_toDay)}';

  // =============== DONNÉES ===============

  List<_Row> _rows(GpsStatsReport report, Map<String, String> fleetNames) {
    final q = _query.trim().toLowerCase();
    bool matches(GpsDeviceModel d) => q.isEmpty || d.searchText.contains(q);

    final List<_Row> rows;
    if (_view == _StatsView.overview) {
      rows = [
        for (final r in report.rows)
          if (matches(r.device))
            _Row(
              device: r.device,
              km: r.km,
              overSpeed: r.overSpeedCount,
              maxSpeed: r.maxOverSpeed,
              maxSpeedDuration: r.maxOverSpeedDuration,
              stops: r.stopCount,
              hasData: r.hasData,
              provisional: r.provisional,
            ),
      ];
    } else {
      final byCar = {for (final d in report.devices) d.carId: d};
      rows = [
        for (final s in report.daily)
          if (byCar[s.carId] case final device? when matches(device))
            _Row(
              device: device,
              day: s.day,
              km: s.km ?? 0,
              overSpeed: s.overSpeedCount ?? 0,
              maxSpeed: report.maxOverSpeedOn(s.carId, s.day),
              maxSpeedDuration: report.maxOverSpeedDurationOn(s.carId, s.day),
              stops: s.stopCount ?? 0,
              hasData: true,
              provisional: s.isProvisional,
            ),
      ];
    }

    int compare(_Row a, _Row b) {
      final c = switch (_sort) {
        _SortColumn.vehicle => a.device.displayName.compareTo(b.device.displayName),
        _SortColumn.fleet => (fleetNames[a.device.fleetId] ?? '~').compareTo(fleetNames[b.device.fleetId] ?? '~'),
        _SortColumn.date => (a.day ?? DateTime(0)).compareTo(b.day ?? DateTime(0)),
        _SortColumn.km => a.km.compareTo(b.km),
        _SortColumn.overSpeed => a.overSpeed.compareTo(b.overSpeed),
        _SortColumn.maxSpeed => (a.maxSpeed ?? -1).compareTo(b.maxSpeed ?? -1),
        _SortColumn.maxSpeedDuration =>
          (a.maxSpeedDuration?.inSeconds ?? -1).compareTo(b.maxSpeedDuration?.inSeconds ?? -1),
        _SortColumn.stops => a.stops.compareTo(b.stops),
      };
      if (c != 0) return _ascending ? c : -c;
      // Départage stable : jour récent d'abord, puis nom.
      final byDay = (b.day ?? DateTime(0)).compareTo(a.day ?? DateTime(0));
      return byDay != 0 ? byDay : a.device.displayName.compareTo(b.device.displayName);
    }

    return rows..sort(compare);
  }

  Map<String, String> _fleetNames(List<FleetModel> fleets) => {for (final f in fleets) f.id: f.name};

  // =============== EXPORT ===============

  List<(String, String)> _exportFilters(AppLocalizations l10n, Map<String, String> fleetNames, int vehicles) => [
        (l10n.translate('common.exportPeriod'), _periodLabel),
        (
          l10n.translate('common.exportFleets'),
          _fleetId == null ? l10n.translate('gps.stats.allFleets') : (fleetNames[_fleetId] ?? _fleetId!),
        ),
        if (_view == _StatsView.alerts)
          (
            l10n.translate('gps.stats.col.type'),
            _alertCategory == null
                ? l10n.translate('gps.stats.alerts.allTypes')
                : l10n.translate(_alertCategory!.l10nKey),
          ),
        if (_query.trim().isNotEmpty) (l10n.translate('gps.stats.searchLabel'), _query.trim()),
        (l10n.translate('gps.stats.devices'), '$vehicles'),
      ];

  List<GpsAlertStatRow> _alertRows(GpsStatsReport report) =>
      gpsReportAlertRows(report, category: _alertCategory, query: _query);

  Future<void> _runExport(String format, GpsStatsTable table) async {
    final l10n = AppLocalizations.of(context);
    try {
      switch (format) {
        case 'csv':
          await GpsStatsExport.csv(table);
        case 'xlsx':
          await GpsStatsExport.excel(table);
        default:
          await GpsStatsExport.pdf(table);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${l10n.translate('gps.stats.exportError')} $e'), backgroundColor: AppColors.error),
      );
    }
  }

  Future<void> _export(String format, GpsStatsReport report, Map<String, String> fleetNames) async {
    final l10n = AppLocalizations.of(context);
    if (_view == _StatsView.alerts) {
      final rows = _alertRows(report);
      final filters = _exportFilters(l10n, fleetNames, rows.length);
      final note = report.alertsTruncated ? l10n.translate('gps.stats.alerts.truncated') : null;
      final detail = format.startsWith('detail_');
      final table = detail
          ? gpsReportAlertsDetailTable(l10n, rows, fleetNames: fleetNames, filters: filters, note: note)
          : gpsReportAlertsTable(l10n, rows, fleetNames: fleetNames, filters: filters, note: note);
      return _runExport(detail ? format.substring(7) : format, table);
    }
    final rows = _rows(report, fleetNames);
    final daily = _view == _StatsView.daily;
    final headers = [
      l10n.translate('gps.stats.col.index'),
      l10n.translate('gps.stats.col.vehicle'),
      l10n.translate('gps.stats.col.fleet'),
      if (daily) l10n.translate('gps.stats.col.date'),
      l10n.translate('gps.stats.col.distance'),
      l10n.translate('gps.stats.col.overSpeed'),
      l10n.translate('gps.stats.col.maxSpeed'),
      l10n.translate('gps.stats.col.maxSpeedDuration'),
      l10n.translate('gps.stats.col.stops'),
    ];
    String speed(double? v) => v == null ? '' : '${v.round()}';
    String duration(Duration? d) => d == null ? '' : GpsFormat.duration(d);
    _Row? fastest;
    for (final r in rows) {
      if (r.maxSpeed != null && (fastest == null || r.maxSpeed! > fastest.maxSpeed!)) fastest = r;
    }
    final maxSpeed = fastest?.maxSpeed;
    final data = [
      for (var i = 0; i < rows.length; i++)
        [
          '${i + 1}',
          rows[i].device.displayName,
          fleetNames[rows[i].device.fleetId] ?? '',
          if (daily) _dayFormat.format(rows[i].day!),
          rows[i].km.toStringAsFixed(2),
          '${rows[i].overSpeed}',
          speed(rows[i].maxSpeed),
          duration(rows[i].maxSpeedDuration),
          '${rows[i].stops}',
        ],
    ];
    final total = [
      '',
      l10n.translate('gps.stats.total'),
      '',
      if (daily) '',
      rows.fold(0.0, (s, r) => s + r.km).toStringAsFixed(2),
      '${rows.fold(0, (s, r) => s + r.overSpeed)}',
      speed(maxSpeed),
      duration(fastest?.maxSpeedDuration),
      '${rows.fold(0, (s, r) => s + r.stops)}',
    ];
    final table = GpsStatsTable(
      title: '${l10n.translate('gps.stats.title')} — '
          '${l10n.translate(daily ? 'gps.stats.daily' : 'gps.stats.overview')}',
      filters: _exportFilters(l10n, fleetNames, rows.map((r) => r.device.carId).toSet().length),
      headers: headers,
      rows: data,
      total: total,
      note: report.hasProvisional ? l10n.translate('gps.stats.provisional') : null,
      fileBase: daily ? 'gps_rapport_km_par_jour' : 'gps_rapport',
    );
    await _runExport(format, table);
  }

  void _openPlayback(_Row row) => _openPlaybackFor(row.device, row.day);

  void _openPlaybackFor(GpsDeviceModel device, [DateTime? day]) {
    final from = day ?? _fromDay;
    final lastDay = day ?? _toDay;
    var to = lastDay.add(const Duration(days: 1)).subtract(const Duration(seconds: 1));
    final now = DateTime.now();
    if (to.isAfter(now)) to = now.toUtc();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GpsPlaybackScreen(
          device: device,
          initialRange: DateTimeRange(start: from.toLocal(), end: to.toLocal()),
        ),
      ),
    );
  }

  // =============== INTERFACE ===============

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final fleets = ref.watch(gpsVisibleFleetsProvider);
    final fleetNames = _fleetNames(fleets);
    final reportAsync = ref.watch(gpsStatsProvider(_statsQuery));

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= AppConstants.mobileBreakpoint;
        final pad = wide ? 20.0 : 12.0;
        return RefreshIndicator(
          onRefresh: () => ref.refresh(gpsStatsProvider(_statsQuery).future),
          child: ListView(
            padding: EdgeInsets.fromLTRB(pad, pad, pad, 24),
            children: [
              _buildFilters(l10n, fleets, wide),
              const SizedBox(height: 14),
              _buildViewSwitch(l10n, reportAsync.valueOrNull, fleetNames),
              const SizedBox(height: 14),
              ...reportAsync.when(
                loading: () => const [
                  Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator())),
                ],
                error: (e, _) => [
                  Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text('${l10n.translate('gps.loadError')}\n$e', textAlign: TextAlign.center),
                  ),
                ],
                data: (report) => _buildReport(l10n, report, fleetNames, wide),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildFilters(AppLocalizations l10n, List<FleetModel> fleets, bool wide) {
    final periodField = DropdownButtonFormField<GpsPeriod>(
      key: ValueKey('period_${_period.name}_$_periodLabel'),
      initialValue: _period,
      isExpanded: true,
      decoration: InputDecoration(isDense: true, labelText: l10n.translate('gps.stats.period')),
      items: [
        for (final p in _periods) DropdownMenuItem(value: p, child: Text(l10n.translate(p.l10nKey))),
      ],
      // La période personnalisée se rouvre au toucher, même déjà choisie.
      selectedItemBuilder: (_) => [
        for (final p in _periods)
          Text(p == GpsPeriod.custom ? _periodLabel : l10n.translate(p.l10nKey), overflow: TextOverflow.ellipsis),
      ],
      onChanged: (p) {
        if (p != null) _selectPeriod(p);
      },
    );
    final fleetField = DropdownButtonFormField<String?>(
      key: ValueKey('fleet_${_fleetId}_${fleets.length}'),
      initialValue: fleets.any((f) => f.id == _fleetId) ? _fleetId : null,
      isExpanded: true,
      decoration: InputDecoration(isDense: true, labelText: l10n.translate('gps.stats.fleet')),
      items: [
        DropdownMenuItem<String?>(child: Text(l10n.translate('gps.stats.allFleets'))),
        for (final f in fleets) DropdownMenuItem<String?>(value: f.id, child: Text(f.name, overflow: TextOverflow.ellipsis)),
      ],
      onChanged: (v) => setState(() {
        _fleetId = v;
        _page = 0;
      }),
    );
    final searchField = TextField(
      controller: _search,
      onChanged: (v) => setState(() {
        _query = v;
        _page = 0;
      }),
      style: const TextStyle(fontSize: 13.5),
      decoration: InputDecoration(
        isDense: true,
        prefixIcon: const Icon(Iconsax.search_normal, size: 18),
        hintText: l10n.translate('gps.stats.searchHint'),
      ),
    );
    final refresh = FilledButton.icon(
      onPressed: () => ref.invalidate(gpsStatsProvider(_statsQuery)),
      icon: const Icon(Iconsax.refresh, size: 18),
      label: Text(l10n.translate('gps.stats.refresh'), overflow: TextOverflow.ellipsis),
    );
    final reset = OutlinedButton(
      onPressed: _reset,
      child: Text(l10n.translate('gps.stats.reset'), overflow: TextOverflow.ellipsis),
    );
    final actions = wide
        ? Row(mainAxisSize: MainAxisSize.min, children: [refresh, const SizedBox(width: 8), reset])
        : Row(children: [Expanded(child: refresh), const SizedBox(width: 8), Expanded(child: reset)]);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.surfaceBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (wide)
            Wrap(
              spacing: 12,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(width: 230, child: periodField),
                SizedBox(width: 230, child: fleetField),
                SizedBox(width: 260, child: searchField),
                actions,
              ],
            )
          else ...[
            Row(
              children: [
                Expanded(child: periodField),
                const SizedBox(width: 10),
                Expanded(child: fleetField),
              ],
            ),
            const SizedBox(height: 10),
            searchField,
            const SizedBox(height: 10),
            actions,
          ],
          const SizedBox(height: 8),
          Text(
            '$_periodLabel · ${l10n.translate('gps.stats.maxRange')}',
            style: const TextStyle(color: AppColors.textTertiary, fontSize: 11.5),
          ),
        ],
      ),
    );
  }

  Widget _buildViewSwitch(AppLocalizations l10n, GpsStatsReport? report, Map<String, String> fleetNames) {
    return Row(
      children: [
        Flexible(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SegmentedButton<_StatsView>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                  value: _StatsView.overview,
                  icon: const Icon(Iconsax.chart_2, size: 16),
                  label: Text(l10n.translate('gps.stats.overview')),
                ),
                ButtonSegment(
                  value: _StatsView.daily,
                  icon: const Icon(Iconsax.calendar_1, size: 16),
                  label: Text(l10n.translate('gps.stats.daily')),
                ),
                ButtonSegment(
                  value: _StatsView.alerts,
                  icon: const Icon(Iconsax.notification, size: 16),
                  label: Text(l10n.translate('gps.stats.alertsView')),
                ),
              ],
              selected: {_view},
              onSelectionChanged: (s) => setState(() {
                _view = s.first;
                _page = 0;
                if (_view != _StatsView.daily && _sort == _SortColumn.date) _sort = _SortColumn.km;
              }),
            ),
          ),
        ),
        const SizedBox(width: 8),
        PopupMenuButton<String>(
          tooltip: l10n.translate('gps.stats.export'),
          enabled: report != null,
          onSelected: (f) => _export(f, report!, fleetNames),
          itemBuilder: (_) => [
            PopupMenuItem(
              value: 'pdf',
              child: ListTile(
                dense: true,
                leading: const Icon(Iconsax.printer, size: 18),
                title: Text(l10n.translate('gps.stats.print')),
              ),
            ),
            PopupMenuItem(
              value: 'xlsx',
              child: ListTile(
                dense: true,
                leading: const Icon(Iconsax.document_text, size: 18),
                title: Text(l10n.translate('gps.stats.excel')),
              ),
            ),
            PopupMenuItem(
              value: 'csv',
              child: ListTile(
                dense: true,
                leading: const Icon(Iconsax.document_download, size: 18),
                title: Text(l10n.translate('gps.stats.csv')),
              ),
            ),
            if (_view == _StatsView.alerts) ...[
              const PopupMenuDivider(),
              PopupMenuItem(
                value: 'detail_xlsx',
                child: ListTile(
                  dense: true,
                  leading: const Icon(Iconsax.document_text, size: 18),
                  title: Text(l10n.translate('gps.stats.alerts.detailExcel')),
                ),
              ),
              PopupMenuItem(
                value: 'detail_csv',
                child: ListTile(
                  dense: true,
                  leading: const Icon(Iconsax.document_download, size: 18),
                  title: Text(l10n.translate('gps.stats.alerts.detailCsv')),
                ),
              ),
            ],
          ],
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: report == null ? 0.3 : 1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Iconsax.document_download, size: 18, color: Colors.white),
                const SizedBox(width: 6),
                Text(
                  l10n.translate('gps.stats.export'),
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  List<Widget> _buildReport(AppLocalizations l10n, GpsStatsReport report, Map<String, String> fleetNames, bool wide) {
    if (_view == _StatsView.alerts) {
      return [
        GpsReportAlertsSection(
          report: report,
          rows: _alertRows(report),
          fleetNames: fleetNames,
          wide: wide,
          category: _alertCategory,
          onCategory: (c) => setState(() => _alertCategory = c),
          onOpenPlayback: (row) => _openPlaybackFor(row.device),
        ),
      ];
    }
    final rows = _rows(report, fleetNames);
    final pages = (rows.length / _pageSize).ceil();
    final page = pages == 0 ? 0 : _page.clamp(0, pages - 1);
    final visible = rows.skip(page * _pageSize).take(_pageSize).toList();
    final vehicles = rows.map((r) => r.device.carId).toSet().length;

    return [
      _buildKpis(l10n, wide, vehicles, rows),
      if (!report.hasData) ...[
        const SizedBox(height: 12),
        GpsReportNotice(icon: Iconsax.info_circle, color: AppColors.info, text: l10n.translate('gps.stats.noData')),
      ] else if (report.hasProvisional) ...[
        const SizedBox(height: 12),
        GpsReportNotice(icon: Iconsax.clock, color: AppColors.warning, text: l10n.translate('gps.stats.provisional')),
      ],
      const SizedBox(height: 14),
      if (rows.isEmpty)
        Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            l10n.translate('gps.stats.noRows'),
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.textSecondary),
          ),
        )
      else if (wide)
        _buildTable(l10n, visible, page * _pageSize, fleetNames)
      else
        for (var i = 0; i < visible.length; i++) _buildCard(l10n, visible[i], page * _pageSize + i, fleetNames),
      if (pages > 1) _buildPager(l10n, page, pages, rows.length),
    ];
  }

  Widget _buildKpis(AppLocalizations l10n, bool wide, int vehicles, List<_Row> rows) {
    final cards = [
      GpsReportKpi(
        icon: Iconsax.monitor,
        color: AppColors.primary,
        value: _countFormat.format(vehicles),
        label: l10n.translate('gps.stats.devices'),
      ),
      GpsReportKpi(
        icon: Iconsax.routing,
        color: AppColors.success,
        value: _kmFormat.format(rows.fold(0.0, (s, r) => s + r.km)),
        label: l10n.translate('gps.stats.totalKm'),
      ),
      GpsReportKpi(
        icon: Iconsax.speedometer,
        color: AppColors.warning,
        value: _countFormat.format(rows.fold(0, (s, r) => s + r.overSpeed)),
        label: l10n.translate('gps.stats.overSpeed'),
      ),
      GpsReportKpi(
        icon: Iconsax.stop_circle,
        color: AppColors.info,
        value: _countFormat.format(rows.fold(0, (s, r) => s + r.stops)),
        label: l10n.translate('gps.stats.stops'),
      ),
    ];
    if (wide) {
      return Row(
        children: [
          for (var i = 0; i < cards.length; i++) ...[
            if (i > 0) const SizedBox(width: 12),
            Expanded(child: cards[i]),
          ],
        ],
      );
    }
    return Column(
      children: [
        Row(children: [Expanded(child: cards[0]), const SizedBox(width: 10), Expanded(child: cards[1])]),
        const SizedBox(height: 10),
        Row(children: [Expanded(child: cards[2]), const SizedBox(width: 10), Expanded(child: cards[3])]),
      ],
    );
  }

  Widget _buildTable(AppLocalizations l10n, List<_Row> rows, int offset, Map<String, String> fleetNames) {
    final daily = _view == _StatsView.daily;
    Widget header(String key, _SortColumn? column, {int flex = 2, bool end = false}) {
      final active = column != null && _sort == column;
      final label = Row(
        mainAxisAlignment: end ? MainAxisAlignment.end : MainAxisAlignment.start,
        children: [
          Flexible(
            child: Text(
              l10n.translate(key),
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: active ? AppColors.textPrimary : AppColors.textSecondary,
              ),
            ),
          ),
          if (active) Icon(_ascending ? Icons.arrow_upward : Icons.arrow_downward, size: 14),
        ],
      );
      return Expanded(
        flex: flex,
        child: column == null ? label : InkWell(onTap: () => _setSort(column), child: label),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.surfaceBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Container(
            color: AppColors.surfaceLight,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                header('gps.stats.col.index', null, flex: 1),
                header('gps.stats.col.vehicle', _SortColumn.vehicle, flex: 4),
                header('gps.stats.col.fleet', _SortColumn.fleet, flex: 3),
                if (daily) header('gps.stats.col.date', _SortColumn.date),
                header('gps.stats.col.distance', _SortColumn.km, end: true),
                header('gps.stats.col.overSpeed', _SortColumn.overSpeed, end: true),
                header('gps.stats.col.maxSpeed', _SortColumn.maxSpeed, end: true),
                header('gps.stats.col.maxSpeedDuration', _SortColumn.maxSpeedDuration, end: true),
                header('gps.stats.col.stops', _SortColumn.stops, end: true),
              ],
            ),
          ),
          for (var i = 0; i < rows.length; i++)
            Material(
              color: i.isEven ? Colors.transparent : AppColors.backgroundSecondary.withValues(alpha: 0.4),
              child: InkWell(
                onTap: () => _openPlayback(rows[i]),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.surfaceBorder))),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${offset + i + 1}',
                          style: const TextStyle(color: AppColors.textTertiary, fontSize: 13),
                        ),
                      ),
                      Expanded(
                        flex: 4,
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                rows[i].device.displayName,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: AppColors.primaryLight,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13.5,
                                ),
                              ),
                            ),
                            if (rows[i].provisional) ...[
                              const SizedBox(width: 6),
                              _ProvisionalBadge(label: l10n.translate('gps.stats.provisionalBadge')),
                            ],
                          ],
                        ),
                      ),
                      Expanded(
                        flex: 3,
                        child: Text(
                          fleetNames[rows[i].device.fleetId] ?? '—',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
                        ),
                      ),
                      if (daily)
                        Expanded(
                          flex: 2,
                          child: Text(_dayFormat.format(rows[i].day!), style: const TextStyle(fontSize: 13)),
                        ),
                      _numberCell(rows[i].hasData ? _kmFormat.format(rows[i].km) : '—'),
                      _numberCell(rows[i].hasData ? '${rows[i].overSpeed}' : '—',
                          highlight: rows[i].overSpeed > 0 ? AppColors.warning : null),
                      _numberCell(rows[i].maxSpeed == null ? '—' : GpsFormat.speed(rows[i].maxSpeed!),
                          highlight: rows[i].maxSpeed != null ? AppColors.error : null),
                      _numberCell(_durationText(rows[i].maxSpeedDuration, rows[i].maxSpeed != null)),
                      _numberCell(rows[i].hasData ? '${rows[i].stops}' : '—'),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Durée d'un excès : « 4 min », « … » si pas encore calculée, « — » sans excès.
  String _durationText(Duration? d, bool hasOverspeed) {
    if (!hasOverspeed) return '—';
    return d == null ? '…' : GpsFormat.duration(d);
  }

  Widget _numberCell(String text, {Color? highlight}) => Expanded(
        flex: 2,
        child: Text(
          text,
          textAlign: TextAlign.end,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: highlight != null ? FontWeight.w700 : FontWeight.w500,
            color: highlight ?? AppColors.textPrimary,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      );

  Widget _buildCard(AppLocalizations l10n, _Row row, int index, Map<String, String> fleetNames) {
    Widget metric(String label, String value, {Color? color}) => Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(color: AppColors.textTertiary, fontSize: 11)),
              const SizedBox(height: 2),
              Text(
                value,
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5, color: color ?? AppColors.textPrimary),
              ),
            ],
          ),
        );

    final subtitle = [
      fleetNames[row.device.fleetId] ?? l10n.translate('gps.stats.noFleet'),
      if (row.day != null) _dayFormat.format(row.day!),
    ].join(' · ');

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: AppColors.surfaceBorder),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => _openPlayback(row),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text('${index + 1}.', style: const TextStyle(color: AppColors.textTertiary, fontSize: 12.5)),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        row.device.displayName,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                      ),
                    ),
                    if (row.provisional) _ProvisionalBadge(label: l10n.translate('gps.stats.provisionalBadge')),
                    const Icon(Iconsax.arrow_right_3, size: 16, color: AppColors.textTertiary),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 20, top: 2, bottom: 10),
                  child: Text(subtitle, style: const TextStyle(color: AppColors.textSecondary, fontSize: 12)),
                ),
                Row(
                  children: [
                    metric(l10n.translate('gps.stats.col.distance'), row.hasData ? _kmFormat.format(row.km) : '—'),
                    metric(
                      l10n.translate('gps.stats.col.overSpeed'),
                      row.hasData ? '${row.overSpeed}' : '—',
                      color: row.overSpeed > 0 ? AppColors.warning : null,
                    ),
                    metric(
                      l10n.translate('gps.stats.col.maxSpeed'),
                      row.maxSpeed == null
                          ? '—'
                          : row.maxSpeedDuration == null
                              ? GpsFormat.speed(row.maxSpeed!)
                              : '${GpsFormat.speed(row.maxSpeed!)} · ${GpsFormat.duration(row.maxSpeedDuration!)}',
                      color: row.maxSpeed != null ? AppColors.error : null,
                    ),
                    metric(l10n.translate('gps.stats.col.stops'), row.hasData ? '${row.stops}' : '—'),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPager(AppLocalizations l10n, int page, int pages, int total) {
    final from = page * _pageSize + 1;
    final to = ((page + 1) * _pageSize).clamp(0, total);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconButton(
            onPressed: page > 0 ? () => setState(() => _page = page - 1) : null,
            icon: const Icon(Iconsax.arrow_left_2, size: 18),
          ),
          Text(
            l10n
                .translate('gps.stats.pageInfo')
                .replaceAll('{from}', '$from')
                .replaceAll('{to}', '$to')
                .replaceAll('{total}', '$total'),
            style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
          ),
          IconButton(
            onPressed: page < pages - 1 ? () => setState(() => _page = page + 1) : null,
            icon: const Icon(Iconsax.arrow_right_3, size: 18),
          ),
        ],
      ),
    );
  }
}

class GpsReportKpi extends StatelessWidget {
  const GpsReportKpi({required this.icon, required this.color, required this.value, required this.label, super.key});

  final IconData icon;
  final Color color;
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.surfaceBorder),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(color: color.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(11)),
            child: Icon(icon, color: color, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(value, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                ),
                Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: AppColors.textSecondary, fontSize: 11.5),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class GpsReportNotice extends StatelessWidget {
  const GpsReportNotice({required this.icon, required this.color, required this.text, super.key});

  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 18),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 12.5, height: 1.35))),
        ],
      ),
    );
  }
}

class _ProvisionalBadge extends StatelessWidget {
  const _ProvisionalBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(right: 4),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: AppColors.warning.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(label, style: const TextStyle(color: AppColors.warning, fontSize: 10, fontWeight: FontWeight.w600)),
    );
  }
}
