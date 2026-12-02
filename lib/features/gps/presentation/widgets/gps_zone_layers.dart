import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../domain/models/gps_zone_model.dart';

/// Calques de carte des zones : polygones, cercles (rayon en mètres) et étiquettes.
/// [highlightId] : zone sélectionnée, dessinée plus marquée.
List<Widget> gpsZoneLayers(
  List<GpsZoneModel> zones, {
  String? highlightId,
  bool showLabels = true,
  ValueChanged<GpsZoneModel>? onTapLabel,
}) {
  final drawable = zones.where((z) => z.hasGeometry).toList();
  if (drawable.isEmpty) return const [];

  double fill(GpsZoneModel z) => z.id == highlightId ? 0.32 : 0.16;
  double stroke(GpsZoneModel z) => z.id == highlightId ? 3 : 1.6;

  return [
    PolygonLayer(
      polygons: [
        for (final z in drawable)
          if (z.shape == GpsZoneShape.polygon)
            Polygon(
              points: z.points,
              color: z.color.withValues(alpha: fill(z)),
              borderColor: z.color,
              borderStrokeWidth: stroke(z),
            ),
      ],
    ),
    CircleLayer(
      circles: [
        for (final z in drawable)
          if (z.shape == GpsZoneShape.circle)
            CircleMarker(
              point: z.center!,
              radius: z.radiusM!,
              useRadiusInMeter: true,
              color: z.color.withValues(alpha: fill(z)),
              borderColor: z.color,
              borderStrokeWidth: stroke(z),
            ),
      ],
    ),
    if (showLabels)
      MarkerLayer(
        markers: [
          for (final z in drawable)
            if (z.anchor != null)
              Marker(
                point: z.anchor!,
                width: 160,
                height: 26,
                child: GestureDetector(
                  onTap: onTapLabel == null ? null : () => onTapLabel(z),
                  child: Center(child: GpsZoneLabel(zone: z, highlighted: z.id == highlightId)),
                ),
              ),
        ],
      ),
  ];
}

/// Pastille du nom de zone sur la carte.
class GpsZoneLabel extends StatelessWidget {
  const GpsZoneLabel({required this.zone, super.key, this.highlighted = false});

  final GpsZoneModel zone;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: highlighted ? 0.8 : 0.6),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: zone.color, width: highlighted ? 1.6 : 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(zone.type.icon, size: 11, color: zone.color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              zone.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

/// Cadre de carte englobant une ou plusieurs zones.
CameraFit? gpsZonesFit(Iterable<GpsZoneModel> zones, {EdgeInsets padding = const EdgeInsets.all(48)}) {
  final points = <LatLng>[for (final z in zones) ...z.boundsPoints];
  if (points.isEmpty) return null;
  if (points.length == 1) return CameraFit.coordinates(coordinates: points, padding: padding, maxZoom: 16);
  return CameraFit.bounds(bounds: LatLngBounds.fromPoints(points), padding: padding, maxZoom: 17);
}
