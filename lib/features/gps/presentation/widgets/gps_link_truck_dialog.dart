import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax/iconsax.dart';

import '../../../../core/i18n/app_localizations.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../trucks/domain/models/truck_model.dart';
import '../../../trucks/presentation/providers/truck_providers.dart';
import '../../domain/models/gps_device_model.dart';
import '../providers/gps_providers.dart';

/// Association manuelle d'une balise à un camion (G.2.2), quand l'association
/// automatique (plaque / n° interne) n'a pas trouvé de correspondance unique.
Future<void> showGpsLinkTruckDialog(BuildContext context, GpsDeviceModel device) {
  return showDialog<void>(
    context: context,
    builder: (_) => _LinkTruckDialog(device: device),
  );
}

class _LinkTruckDialog extends ConsumerStatefulWidget {
  const _LinkTruckDialog({required this.device});

  final GpsDeviceModel device;

  @override
  ConsumerState<_LinkTruckDialog> createState() => _LinkTruckDialogState();
}

class _LinkTruckDialogState extends ConsumerState<_LinkTruckDialog> {
  String _query = '';
  bool _saving = false;

  Future<void> _link(TruckModel truck) async {
    final l10n = AppLocalizations.of(context);
    setState(() => _saving = true);
    try {
      await ref.read(gpsRepositoryProvider).linkDeviceToTruck(carId: widget.device.carId, truckId: truck.id);
      if (!mounted) return;
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.translate('gps.linkDone')), backgroundColor: AppColors.success),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${l10n.translate('gps.linkError')} : $e'), backgroundColor: AppColors.error),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final trucksAsync = ref.watch(trucksStreamProvider);
    final q = _query.toLowerCase();

    return AlertDialog(
      backgroundColor: AppColors.surface,
      title: Text(l10n.translate('gps.linkTitle')),
      content: SizedBox(
        width: 440,
        height: 460,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${l10n.translate('gps.device')} : ${widget.device.name}',
              style: const TextStyle(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 12),
            TextField(
              autofocus: true,
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(
                prefixIcon: const Icon(Iconsax.search_normal, size: 18),
                hintText: l10n.translate('gps.searchTruck'),
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: trucksAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => Center(child: Text('$e')),
                data: (trucks) {
                  final list = trucks
                      .where((t) => t.isActive)
                      .where((t) =>
                          q.isEmpty ||
                          t.immatriculation.toLowerCase().contains(q) ||
                          t.numeroInterneFlotte.toLowerCase().contains(q))
                      .toList()
                    ..sort((a, b) => a.numeroInterneFlotte.compareTo(b.numeroInterneFlotte));
                  return ListView.builder(
                    itemCount: list.length,
                    itemBuilder: (_, i) {
                      final t = list[i];
                      final linkedElsewhere = (t.identifiantGPS ?? '').isNotEmpty &&
                          t.identifiantGPS != widget.device.carId;
                      return ListTile(
                        enabled: !_saving,
                        leading: const Icon(Iconsax.truck, color: AppColors.textSecondary),
                        title: Text('${t.numeroInterneFlotte} · ${t.immatriculation}'),
                        subtitle: linkedElsewhere
                            ? Text(
                                l10n.translate('gps.alreadyLinked'),
                                style: const TextStyle(color: AppColors.warning, fontSize: 12),
                              )
                            : null,
                        onTap: () => _link(t),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.translate('common.cancel')),
        ),
      ],
    );
  }
}
