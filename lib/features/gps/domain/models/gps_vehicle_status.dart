import 'package:flutter/material.dart';
import 'package:iconsax/iconsax.dart';

/// Statut d'un véhicule suivi par GPS.
///
/// Calculé côté Cloud Functions (`functions/src/gps/status.ts`) pour que tous
/// les clients affichent le même statut : l'app ne fait que le lire.
enum GpsVehicleStatus {
  enMouvement('enMouvement', Color(0xFF10B981), Iconsax.driving),
  ralenti('ralenti', Color(0xFFF59E0B), Iconsax.timer_1),
  arrete('arrete', Color(0xFFEF4444), Iconsax.stop_circle),
  inactif('inactif', Color(0xFF8B5CF6), Iconsax.moon),
  horsLigne('horsLigne', Color(0xFF6B7280), Iconsax.wifi_square),
  aucuneDonnee('aucuneDonnee', Color(0xFF4B5563), Iconsax.location_slash);

  const GpsVehicleStatus(this.value, this.color, this.icon);

  /// Valeur stockée dans Firestore (`gps_devices.status`).
  final String value;
  final Color color;
  final IconData icon;

  /// Clé de traduction : `gps.status.<value>`.
  String get l10nKey => 'gps.status.$value';

  static GpsVehicleStatus fromString(String? value) {
    return GpsVehicleStatus.values.firstWhere(
      (s) => s.value == value,
      orElse: () => GpsVehicleStatus.aucuneDonnee,
    );
  }
}
