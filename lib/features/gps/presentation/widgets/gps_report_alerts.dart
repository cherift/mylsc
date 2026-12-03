import 'package:flutter/material.dart';
import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart';

import '../../../../core/i18n/app_localizations.dart';
import '../../../../core/theme/app_theme.dart';
import '../../domain/models/gps_alert_model.dart';
import '../../domain/models/gps_daily_stat_model.dart';
import 'gps_alerts_view.dart';
import 'gps_format.dart';
import 'gps_stats_export.dart';
import 'gps_stats_view.dart';

enum _AlertSort { vehicle, fleet, total, critical, unread, last }

/// Lignes de la vue « Alertes » du rapport : balises ayant au moins une alerte
/// (d'un type donné) et correspondant à la recherche, les plus alertées d'abord.
List<GpsAlertStatRow> gpsReportAlertRows(GpsStatsReport report, {GpsAlertCategory? category, String query = ''}) {
  final q = query.trim().toLowerCase();
  return report
      .alertRows(category: category)
      .where((r) => q.isEmpty || r.device.searchText.contains(q))
      .toList()
    ..sort((a, b) {
      final c = b.total.compareTo(a.total);
      return c != 0 ? c : a.device.displayName.compareTo(b.device.displayName);
    });
}

/// Récapitulatif par camion, une colonne par type d'alerte présent.
GpsStatsTable gpsReportAlertsTable(
  AppLocalizations l10n,
  List<GpsAlertStatRow> rows, {
  required Map<String, String> fleetNames,
  required List<(String, String)> filters,
  String? note,
}) {
  final categories = <GpsAlertCategory>{for (final r in rows) ...r.byCategory.keys}.toList()
    ..sort((a, b) => a.index.compareTo(b.index));
  int sum(int Function(GpsAlertStatRow r) f) => rows.fold(0, (s, r) => s + f(r));
  return GpsStatsTable(
    title: '${l10n.translate('gps.stats.title')} — ${l10n.translate('gps.stats.alertsView')}',
    filters: filters,
    headers: [
      l10n.translate('gps.stats.col.index'),
      l10n.translate('gps.stats.col.vehicle'),
      l10n.translate('gps.stats.col.fleet'),
      l10n.translate('gps.stats.col.alerts'),
      l10n.translate('gps.stats.col.critical'),
      l10n.translate('gps.stats.col.unread'),
      for (final c in categories) l10n.translate(c.l10nKey),
      l10n.translate('gps.stats.col.lastAlert'),
    ],
    rows: [
      for (var i = 0; i < rows.length; i++)
        [
          '${i + 1}',
          rows[i].device.displayName,
          fleetNames[rows[i].device.fleetId] ?? '',
          '${rows[i].total}',
          '${rows[i].critical}',
          '${rows[i].unread}',
          for (final c in categories) '${rows[i].byCategory[c] ?? 0}',
          GpsFormat.dateTime(rows[i].last),
        ],
    ],
    total: [
      '',
      l10n.translate('gps.stats.total'),
      '',
      '${sum((r) => r.total)}',
      '${sum((r) => r.critical)}',
      '${sum((r) => r.unread)}',
      for (final c in categories) '${sum((r) => r.byCategory[c] ?? 0)}',
      '',
    ],
    note: note,
    fileBase: 'gps_rapport_alertes',
  );
}

/// Liste de toutes les alertes des lignes, une par ligne de fichier.
GpsStatsTable gpsReportAlertsDetailTable(
  AppLocalizations l10n,
  List<GpsAlertStatRow> rows, {
  required Map<String, String> fleetNames,
  required List<(String, String)> filters,
  String? note,
}) {
  final alerts = [
    for (final r in rows)
      for (final a in r.alerts) (r, a),
  ]..sort((x, y) => y.$2.time.compareTo(x.$2.time));
  final yes = l10n.translate('gps.stats.yes');
  final no = l10n.translate('gps.stats.no');
  String yesNo(bool value) => value ? yes : no;
  String speed(double? value) => value == null ? '' : '${value.round()}';
  return GpsStatsTable(
    title: '${l10n.translate('gps.stats.title')} — ${l10n.translate('gps.stats.alertsDetail')}',
    filters: filters,
    headers: [
      l10n.translate('gps.stats.col.index'),
      l10n.translate('gps.stats.col.vehicle'),
      l10n.translate('gps.stats.col.fleet'),
      l10n.translate('gps.stats.col.time'),
      l10n.translate('gps.stats.col.type'),
      l10n.translate('gps.stats.col.label'),
      l10n.translate('gps.stats.col.speed'),
      l10n.translate('gps.stats.col.duration'),
      l10n.translate('gps.stats.col.critical'),
      l10n.translate('gps.stats.col.read'),
    ],
    rows: [
      for (var i = 0; i < alerts.length; i++)
        [
          '${i + 1}',
          alerts[i].$1.device.displayName,
          fleetNames[alerts[i].$1.device.fleetId] ?? '',
          GpsFormat.dateTimeSec(alerts[i].$2.time),
          gpsAlertTitle(l10n, alerts[i].$2),
          [
            alerts[i].$2.label,
            if (alerts[i].$2.zoneName != null) alerts[i].$2.zoneName!,
          ].where((s) => s.isNotEmpty).join(' · '),
          speed(alerts[i].$2.speed),
          GpsFormat.alertDuration(l10n, alerts[i].$2) ?? '',
          yesNo(alerts[i].$2.critical),
          yesNo(alerts[i].$2.isRead),
        ],
    ],
    note: note,
    fileBase: 'gps_rapport_alertes_detail',
  );
}

/// Vue « Alertes » du rapport : compteurs, répartition par type (filtre),
/// tableau par camion et détail des alertes d'un camion.
class GpsReportAlertsSection extends StatefulWidget {
  const GpsReportAlertsSection({
    required this.report,
    required this.rows,
    required this.fleetNames,
    required this.wide,
    required this.category,
    required this.onCategory,
    required this.onOpenPlayback,
    super.key,
  });

  final GpsStatsReport report;

  /// Lignes filtrées (type, recherche) par l'écran parent.
  final List<GpsAlertStatRow> rows;
  final Map<String, String> fleetNames;
  final bool wide;
  final GpsAlertCategory? category;
  final ValueChanged<GpsAlertCategory?> onCategory;
  final ValueChanged<GpsAlertStatRow> onOpenPlayback;

  @override
  State<GpsReportAlertsSection> createState() => _GpsReportAlertsSectionState();
}

class _GpsReportAlertsSectionState extends State<GpsReportAlertsSection> {
  static const _pageSize = 20;
  static final _count = NumberFormat('#,##0', 'fr');

  _AlertSort _sort = _AlertSort.total;
  bool _ascending = false;
  int _page = 0;

  @override
  void didUpdateWidget(GpsReportAlertsSection old) {
    super.didUpdateWidget(old);
    if (old.rows.length != widget.rows.length || old.category != widget.category) _page = 0;
  }

  void _setSort(_AlertSort s) {
    setState(() {
      if (_sort == s) {
        _ascending = !_ascending;
      } else {
        _sort = s;
        _ascending = s == _AlertSort.vehicle || s == _AlertSort.fleet;
      }
      _page = 0;
    });
  }

  List<GpsAlertStatRow> get _sorted {
    final names = widget.fleetNames;
    int compare(GpsAlertStatRow a, GpsAlertStatRow b) {
      final c = switch (_sort) {
        _AlertSort.vehicle => a.device.displayName.compareTo(b.device.displayName),
        _AlertSort.fleet => (names[a.device.fleetId] ?? '~').compareTo(names[b.device.fleetId] ?? '~'),
        _AlertSort.total => a.total.compareTo(b.total),
        _AlertSort.critical => a.critical.compareTo(b.critical),
        _AlertSort.unread => a.unread.compareTo(b.unread),
        _AlertSort.last => (a.last ?? DateTime(0)).compareTo(b.last ?? DateTime(0)),
      };
      if (c != 0) return _ascending ? c : -c;
      return a.device.displayName.compareTo(b.device.displayName);
    }

    return [...widget.rows]..sort(compare);
  }

  void _showDetail(GpsAlertStatRow row) {
    final l10n = AppLocalizations.of(context);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.backgroundSecondary,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (context) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        minChildSize: 0.4,
        maxChildSize: 0.95,
        builder: (context, controller) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 10, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          row.device.displayName,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                        ),
                        Text(
                          '${_count.format(row.total)} ${l10n.translate('gps.stats.col.alerts').toLowerCase()} · '
                          '${_count.format(row.critical)} ${l10n.translate('gps.stats.col.critical').toLowerCase()}',
                          style: const TextStyle(color: AppColors.textSecondary, fontSize: 12.5),
                        ),
                      ],
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () {
                      Navigator.of(context).pop();
                      widget.onOpenPlayback(row);
                    },
                    icon: const Icon(Iconsax.play, size: 16),
                    label: Text(l10n.translate('gps.stats.openPlayback')),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: AppColors.surfaceBorder),
            Expanded(
              child: ListView.separated(
                controller: controller,
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
                itemCount: row.alerts.length,
                separatorBuilder: (_, __) => const SizedBox(height: 6),
                itemBuilder: (context, i) => _AlertLine(alert: row.alerts[i]),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final report = widget.report;
    final rows = _sorted;
    final pages = (rows.length / _pageSize).ceil();
    final page = pages == 0 ? 0 : _page.clamp(0, pages - 1);
    final visible = rows.skip(page * _pageSize).take(_pageSize).toList();
    int sum(int Function(GpsAlertStatRow r) f) => rows.fold(0, (s, r) => s + f(r));

    final kpis = [
      GpsReportKpi(
        icon: Iconsax.notification,
        color: AppColors.primary,
        value: _count.format(sum((r) => r.total)),
        label: l10n.translate('gps.stats.alerts.total'),
      ),
      GpsReportKpi(
        icon: Iconsax.danger,
        color: AppColors.error,
        value: _count.format(sum((r) => r.critical)),
        label: l10n.translate('gps.stats.alerts.critical'),
      ),
      GpsReportKpi(
        icon: Iconsax.sms_notification,
        color: AppColors.warning,
        value: _count.format(sum((r) => r.unread)),
        label: l10n.translate('gps.stats.alerts.unread'),
      ),
      GpsReportKpi(
        icon: Iconsax.truck,
        color: AppColors.info,
        value: _count.format(rows.length),
        label: l10n.translate('gps.stats.alerts.vehicles'),
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.wide)
          Row(
            children: [
              for (var i = 0; i < kpis.length; i++) ...[
                if (i > 0) const SizedBox(width: 12),
                Expanded(child: kpis[i]),
              ],
            ],
          )
        else ...[
          Row(children: [Expanded(child: kpis[0]), const SizedBox(width: 10), Expanded(child: kpis[1])]),
          const SizedBox(height: 10),
          Row(children: [Expanded(child: kpis[2]), const SizedBox(width: 10), Expanded(child: kpis[3])]),
        ],
        if (report.alertsTruncated) ...[
          const SizedBox(height: 12),
          GpsReportNotice(
            icon: Iconsax.warning_2,
            color: AppColors.warning,
            text: l10n.translate('gps.stats.alerts.truncated'),
          ),
        ],
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(
              label: Text('${l10n.translate('gps.stats.alerts.allTypes')} (${_count.format(report.alerts.length)})'),
              selected: widget.category == null,
              onSelected: (_) => widget.onCategory(null),
            ),
            for (final (c, n) in report.alertCategories)
              ChoiceChip(
                avatar: Icon(c.icon, size: 16, color: c.color),
                label: Text('${l10n.translate(c.l10nKey)} (${_count.format(n)})'),
                selected: widget.category == c,
                onSelected: (_) => widget.onCategory(widget.category == c ? null : c),
              ),
          ],
        ),
        const SizedBox(height: 14),
        if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.all(32),
            child: Text(
              l10n.translate(report.alerts.isEmpty ? 'gps.stats.alerts.none' : 'gps.stats.noRows'),
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.textSecondary),
            ),
          )
        else if (widget.wide)
          _buildTable(l10n, visible, page * _pageSize)
        else
          for (var i = 0; i < visible.length; i++) _buildCard(l10n, visible[i], page * _pageSize + i),
        if (pages > 1)
          Padding(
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
                      .replaceAll('{from}', '${page * _pageSize + 1}')
                      .replaceAll('{to}', '${((page + 1) * _pageSize).clamp(0, rows.length)}')
                      .replaceAll('{total}', '${rows.length}'),
                  style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
                ),
                IconButton(
                  onPressed: page < pages - 1 ? () => setState(() => _page = page + 1) : null,
                  icon: const Icon(Iconsax.arrow_right_3, size: 18),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildTable(AppLocalizations l10n, List<GpsAlertStatRow> rows, int offset) {
    Widget header(String key, _AlertSort? sort, {int flex = 2, bool end = false}) {
      final active = sort != null && _sort == sort;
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
      return Expanded(flex: flex, child: sort == null ? label : InkWell(onTap: () => _setSort(sort), child: label));
    }

    Widget number(int value, {Color? color}) => Expanded(
          flex: 2,
          child: Text(
            '$value',
            textAlign: TextAlign.end,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: value > 0 && color != null ? FontWeight.w700 : FontWeight.w500,
              color: value > 0 && color != null ? color : AppColors.textPrimary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        );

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
                header('gps.stats.col.vehicle', _AlertSort.vehicle, flex: 4),
                header('gps.stats.col.fleet', _AlertSort.fleet, flex: 3),
                header('gps.stats.col.alerts', _AlertSort.total, end: true),
                header('gps.stats.col.critical', _AlertSort.critical, end: true),
                header('gps.stats.col.unread', _AlertSort.unread, end: true),
                const SizedBox(width: 16),
                header('gps.stats.col.lastAlert', _AlertSort.last, flex: 3),
              ],
            ),
          ),
          for (var i = 0; i < rows.length; i++)
            Material(
              color: i.isEven ? Colors.transparent : AppColors.backgroundSecondary.withValues(alpha: 0.4),
              child: InkWell(
                onTap: () => _showDetail(rows[i]),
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
                      Expanded(
                        flex: 3,
                        child: Text(
                          widget.fleetNames[rows[i].device.fleetId] ?? '—',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
                        ),
                      ),
                      number(rows[i].total),
                      number(rows[i].critical, color: AppColors.error),
                      number(rows[i].unread, color: AppColors.warning),
                      const SizedBox(width: 16),
                      Expanded(
                        flex: 3,
                        child: Text(
                          GpsFormat.dateTime(rows[i].last),
                          style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCard(AppLocalizations l10n, GpsAlertStatRow row, int index) {
    final top = row.byCategory.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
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
          onTap: () => _showDetail(row),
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
                    Text(
                      '${row.total}',
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                    ),
                    const SizedBox(width: 4),
                    const Icon(Iconsax.arrow_right_3, size: 16, color: AppColors.textTertiary),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 20, top: 2, bottom: 8),
                  child: Text(
                    [
                      widget.fleetNames[row.device.fleetId] ?? l10n.translate('gps.stats.noFleet'),
                      GpsFormat.dateTime(row.last),
                    ].join(' · '),
                    style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
                  ),
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (row.critical > 0)
                      _Pill(
                        icon: Iconsax.danger,
                        color: AppColors.error,
                        text: '${row.critical} ${l10n.translate('gps.stats.col.critical').toLowerCase()}',
                      ),
                    for (final e in top.take(3))
                      _Pill(icon: e.key.icon, color: e.key.color, text: '${e.value} ${l10n.translate(e.key.l10nKey)}'),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.color, required this.text});

  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(8)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Text(text, style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}

/// Une alerte dans le détail d'un camion.
class _AlertLine extends StatelessWidget {
  const _AlertLine({required this.alert});

  final GpsAlertModel alert;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final a = alert;
    final title = gpsAlertTitle(l10n, a);
    final details = [
      GpsFormat.dateTimeSec(a.time),
      if (a.speed != null && a.speed! > 0) GpsFormat.speed(a.speed!),
      if (a.speedLimit != null) '${l10n.translate('gps.alerts.limit')} ${a.speedLimit!.round()} km/h',
      if (GpsFormat.alertDuration(l10n, a) case final d?) '${l10n.translate('gps.alerts.duration')} $d',
      if (a.zoneName != null) a.zoneName!,
      if (title != a.label && a.label.isNotEmpty) a.label,
    ];
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: a.critical ? a.category.color.withValues(alpha: 0.5) : AppColors.surfaceBorder),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(color: a.category.color.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(9)),
            child: Icon(a.category.icon, color: a.category.color, size: 17),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                const SizedBox(height: 2),
                Text(
                  details.join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: AppColors.textSecondary, fontSize: 11.5),
                ),
              ],
            ),
          ),
          if (!a.isRead)
            Container(
              width: 8,
              height: 8,
              margin: const EdgeInsets.only(left: 6),
              decoration: const BoxDecoration(color: AppColors.primary, shape: BoxShape.circle),
            ),
        ],
      ),
    );
  }
}
