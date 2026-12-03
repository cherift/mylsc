import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax/iconsax.dart';

import '../../../../core/i18n/app_localizations.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/extensions.dart';
import '../../domain/models/gps_alert_model.dart';
import '../providers/gps_providers.dart';
import 'gps_format.dart';
import 'gps_map_layers.dart';

enum _AlertPeriod { day, week, month, all }

/// Centre d'alertes GPS : filtres (catégorie, période, non lues, recherche),
/// regroupement par jour, marquage lu, aperçu sur la carte.
class GpsAlertsView extends ConsumerStatefulWidget {
  const GpsAlertsView({super.key});

  @override
  ConsumerState<GpsAlertsView> createState() => _GpsAlertsViewState();
}

class _GpsAlertsViewState extends ConsumerState<GpsAlertsView> {
  final _categories = <GpsAlertCategory>{};
  _AlertPeriod _period = _AlertPeriod.week;
  bool _unreadOnly = false;
  bool _criticalOnly = false;
  String _query = '';
  bool _marking = false;

  List<GpsAlertModel> _apply(List<GpsAlertModel> alerts) {
    final now = DateTime.now();
    final since = switch (_period) {
      _AlertPeriod.day => now.subtract(const Duration(hours: 24)),
      _AlertPeriod.week => now.subtract(const Duration(days: 7)),
      _AlertPeriod.month => now.subtract(const Duration(days: 30)),
      _AlertPeriod.all => null,
    };
    final q = _query.trim().toLowerCase();
    return alerts.where((a) {
      if (since != null && a.time.isBefore(since)) return false;
      if (_unreadOnly && a.isRead) return false;
      if (_criticalOnly && !a.critical) return false;
      if (_categories.isNotEmpty && !_categories.contains(a.category)) return false;
      if (q.isNotEmpty &&
          !'${a.vehicleLabel} ${a.deviceName ?? ''} ${a.label} ${a.zoneName ?? ''}'.toLowerCase().contains(q)) {
        return false;
      }
      return true;
    }).toList();
  }

  Future<void> _markRead(List<GpsAlertModel> alerts) async {
    final ids = alerts.where((a) => !a.isRead).map((a) => a.id).toList();
    if (ids.isEmpty) return;
    final l10n = AppLocalizations.of(context);
    setState(() => _marking = true);
    try {
      await ref.read(gpsRepositoryProvider).markAlertsRead(ids);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${l10n.translate('gps.alerts.markError')} : $e'), backgroundColor: AppColors.error),
        );
      }
    } finally {
      if (mounted) setState(() => _marking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final alertsAsync = ref.watch(gpsAlertsProvider);
    final padding = context.responsivePadding;

    return alertsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('${l10n.translate('gps.loadError')}\n$e')),
      data: (all) {
        final alerts = _apply(all);
        final presentCategories = {for (final a in all) a.category}.toList()
          ..sort((a, b) => a.index.compareTo(b.index));
        final unread = alerts.where((a) => !a.isRead).length;

        // Regroupement par jour (heure locale)
        final byDay = <DateTime, List<GpsAlertModel>>{};
        for (final a in alerts) {
          final t = a.time.toLocal();
          byDay.putIfAbsent(DateTime(t.year, t.month, t.day), () => []).add(a);
        }

        return ListView(
          padding: EdgeInsets.fromLTRB(padding, 16, padding, 24),
          children: [
            // ── Filtres ──
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: context.isMobile ? double.infinity : 280,
                  child: TextField(
                    onChanged: (v) => setState(() => _query = v),
                    decoration: InputDecoration(
                      isDense: true,
                      prefixIcon: const Icon(Iconsax.search_normal, size: 18),
                      hintText: l10n.translate('gps.alerts.search'),
                    ),
                  ),
                ),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SegmentedButton<_AlertPeriod>(
                    segments: [
                      for (final p in _AlertPeriod.values)
                        ButtonSegment(value: p, label: Text(l10n.translate('gps.alerts.period.${p.name}'))),
                    ],
                    selected: {_period},
                    showSelectedIcon: false,
                    onSelectionChanged: (s) => setState(() => _period = s.first),
                  ),
                ),
                FilterChip(
                  selected: _unreadOnly,
                  onSelected: (v) => setState(() => _unreadOnly = v),
                  label: Text(l10n.translate('gps.alerts.unreadOnly')),
                ),
                FilterChip(
                  selected: _criticalOnly,
                  onSelected: (v) => setState(() => _criticalOnly = v),
                  label: Text(l10n.translate('gps.alerts.criticalOnly')),
                ),
              ],
            ),
            if (presentCategories.length > 1) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final c in presentCategories)
                    FilterChip(
                      selected: _categories.contains(c),
                      onSelected: (v) => setState(() => v ? _categories.add(c) : _categories.remove(c)),
                      avatar: Icon(c.icon, size: 15, color: c.color),
                      label: Text(l10n.translate(c.l10nKey)),
                      showCheckmark: false,
                      selectedColor: c.color.withValues(alpha: 0.2),
                      side: BorderSide(color: _categories.contains(c) ? c.color : AppColors.surfaceBorder),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 14),

            // ── Résumé + action ──
            Row(
              children: [
                Expanded(
                  child: Text(
                    l10n
                        .translate('gps.alerts.summary')
                        .replaceAll('{n}', '${alerts.length}')
                        .replaceAll('{u}', '$unread'),
                    style: const TextStyle(color: AppColors.textSecondary),
                  ),
                ),
                if (unread > 0 && context.isMobile)
                  IconButton(
                    tooltip: l10n.translate('gps.alerts.markAllRead'),
                    onPressed: _marking ? null : () => _markRead(alerts),
                    icon: const Icon(Iconsax.tick_circle, size: 20, color: AppColors.primary),
                  )
                else if (unread > 0)
                  TextButton.icon(
                    onPressed: _marking ? null : () => _markRead(alerts),
                    icon: _marking
                        ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Iconsax.tick_circle, size: 18),
                    label: Text(l10n.translate('gps.alerts.markAllRead')),
                  ),
              ],
            ),
            const SizedBox(height: 8),

            if (alerts.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 60),
                child: Column(
                  children: [
                    const Icon(Iconsax.notification, size: 40, color: AppColors.textTertiary),
                    const SizedBox(height: 12),
                    Text(l10n.translate('gps.alerts.empty'), style: const TextStyle(color: AppColors.textSecondary)),
                  ],
                ),
              )
            else
              for (final day in byDay.keys) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 14, 4, 8),
                  child: Text(
                    GpsFormat.day(day),
                    style: const TextStyle(
                      color: AppColors.textTertiary,
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                      letterSpacing: 0.6,
                    ),
                  ),
                ),
                for (final a in byDay[day]!)
                  _AlertTile(
                    alert: a,
                    onRead: () => _markRead([a]),
                    onMap: a.position == null ? null : () => _showOnMap(a),
                  ),
              ],
          ],
        );
      },
    );
  }

  void _showOnMap(GpsAlertModel a) {
    final l10n = AppLocalizations.of(context);
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: AppColors.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: SizedBox(
          width: 560,
          height: 460,
          child: Column(
            children: [
              ListTile(
                leading: Icon(a.category.icon, color: a.category.color),
                title: Text(a.vehicleLabel),
                subtitle: Text('${gpsAlertTitle(l10n, a)} · ${GpsFormat.dateTime(a.time)}'),
                trailing: IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.of(ctx).pop()),
              ),
              Expanded(
                child: FlutterMap(
                  options: MapOptions(initialCenter: a.position!, initialZoom: 15),
                  children: [
                    if (ref.read(gpsMapTilesEnabledProvider)) ...gpsTileLayers(GpsMapStyle.hybrid),
                    MarkerLayer(
                      markers: [
                        Marker(
                          point: a.position!,
                          width: 40,
                          height: 40,
                          child: Container(
                            decoration: BoxDecoration(
                              color: a.category.color,
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 3),
                            ),
                            child: Icon(a.category.icon, color: Colors.white, size: 18),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Titre d'une alerte : type traduit, ou libellé WhatsGPS.
String gpsAlertTitle(AppLocalizations l10n, GpsAlertModel a) {
  if (a.category == GpsAlertCategory.other) return a.label;
  final t = l10n.translate(a.category.l10nKey);
  return t == a.category.l10nKey ? a.label : t;
}

class _AlertTile extends StatelessWidget {
  const _AlertTile({required this.alert, required this.onRead, this.onMap});

  final GpsAlertModel alert;
  final VoidCallback onRead;
  final VoidCallback? onMap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final a = alert;
    final details = <String>[
      a.vehicleLabel,
      GpsFormat.time(a.time),
      if (a.speed != null && a.speed! > 0) GpsFormat.speed(a.speed!),
      if (a.speedLimit != null) '${l10n.translate('gps.alerts.limit')} ${a.speedLimit!.round()} km/h',
      if (GpsFormat.alertDuration(l10n, a) case final d?) '${l10n.translate('gps.alerts.duration')} $d',
      if (a.zoneName != null) a.zoneName!,
      if (a.message != null) a.message!,
    ];
    final showLabel = a.category != GpsAlertCategory.other && a.label.isNotEmpty;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: a.isRead ? AppColors.surface : AppColors.surfaceLight,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onMap,
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: a.critical && !a.isRead ? a.category.color.withValues(alpha: 0.6) : AppColors.surfaceBorder,
              ),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: a.category.color.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(a.category.icon, color: a.category.color, size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              gpsAlertTitle(l10n, a),
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: AppColors.textPrimary,
                                fontWeight: a.isRead ? FontWeight.w500 : FontWeight.w700,
                                fontSize: 13.5,
                              ),
                            ),
                          ),
                          if (showLabel && gpsAlertTitle(l10n, a) != a.label) ...[
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                a.label,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: AppColors.textTertiary, fontSize: 11.5),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        details.join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                if (!a.isRead) ...[
                  Container(
                    width: 8,
                    height: 8,
                    margin: const EdgeInsets.symmetric(horizontal: 6),
                    decoration: const BoxDecoration(color: AppColors.primary, shape: BoxShape.circle),
                  ),
                  IconButton(
                    tooltip: l10n.translate('gps.alerts.markRead'),
                    icon: const Icon(Iconsax.tick_circle, size: 19, color: AppColors.textSecondary),
                    onPressed: onRead,
                  ),
                ],
                if (onMap != null)
                  IconButton(
                    tooltip: l10n.translate('gps.alerts.showOnMap'),
                    icon: const Icon(Iconsax.map, size: 19, color: AppColors.textSecondary),
                    onPressed: onMap,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
