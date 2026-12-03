import 'package:flutter/material.dart';
import 'package:iconsax/iconsax.dart';

/// Événement métier placé sur un trajet GPS (rapprochement position ↔ pesées ↔ pleins).
enum GpsTimelineEventType {
  weighingMine(Iconsax.weight, Color(0xFFF59E0B)),
  weighingPort(Iconsax.weight, Color(0xFF3B82F6)),
  weighingStorage(Iconsax.box, Color(0xFF8B5CF6)),
  fuel(Iconsax.gas_station, Color(0xFF10B981));

  const GpsTimelineEventType(this.icon, this.color);

  final IconData icon;
  final Color color;
}

class GpsTimelineEvent {
  const GpsTimelineEvent({
    required this.type,
    required this.time,
    required this.title,
    this.detail,
  });

  final GpsTimelineEventType type;
  final DateTime time;

  /// Ex. « Pesée mine », « Plein carburant » (déjà traduit).
  final String title;

  /// Ex. « 32,4 t · Bon 1204 », « 300 L ».
  final String? detail;

  GpsTimelineEvent copyWith({String? title, String? detail}) => GpsTimelineEvent(
        type: type,
        time: time,
        title: title ?? this.title,
        detail: detail ?? this.detail,
      );

  Map<String, dynamic> toJson() => {
        'type': type.name,
        'time': time.toIso8601String(),
        'title': title,
        'detail': detail,
      };
}
