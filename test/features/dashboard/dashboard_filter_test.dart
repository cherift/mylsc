import 'package:fleet_manager/features/dashboard/domain/models/dashboard_filter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DashboardFilter — heures', () {
    test('plage avec heures : bornes à la minute près', () {
      final filter = DashboardFilter(
        dateRange: DateTimeRange(
          start: DateTime(2026, 12, 1, 6, 30),
          end: DateTime(2026, 12, 1, 18),
        ),
      );
      expect(filter.matchesDate(DateTime(2026, 12, 1, 6, 29, 59)), isFalse);
      expect(filter.matchesDate(DateTime(2026, 12, 1, 6, 30)), isTrue);
      expect(filter.matchesDate(DateTime(2026, 12, 1, 18, 0, 59)), isTrue);
      expect(filter.matchesDate(DateTime(2026, 12, 1, 18, 1)), isFalse);
    });

    test('fin à 00:00 (sans heure) : toute la journée', () {
      final filter = DashboardFilter(
        dateRange: DateTimeRange(start: DateTime(2026, 11, 30), end: DateTime(2026, 12, 2)),
      );
      expect(filter.matchesDate(DateTime(2026, 12, 2, 23, 59, 30)), isTrue);
      expect(filter.matchesDate(DateTime(2026, 12, 3)), isFalse);
      expect(
        DashboardFilter.formatRange(filter.dateRange!),
        '30/11/2026 00:00 → 02/12/2026 23:59',
      );
    });
  });
}
