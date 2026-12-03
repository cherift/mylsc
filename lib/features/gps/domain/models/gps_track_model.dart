import 'package:latlong2/latlong.dart';

/// Point d'historique enregistré par `syncGpsPositions`
/// (`gps_tracks/{carId}_{yyyyMMdd}.points[]`).
class GpsTrackPoint {
  const GpsTrackPoint({
    required this.time,
    required this.lat,
    required this.lon,
    this.speed = 0,
    this.dir = 0,
    this.acc = -1,
  });

  factory GpsTrackPoint.fromJson(Map<String, dynamic> json) {
    return GpsTrackPoint(
      time: DateTime.fromMillisecondsSinceEpoch((json['t'] as num).toInt()),
      lat: (json['lat'] as num).toDouble(),
      lon: (json['lon'] as num).toDouble(),
      speed: (json['s'] as num?)?.toDouble() ?? 0,
      dir: (json['d'] as num?)?.toDouble() ?? 0,
      acc: (json['a'] as num?)?.toInt() ?? -1,
    );
  }

  final DateTime time;
  final double lat;
  final double lon;

  /// km/h
  final double speed;
  final double dir;
  final int acc;

  LatLng get position => LatLng(lat, lon);

  Map<String, dynamic> toJson() => {
        't': time.millisecondsSinceEpoch,
        'lat': lat,
        'lon': lon,
        's': speed,
        'd': dir,
        'a': acc,
      };

  GpsTrackPoint copyWith({DateTime? time, double? speed}) => GpsTrackPoint(
        time: time ?? this.time,
        lat: lat,
        lon: lon,
        speed: speed ?? this.speed,
        dir: dir,
        acc: acc,
      );
}

/// Arrêt détecté sur un trajet (vitesse nulle pendant au moins [GpsTrack.minStop]).
class GpsStop {
  const GpsStop({
    required this.start,
    required this.end,
    required this.position,
  });

  final DateTime start;
  final DateTime end;
  final LatLng position;

  Duration get duration => end.difference(start);
}

/// Trajet reconstitué sur une période, avec ses indicateurs.
class GpsTrack {
  GpsTrack(List<GpsTrackPoint> source)
      : points = List<GpsTrackPoint>.unmodifiable(
          List<GpsTrackPoint>.of(source)
            ..sort((GpsTrackPoint a, GpsTrackPoint b) => a.time.compareTo(b.time)),
        ) {
    _compute();
  }

  /// Durée minimale pour qu'un arrêt soit retenu.
  static const minStop = Duration(minutes: 5);

  /// Au-delà, deux points consécutifs ne sont pas reliés (balise muette).
  static const maxGap = Duration(minutes: 20);

  final List<GpsTrackPoint> points;
  late final double distanceKm;
  late final Duration drivingTime;
  late final double maxSpeed;
  late final List<GpsStop> stops;

  bool get isEmpty => points.isEmpty;
  DateTime? get start => points.isEmpty ? null : points.first.time;
  DateTime? get end => points.isEmpty ? null : points.last.time;
  double get averageSpeed =>
      drivingTime.inSeconds == 0 ? 0 : distanceKm / (drivingTime.inSeconds / 3600);

  /// Segments continus (coupés quand la balise a été muette plus de [maxGap]).
  List<List<LatLng>> get segments {
    final result = <List<LatLng>>[];
    var current = <LatLng>[];
    for (var i = 0; i < points.length; i++) {
      if (i > 0 && points[i].time.difference(points[i - 1].time) > maxGap) {
        if (current.length > 1) result.add(current);
        current = <LatLng>[];
      }
      current.add(points[i].position);
    }
    if (current.length > 1) result.add(current);
    return result;
  }

  /// Point le plus proche dans le temps (pour placer pesées et pleins sur la carte).
  GpsTrackPoint? nearestTo(DateTime time) {
    if (points.isEmpty) return null;
    if (time.isBefore(points.first.time.subtract(maxGap)) ||
        time.isAfter(points.last.time.add(maxGap))) {
      return null;
    }
    var best = points.first;
    var bestDiff = best.time.difference(time).abs();
    for (final p in points) {
      final diff = p.time.difference(time).abs();
      if (diff < bestDiff) {
        best = p;
        bestDiff = diff;
      }
    }
    return best;
  }

  void _compute() {
    const distance = Distance();
    var km = 0.0;
    var driving = Duration.zero;
    var vmax = 0.0;
    final detectedStops = <GpsStop>[];
    DateTime? stopStart;
    LatLng? stopPos;

    for (var i = 0; i < points.length; i++) {
      final p = points[i];
      if (p.speed > vmax) vmax = p.speed;

      if (i > 0) {
        final prev = points[i - 1];
        final gap = p.time.difference(prev.time);
        if (gap <= maxGap) {
          km += distance.as(LengthUnit.Meter, prev.position, p.position) / 1000;
          if (prev.speed > 3 || p.speed > 3) driving += gap;
        }
      }

      final stopped = p.speed <= 3;
      if (stopped && stopStart == null) {
        stopStart = p.time;
        stopPos = p.position;
      }
      final isLast = i == points.length - 1;
      if (stopStart != null && (!stopped || isLast)) {
        final stopEnd = stopped ? p.time : points[i - 1].time;
        if (stopEnd.difference(stopStart) >= minStop) {
          detectedStops.add(GpsStop(start: stopStart, end: stopEnd, position: stopPos!));
        }
        if (!stopped) {
          stopStart = null;
          stopPos = null;
        }
      }
    }

    distanceKm = km;
    drivingTime = driving;
    maxSpeed = vmax;
    stops = detectedStops;
  }
}
