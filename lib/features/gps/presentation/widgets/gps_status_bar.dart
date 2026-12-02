import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax/iconsax.dart';

import '../../../../core/i18n/app_localizations.dart';
import '../../../../core/theme/app_theme.dart';
import '../../domain/models/gps_vehicle_status.dart';
import '../providers/gps_providers.dart';

/// Bandeau de compteurs par statut. Un clic filtre la liste et la carte ;
/// un second clic (ou « Total ») retire le filtre.
class GpsStatusBar extends ConsumerWidget {
  const GpsStatusBar({
    required this.selected,
    required this.onSelected,
    super.key,
    this.compact = false,
  });

  final GpsVehicleStatus? selected;
  final ValueChanged<GpsVehicleStatus?> onSelected;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final counts = ref.watch(gpsStatusCountsProvider);
    final total = counts.values.fold<int>(0, (a, b) => a + b);

    final tiles = <Widget>[
      _StatusTile(
        label: l10n.translate('gps.total'),
        count: total,
        color: AppColors.primary,
        icon: Iconsax.truck_fast,
        active: selected == null,
        compact: compact,
        onTap: () => onSelected(null),
      ),
      for (final s in GpsVehicleStatus.values)
        if (counts[s]! > 0 || s != GpsVehicleStatus.aucuneDonnee)
          _StatusTile(
            label: l10n.translate(s.l10nKey),
            count: counts[s]!,
            color: s.color,
            icon: s.icon,
            active: selected == s,
            compact: compact,
            onTap: () => onSelected(selected == s ? null : s),
          ),
    ];

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final t in tiles) Padding(padding: const EdgeInsets.only(right: 8), child: t),
        ],
      ),
    );
  }
}

class _StatusTile extends StatelessWidget {
  const _StatusTile({
    required this.label,
    required this.count,
    required this.color,
    required this.icon,
    required this.active,
    required this.compact,
    required this.onTap,
  });

  final String label;
  final int count;
  final Color color;
  final IconData icon;
  final bool active;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? color.withValues(alpha: 0.18) : AppColors.surface,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12, vertical: compact ? 7 : 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: active ? color : AppColors.surfaceBorder, width: active ? 1.5 : 1),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, size: compact ? 14 : 16, color: color),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '$count',
                    style: TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: compact ? 15 : 18,
                      fontWeight: FontWeight.w700,
                      height: 1.1,
                    ),
                  ),
                  Text(
                    label,
                    style: TextStyle(color: AppColors.textSecondary, fontSize: compact ? 10.5 : 11.5),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
