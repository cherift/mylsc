import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax/iconsax.dart';

import '../../../../core/i18n/app_localizations.dart';
import '../../../../core/theme/app_theme.dart';
import '../../domain/models/gps_device_model.dart';
import '../../domain/models/gps_vehicle_status.dart';
import '../providers/gps_providers.dart';
import 'gps_format.dart';

/// Liste des balises regroupées par groupe WhatsGPS (Bennes, Remorques…),
/// groupes repliables.
class GpsVehicleList extends ConsumerStatefulWidget {
  const GpsVehicleList({
    required this.devices,
    required this.selectedCarId,
    required this.onSelected,
    super.key,
    this.controller,
  });

  final List<GpsDeviceModel> devices;
  final String? selectedCarId;
  final ValueChanged<GpsDeviceModel> onSelected;
  final ScrollController? controller;

  @override
  ConsumerState<GpsVehicleList> createState() => _GpsVehicleListState();
}

class _GpsVehicleListState extends ConsumerState<GpsVehicleList> {
  final _collapsed = <String>{};

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final drivers = ref.watch(gpsDriverByTruckProvider);

    if (widget.devices.isEmpty) {
      return ListView(
        controller: widget.controller,
        children: [
          const SizedBox(height: 40),
          const Icon(Iconsax.search_normal, size: 36, color: AppColors.textTertiary),
          const SizedBox(height: 12),
          Text(
            l10n.translate('gps.noVehicle'),
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.textSecondary),
          ),
        ],
      );
    }

    final groups = <String, List<GpsDeviceModel>>{};
    for (final d in widget.devices) {
      groups.putIfAbsent(d.groupName ?? l10n.translate('gps.noGroup'), () => []).add(d);
    }
    final groupNames = groups.keys.toList()..sort((a, b) => groups[b]!.length.compareTo(groups[a]!.length));

    return ListView(
      controller: widget.controller,
      padding: const EdgeInsets.only(bottom: 16),
      children: [
        for (final g in groupNames) ...[
          _GroupHeader(
            name: g == 'defaultGroup' ? l10n.translate('gps.defaultGroup') : g,
            count: groups[g]!.length,
            moving: groups[g]!.where((d) => d.status == GpsVehicleStatus.enMouvement).length,
            collapsed: _collapsed.contains(g),
            onTap: () => setState(() => _collapsed.contains(g) ? _collapsed.remove(g) : _collapsed.add(g)),
          ),
          if (!_collapsed.contains(g))
            for (final d in groups[g]!)
              _VehicleTile(
                device: d,
                driver: d.truckId == null ? null : drivers[d.truckId],
                selected: d.carId == widget.selectedCarId,
                onTap: () => widget.onSelected(d),
              ),
        ],
      ],
    );
  }
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader({
    required this.name,
    required this.count,
    required this.moving,
    required this.collapsed,
    required this.onTap,
  });

  final String name;
  final int count;
  final int moving;
  final bool collapsed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
        child: Row(
          children: [
            AnimatedRotation(
              turns: collapsed ? -0.25 : 0,
              duration: const Duration(milliseconds: 150),
              child: const Icon(Icons.expand_more, size: 18, color: AppColors.textTertiary),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                name.toUpperCase(),
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.8,
                ),
              ),
            ),
            if (moving > 0)
              Container(
                margin: const EdgeInsets.only(right: 6),
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: GpsVehicleStatus.enMouvement.color.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '$moving',
                  style:
                      TextStyle(color: GpsVehicleStatus.enMouvement.color, fontSize: 11, fontWeight: FontWeight.w700),
                ),
              ),
            Text('$count', style: const TextStyle(color: AppColors.textTertiary, fontSize: 12)),
          ],
        ),
      ),
    );
  }
}

class _VehicleTile extends StatelessWidget {
  const _VehicleTile({
    required this.device,
    required this.selected,
    required this.onTap,
    this.driver,
  });

  final GpsDeviceModel device;
  final String? driver;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final s = device.status;
    final moving = s == GpsVehicleStatus.enMouvement;
    final since = device.statusSince ?? device.staticTime;

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: selected ? AppColors.primary.withValues(alpha: 0.14) : AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.fromLTRB(10, 10, 12, 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: selected ? AppColors.primary : AppColors.surfaceBorder),
            ),
            child: Row(
              children: [
                Container(
                  width: 4,
                  height: 38,
                  decoration: BoxDecoration(color: s.color, borderRadius: BorderRadius.circular(2)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              device.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: AppColors.textPrimary,
                                fontWeight: FontWeight.w600,
                                fontSize: 13.5,
                              ),
                            ),
                          ),
                          if (!device.isLinked) ...[
                            const SizedBox(width: 6),
                            Tooltip(
                              message: l10n.translate('gps.notLinked'),
                              child: const Icon(Iconsax.link_21, size: 13, color: AppColors.warning),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        [
                          l10n.translate(s.l10nKey),
                          if (driver != null) driver!,
                          // Durée dans le statut (début de l'arrêt pour un camion
                          // immobile), comme la fiche et la page partagée ; la
                          // dernière position est rafraîchie même à l'arrêt.
                          if (since != null)
                            l10n
                                .translate('gps.since')
                                .replaceAll('{d}', GpsFormat.duration(DateTime.now().difference(since)))
                          else
                            GpsFormat.ago(l10n, device.pointTime),
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: s.color.withValues(alpha: 0.95), fontSize: 11.5),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      moving ? GpsFormat.speed(device.speed) : '—',
                      style: TextStyle(
                        color: moving ? AppColors.textPrimary : AppColors.textTertiary,
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 3),
                    if (device.voltage != null)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Iconsax.battery_charging,
                            size: 12,
                            color: device.voltage! < 11 ? AppColors.error : AppColors.success,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            '${device.voltage!.toStringAsFixed(1)} V',
                            style: const TextStyle(color: AppColors.textTertiary, fontSize: 11),
                          ),
                        ],
                      ),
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
