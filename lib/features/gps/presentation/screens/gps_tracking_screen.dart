import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax/iconsax.dart';

import '../../../../core/i18n/app_localizations.dart';
import '../../../../core/theme/app_theme.dart';
import '../providers/gps_providers.dart';
import '../widgets/gps_alerts_view.dart';
import '../widgets/gps_live_view.dart';
import '../widgets/gps_shares_view.dart';
import '../widgets/gps_stats_view.dart';
import '../widgets/gps_zones_view.dart';

/// Module « Suivi GPS » (menu index 3) : suivi en temps réel, alertes, zones, rapports
/// et, pour la direction, partages du suivi avec une équipe externe.
class GpsTrackingScreen extends ConsumerStatefulWidget {
  const GpsTrackingScreen({super.key});

  @override
  ConsumerState<GpsTrackingScreen> createState() => _GpsTrackingScreenState();
}

class _GpsTrackingScreenState extends ConsumerState<GpsTrackingScreen>
    with TickerProviderStateMixin {
  TabController? _tabs;
  int _length = 0;

  /// L'onglet « Partages » n'existe que pour la direction : le contrôleur suit le
  /// nombre d'onglets (l'ancien est libéré après l'image, une fois détaché).
  TabController _controller(int length) {
    final current = _tabs;
    if (current != null && _length == length) return current;
    final next = TabController(
      length: length,
      vsync: this,
      initialIndex: (current?.index ?? 0).clamp(0, length - 1),
    );
    if (current != null) WidgetsBinding.instance.addPostFrameCallback((_) => current.dispose());
    _tabs = next;
    _length = length;
    return next;
  }

  @override
  void dispose() {
    _tabs?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final unread = ref.watch(gpsUnreadAlertsCountProvider);
    final canShare = ref.watch(gpsCanShareProvider);
    final tabs = _controller(canShare ? 5 : 4);

    return ColoredBox(
      color: AppColors.background,
      child: Column(
        children: [
          Container(
            decoration: const BoxDecoration(
              color: AppColors.backgroundSecondary,
              border: Border(bottom: BorderSide(color: AppColors.surfaceBorder)),
            ),
            child: TabBar(
              controller: tabs,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              indicatorColor: AppColors.primary,
              labelColor: AppColors.textPrimary,
              unselectedLabelColor: AppColors.textSecondary,
              dividerColor: Colors.transparent,
              tabs: [
                Tab(
                  height: 52,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Iconsax.radar, size: 18),
                      const SizedBox(width: 6),
                      Text(l10n.translate('gps.tabs.live')),
                    ],
                  ),
                ),
                Tab(
                  height: 52,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Iconsax.notification, size: 18),
                      const SizedBox(width: 6),
                      Text(l10n.translate('gps.tabs.alerts')),
                      if (unread > 0) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(
                            color: AppColors.error,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            unread > 99 ? '99+' : '$unread',
                            style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Tab(
                  height: 52,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Iconsax.location_tick, size: 18),
                      const SizedBox(width: 6),
                      Text(l10n.translate('gps.tabs.zones')),
                    ],
                  ),
                ),
                Tab(
                  height: 52,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Iconsax.document_text, size: 18),
                      const SizedBox(width: 6),
                      Text(l10n.translate('gps.tabs.stats')),
                    ],
                  ),
                ),
                if (canShare)
                  Tab(
                    height: 52,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Iconsax.share, size: 18),
                        const SizedBox(width: 6),
                        Text(l10n.translate('gps.tabs.shares')),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: TabBarView(
              controller: tabs,
              // La carte gère ses propres gestes : pas de balayage entre onglets.
              physics: const NeverScrollableScrollPhysics(),
              children: [
                const GpsLiveView(),
                const GpsAlertsView(),
                const GpsZonesView(),
                const GpsStatsView(),
                if (canShare) const GpsSharesView(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
