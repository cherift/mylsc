import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax/iconsax.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/i18n/app_localizations.dart';
import '../../../../core/theme/app_theme.dart';
import '../../domain/models/gps_device_model.dart';
import '../../domain/models/gps_vehicle_status.dart';
import '../providers/gps_providers.dart';
import '../screens/gps_playback_screen.dart';
import 'gps_format.dart';
import 'gps_link_truck_dialog.dart';

/// Fiche du camion sélectionné : statut, métriques, chauffeur, position et actions.
class GpsVehiclePanel extends ConsumerWidget {
  const GpsVehiclePanel({
    required this.device,
    required this.onClose,
    super.key,
    this.onCenter,
    this.scrollController,
  });

  final GpsDeviceModel device;
  final VoidCallback onClose;
  final VoidCallback? onCenter;
  final ScrollController? scrollController;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final driver = device.truckId == null ? null : ref.watch(gpsDriverByTruckProvider)[device.truckId];
    final s = device.status;
    final since = device.statusSince ?? device.staticTime;
    final canLink = ref.watch(gpsCanLinkTrucksProvider);

    return ListView(
      controller: scrollController,
      padding: const EdgeInsets.all(16),
      children: [
        // ── En-tête ──
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: s.color.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(s.icon, color: s.color, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    device.displayName,
                    style: const TextStyle(color: AppColors.textPrimary, fontSize: 17, fontWeight: FontWeight.w700),
                  ),
                  if (device.name.isNotEmpty && device.name != device.displayName)
                    Text(device.name, style: const TextStyle(color: AppColors.textTertiary, fontSize: 12)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      _Pill(text: l10n.translate(s.l10nKey), color: s.color),
                      if (since != null)
                        _Pill(
                          text: l10n
                              .translate('gps.since')
                              .replaceAll('{d}', GpsFormat.duration(DateTime.now().difference(since))),
                          color: AppColors.textSecondary,
                        ),
                      if (device.alarm.isNotEmpty) _Pill(text: device.alarm, color: AppColors.error),
                    ],
                  ),
                ],
              ),
            ),
            IconButton(
              onPressed: onClose,
              icon: const Icon(Iconsax.close_circle, color: AppColors.textSecondary),
              tooltip: l10n.translate('common.close'),
            ),
          ],
        ),
        const SizedBox(height: 16),

        // ── Actions ──
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => GpsPlaybackScreen(device: device)),
                ),
                icon: const Icon(Iconsax.play, size: 18),
                label: Text(l10n.translate('gps.playback.open')),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
            if (onCenter != null) ...[
              const SizedBox(width: 8),
              _SquareButton(icon: Iconsax.location_tick, tooltip: l10n.translate('gps.center'), onTap: onCenter!),
            ],
            if (device.hasPosition) ...[
              const SizedBox(width: 8),
              _SquareButton(
                icon: Iconsax.export_3,
                tooltip: l10n.translate('gps.openInMaps'),
                onTap: () => launchUrl(
                  Uri.parse('https://www.google.com/maps/search/?api=1&query=${device.lat},${device.lon}'),
                  mode: LaunchMode.externalApplication,
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 16),

        // ── Métriques ──
        LayoutBuilder(
          builder: (context, c) {
            final cols = c.maxWidth > 420 ? 3 : 2;
            final w = (c.maxWidth - (cols - 1) * 8) / cols;
            final metrics = [
              _Metric(Iconsax.speedometer, l10n.translate('gps.speed'), GpsFormat.speed(device.speed)),
              _Metric(
                Iconsax.direct_right,
                l10n.translate('gps.heading'),
                '${GpsFormat.heading(device.dir)} · ${device.dir.round()}°',
              ),
              _Metric(
                Iconsax.key,
                l10n.translate('gps.ignition'),
                l10n.translate(
                  device.accStatus == 1 ? 'gps.on' : (device.accStatus == 0 ? 'gps.off' : 'gps.unknown'),
                ),
                color: device.accStatus == 1 ? AppColors.success : null,
              ),
              _Metric(
                Iconsax.battery_charging,
                l10n.translate('gps.voltage'),
                device.voltage == null ? '—' : '${device.voltage!.toStringAsFixed(1)} V',
                color: (device.voltage ?? 99) < 11 ? AppColors.error : null,
              ),
              _Metric(Iconsax.routing_2, l10n.translate('gps.todayKm'), GpsFormat.km(device.todayKm)),
              _Metric(Iconsax.chart_2, l10n.translate('gps.totalKm'), GpsFormat.km(device.totalKm)),
            ];
            return Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [for (final m in metrics) SizedBox(width: w, child: m)],
            );
          },
        ),
        const SizedBox(height: 16),

        // ── Informations ──
        _Section(
          children: [
            _InfoRow(Iconsax.driver, l10n.translate('gps.driver'), driver ?? l10n.translate('gps.noActiveShift')),
            _InfoRow(Iconsax.people, l10n.translate('gps.group'), device.groupName ?? '—'),
            if (device.zoneIds.isNotEmpty)
              _InfoRow(
                Iconsax.location_tick,
                l10n.translate('gps.zones.currentZones'),
                [
                  for (final id in device.zoneIds)
                    '${ref.watch(gpsZoneByIdProvider(id))?.name ?? '—'}'
                        '${device.zoneSince[id] == null ? '' : ' · ${GpsFormat.duration(DateTime.now().difference(device.zoneSince[id]!))}'}',
                ].join('\n'),
              ),
            _InfoRow(
              Iconsax.gps,
              l10n.translate('gps.lastFix'),
              '${GpsFormat.dateTime(device.pointTime)} · ${GpsFormat.ago(l10n, device.pointTime)}',
            ),
            _InfoRow(
              Iconsax.wifi_square,
              l10n.translate('gps.lastContact'),
              '${GpsFormat.dateTime(device.heartTime)} · ${GpsFormat.ago(l10n, device.heartTime)}',
            ),
            if (device.imei != null) _InfoRow(Iconsax.radar, 'IMEI', device.imei!),
            if (device.hasPosition)
              _InfoRow(
                Iconsax.location,
                l10n.translate('gps.coordinates'),
                GpsFormat.coords(device.lat!, device.lon!),
                trailing: IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Iconsax.copy, size: 16, color: AppColors.textSecondary),
                  tooltip: l10n.translate('gps.copy'),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: GpsFormat.coords(device.lat!, device.lon!)));
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(l10n.translate('gps.copied'))),
                    );
                  },
                ),
              ),
          ],
        ),

        // ── Association camion ──
        if (!device.isLinked) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.warning.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.warning.withValues(alpha: 0.4)),
            ),
            child: Row(
              children: [
                const Icon(Iconsax.link_21, color: AppColors.warning, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    l10n.translate('gps.notLinkedHint'),
                    style: const TextStyle(color: AppColors.textSecondary, fontSize: 12.5),
                  ),
                ),
                if (canLink)
                  TextButton(
                    onPressed: () => showGpsLinkTruckDialog(context, device),
                    child: Text(l10n.translate('gps.link')),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(text, style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.w600)),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric(this.icon, this.label, this.value, {this.color});

  final IconData icon;
  final String label;
  final String value;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.backgroundSecondary,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.surfaceBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 14, color: AppColors.textTertiary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: AppColors.textTertiary, fontSize: 11),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: color ?? AppColors.textPrimary, fontSize: 15, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        color: AppColors.backgroundSecondary,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.surfaceBorder),
      ),
      child: Column(children: children),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow(this.icon, this.label, this.value, {this.trailing});

  final IconData icon;
  final String label;
  final String value;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Icon(icon, size: 16, color: AppColors.textTertiary),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(color: AppColors.textTertiary, fontSize: 11)),
                const SizedBox(height: 2),
                Text(value, style: const TextStyle(color: AppColors.textPrimary, fontSize: 13)),
              ],
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

class _SquareButton extends StatelessWidget {
  const _SquareButton({required this.icon, required this.tooltip, required this.onTap});

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: AppColors.surfaceLight,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: SizedBox(width: 48, height: 48, child: Icon(icon, color: AppColors.textPrimary, size: 20)),
        ),
      ),
    );
  }
}

/// Texte d'un statut pour les écrans qui n'ont que la valeur Firestore.
String gpsStatusLabel(AppLocalizations l10n, GpsVehicleStatus s) => l10n.translate(s.l10nKey);
