import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Sélecteurs de date et d'heure partagés (thème sombre de l'app, heure 24 h).
class DateTimePicker {
  const DateTimePicker._();

  static Widget _theme(BuildContext context, Widget? child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: const ColorScheme.dark(
            primary: AppColors.primary,
            surface: AppColors.backgroundSecondary,
          ),
        ),
        child: MediaQuery(
          data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
          child: child!,
        ),
      );

  /// Choisit une date en conservant l'heure de [initial].
  static Future<DateTime?> date(
    BuildContext context, {
    required DateTime initial,
    required DateTime firstDate,
    required DateTime lastDate,
  }) async {
    final day = DateUtils.dateOnly(initial);
    final picked = await showDatePicker(
      context: context,
      initialDate: day.isBefore(firstDate)
          ? firstDate
          : (day.isAfter(lastDate) ? lastDate : day),
      firstDate: firstDate,
      lastDate: lastDate,
      builder: _theme,
    );
    if (picked == null) return null;
    return DateTime(picked.year, picked.month, picked.day, initial.hour, initial.minute);
  }

  /// Choisit une heure pour le jour de [initial].
  static Future<DateTime?> time(BuildContext context, {required DateTime initial}) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
      initialEntryMode: TimePickerEntryMode.input,
      builder: _theme,
    );
    if (picked == null) return null;
    return DateTime(initial.year, initial.month, initial.day, picked.hour, picked.minute);
  }

  /// Date puis heure (l'heure peut être annulée : la date est alors conservée).
  static Future<DateTime?> dateTime(
    BuildContext context, {
    required DateTime initial,
    required DateTime firstDate,
    required DateTime lastDate,
  }) async {
    final day = await date(context, initial: initial, firstDate: firstDate, lastDate: lastDate);
    if (day == null || !context.mounted) return day;
    return await time(context, initial: day) ?? day;
  }
}
