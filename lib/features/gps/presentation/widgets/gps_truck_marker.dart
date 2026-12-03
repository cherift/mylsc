import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:iconsax/iconsax.dart';
import 'package:latlong2/latlong.dart';

import '../../../../core/theme/app_theme.dart';
import '../../domain/models/gps_device_model.dart';
import '../../domain/models/gps_vehicle_status.dart';

const _markerWidth = 150.0;
const _markerHeight = 74.0;
const _dotTop = 22.0; // centre du rond, depuis le haut du marqueur

/// Marqueur flutter_map d'un camion : rond coloré selon le statut, flèche orientée
/// selon le cap quand il roule, étiquette facultative sous le rond.
Marker gpsTruckMarker({
  required GpsDeviceModel device,
  required LatLng point,
  required bool selected,
  required bool showLabel,
  required VoidCallback onTap,
  double? heading,
  double? speed,
}) {
  return Marker(
    key: ValueKey('gps-${device.carId}'),
    point: point,
    width: _markerWidth,
    height: _markerHeight,
    alignment: Marker.computePixelAlignment(
      width: _markerWidth,
      height: _markerHeight,
      left: _markerWidth / 2,
      top: _dotTop,
    ),
    child: GestureDetector(
      onTap: onTap,
      child: GpsTruckDot(
        status: device.status,
        heading: heading ?? device.dir,
        selected: selected,
        label: showLabel || selected ? device.displayName : null,
        speed: speed ?? device.speed,
      ),
    ),
  );
}

class GpsTruckDot extends StatelessWidget {
  const GpsTruckDot({
    required this.status,
    required this.heading,
    super.key,
    this.selected = false,
    this.label,
    this.speed = 0,
  });

  final GpsVehicleStatus status;
  final double heading;
  final bool selected;
  final String? label;
  final double speed;

  @override
  Widget build(BuildContext context) {
    final size = selected ? 40.0 : 30.0;
    final moving = status == GpsVehicleStatus.enMouvement;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(height: _dotTop - size / 2),
        AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: status.color,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: selected ? 3 : 2),
            boxShadow: [
              BoxShadow(
                color: status.color.withValues(alpha: selected ? 0.7 : 0.45),
                blurRadius: selected ? 18 : 8,
                spreadRadius: selected ? 3 : 0,
              ),
            ],
          ),
          child: moving
              ? Transform.rotate(
                  angle: heading * math.pi / 180,
                  child: Icon(Icons.navigation_rounded, size: size * 0.6, color: Colors.white),
                )
              : Icon(Iconsax.truck, size: size * 0.5, color: Colors.white),
        ),
        if (label != null) ...[
          const SizedBox(height: 3),
          Container(
            constraints: const BoxConstraints(maxWidth: _markerWidth),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: selected ? AppColors.primary : AppColors.background.withValues(alpha: 0.85),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: selected ? AppColors.primaryLight : AppColors.surfaceBorder),
            ),
            child: Text(
              moving ? '$label · ${speed.round()} km/h' : label!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ],
    );
  }
}
