import 'package:flutter/material.dart';

/// Modèle de filtre pour les dashboards
/// Permet de filtrer les données par plage de dates, par liste de camions
/// et/ou par client (pesées — T.37)
class DashboardFilter {
  const DashboardFilter({
    this.dateRange,
    this.selectedTruckIds,
    this.selectedClientIds,
  });

  /// Identifiant réservé aux pesées sans client (antérieures à T.34)
  static const noClientId = '__none__';

  /// Plage de dates sélectionnée (null = pas de restriction)
  final DateTimeRange? dateRange;

  /// IDs des camions sélectionnés (null = pas de restriction, empty set = aucun)
  final Set<String>? selectedTruckIds;

  /// IDs des clients sélectionnés (null = pas de restriction).
  /// Peut contenir [noClientId] pour inclure les pesées sans client.
  final Set<String>? selectedClientIds;

  /// Vrai si au moins un filtre est actif
  bool get isActive =>
      dateRange != null ||
      (selectedTruckIds != null && selectedTruckIds!.isNotEmpty) ||
      selectedClientIds != null;

  /// Vérifie si une pesée (par son client) passe le filtre
  bool matchesClient(String? clientId) {
    if (selectedClientIds == null) return true;
    return selectedClientIds!.contains(clientId ?? noClientId);
  }

  /// Vérifie si un camion passe le filtre
  bool matchesTruck(String truckId) {
    if (selectedTruckIds == null) return true;
    return selectedTruckIds!.contains(truckId);
  }

  /// Vérifie si une date passe le filtre (heures comprises)
  bool matchesDate(DateTime? dt) {
    if (dateRange == null || dt == null) return true;
    return rangeContains(dateRange!, dt);
  }

  /// Plage avec heures : une fin à 00:00 (plage sans heure, ancien format ou
  /// sélecteur de jours) couvre toute la journée, soit jusqu'à 23:59.
  static DateTimeRange normalizeRange(DateTimeRange range) {
    final end = range.end;
    if (end.hour == 0 && end.minute == 0 && end.second == 0) {
      return DateTimeRange(
        start: range.start,
        end: DateTime(end.year, end.month, end.day, 23, 59),
      );
    }
    return range;
  }

  /// Début inclus, fin incluse à la minute près (23:59 couvre 23:59:59).
  static bool rangeContains(DateTimeRange range, DateTime dt) {
    final r = normalizeRange(range);
    final endMinute = DateTime(r.end.year, r.end.month, r.end.day, r.end.hour, r.end.minute);
    return !dt.isBefore(r.start) && dt.isBefore(endMinute.add(const Duration(minutes: 1)));
  }

  static String _two(int v) => v.toString().padLeft(2, '0');

  /// `dd/MM/yyyy HH:mm`
  static String formatDateTime(DateTime d) =>
      '${_two(d.day)}/${_two(d.month)}/${d.year} ${_two(d.hour)}:${_two(d.minute)}';

  /// Période affichée dans les en-têtes (`… → …`), heures comprises.
  static String formatRange(DateTimeRange range) {
    final r = normalizeRange(range);
    return '${formatDateTime(r.start)} → ${formatDateTime(r.end)}';
  }

  /// Crée une copie avec des modifications
  DashboardFilter copyWith({
    DateTimeRange? dateRange,
    Set<String>? selectedTruckIds,
    Set<String>? selectedClientIds,
    bool clearDateRange = false,
    bool clearTruckIds = false,
    bool clearClientIds = false,
  }) {
    return DashboardFilter(
      dateRange: clearDateRange ? null : (dateRange ?? this.dateRange),
      selectedTruckIds:
          clearTruckIds ? null : (selectedTruckIds ?? this.selectedTruckIds),
      selectedClientIds: clearClientIds
          ? null
          : (selectedClientIds ?? this.selectedClientIds),
    );
  }
}
