import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:iconsax/iconsax.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/i18n/app_localizations.dart';
import '../../../../core/theme/app_theme.dart';

/// Fonds de carte disponibles (sans clé d'API).
enum GpsMapStyle {
  hybrid('hybrid', Iconsax.global),
  satellite('satellite', Iconsax.gps),
  plan('plan', Iconsax.map),
  terrain('terrain', Iconsax.map_1);

  const GpsMapStyle(this.value, this.icon);

  final String value;
  final IconData icon;

  String get l10nKey => 'gps.mapStyle.$value';
}

/// Centre par défaut : axe Boké – Kamsar (zone d'opération).
const gpsDefaultCenter = LatLng(10.82, -14.2);
const gpsDefaultZoom = 10.0;

const _userAgent = 'com.soguibec.mylsc';
const _esriImagery =
    'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}';
const _esriPlaces =
    'https://server.arcgisonline.com/ArcGIS/rest/services/Reference/World_Boundaries_and_Places/MapServer/tile/{z}/{y}/{x}';
const _esriRoads =
    'https://server.arcgisonline.com/ArcGIS/rest/services/Reference/World_Transportation/MapServer/tile/{z}/{y}/{x}';

/// Couches de tuiles du style choisi (fond + éventuelles surcouches de libellés).
///
/// Les surcouches (routes, libellés) n'anticipent pas de tuiles hors écran
/// (`panBuffer: 0`) : au premier affichage, seules les tuiles visibles sont
/// demandées, ce qui accélère l'apparition de la carte.
List<Widget> gpsTileLayers(GpsMapStyle style) {
  switch (style) {
    case GpsMapStyle.hybrid:
      return [
        TileLayer(urlTemplate: _esriImagery, userAgentPackageName: _userAgent, maxNativeZoom: 18),
        TileLayer(urlTemplate: _esriRoads, userAgentPackageName: _userAgent, maxNativeZoom: 18, panBuffer: 0),
        TileLayer(urlTemplate: _esriPlaces, userAgentPackageName: _userAgent, maxNativeZoom: 18, panBuffer: 0),
      ];
    case GpsMapStyle.satellite:
      return [
        TileLayer(urlTemplate: _esriImagery, userAgentPackageName: _userAgent, maxNativeZoom: 18),
      ];
    case GpsMapStyle.plan:
      return [
        TileLayer(
          urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
          userAgentPackageName: _userAgent,
        ),
      ];
    case GpsMapStyle.terrain:
      return [
        TileLayer(
          urlTemplate: 'https://{s}.tile.opentopomap.org/{z}/{x}/{y}.png',
          userAgentPackageName: _userAgent,
          maxNativeZoom: 17,
        ),
      ];
  }
}

/// Couches de tuiles gardées tant que le style ne change pas.
///
/// Une nouvelle [TileLayer] à chaque reconstruction (minuteur, nouvelles
/// positions chaque minute) recrée son fournisseur de tuiles et son client
/// HTTP ; les garder évite ce travail et les rechargements.
class GpsTileLayersMemo {
  GpsMapStyle? _style;
  List<Widget> _layers = const [];

  List<Widget> of(GpsMapStyle style) {
    if (style != _style) {
      _style = style;
      _layers = gpsTileLayers(style);
    }
    return _layers;
  }
}

/// Dernière vue de la carte et fond choisi, mémorisés (session + navigateur)
/// pour rouvrir la carte directement au bon endroit, sans recadrage.
class GpsMapMemory {
  GpsMapMemory._();

  static const _keyLat = 'gps_map_lat';
  static const _keyLon = 'gps_map_lon';
  static const _keyZoom = 'gps_map_zoom';
  static const _keyStyle = 'gps_map_style';

  static LatLng? center;
  static double? zoom;
  static GpsMapStyle? style;
  static Future<void>? _loading;

  static bool get hasCamera => center != null && zoom != null;

  /// Préférences déjà lues dans cette session.
  static bool get isLoaded => _loadDone;
  static bool _loadDone = false;

  /// Lit les préférences une seule fois par session (immédiat ensuite).
  static Future<void> load() => _loading ??= _load();

  static Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final lat = prefs.getDouble(_keyLat);
      final lon = prefs.getDouble(_keyLon);
      final z = prefs.getDouble(_keyZoom);
      if (lat != null && lon != null && z != null && lat.abs() <= 90 && lon.abs() <= 180) {
        center = LatLng(lat, lon);
        zoom = z.clamp(3, 19).toDouble();
      }
      final st = prefs.getString(_keyStyle);
      style = GpsMapStyle.values.where((s) => s.value == st).firstOrNull;
    } catch (_) {
      // Stockage indisponible (navigation privée…) : valeurs par défaut.
    } finally {
      _loadDone = true;
    }
  }

  /// Mémorise la vue pendant la session (à chaque mouvement de la carte).
  static void rememberCamera(LatLng c, double z) {
    center = c;
    zoom = z;
  }

  /// Enregistre la vue dans le navigateur (fin de déplacement ou de zoom).
  static Future<void> persistCamera() async {
    final c = center;
    final z = zoom;
    if (c == null || z == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(_keyLat, c.latitude);
      await prefs.setDouble(_keyLon, c.longitude);
      await prefs.setDouble(_keyZoom, z);
    } catch (_) {}
  }

  static Future<void> saveStyle(GpsMapStyle s) async {
    style = s;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keyStyle, s.value);
    } catch (_) {}
  }
}

String gpsAttribution(GpsMapStyle style) {
  switch (style) {
    case GpsMapStyle.hybrid:
    case GpsMapStyle.satellite:
      return 'Esri, Maxar, Earthstar Geographics';
    case GpsMapStyle.plan:
      return '© OpenStreetMap';
    case GpsMapStyle.terrain:
      return '© OpenStreetMap, SRTM | © OpenTopoMap';
  }
}

/// Mention des sources de la carte (obligatoire), tronquée sur petit écran.
class GpsMapAttribution extends StatelessWidget {
  const GpsMapAttribution({required this.style, super.key});

  final GpsMapStyle style;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.bottomLeft,
      child: Container(
        margin: const EdgeInsets.all(4),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        constraints: const BoxConstraints(maxWidth: 260),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          gpsAttribution(style),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.white70, fontSize: 9.5),
        ),
      ),
    );
  }
}

/// Bouton rond flottant sur la carte (style verre dépoli sombre).
class GpsMapButton extends StatelessWidget {
  const GpsMapButton({
    required this.icon,
    required this.onPressed,
    super.key,
    this.tooltip,
    this.active = false,
  });

  final IconData icon;
  final VoidCallback onPressed;
  final String? tooltip;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final button = Material(
      color: active ? AppColors.primary : AppColors.surface.withValues(alpha: 0.92),
      shape: const CircleBorder(side: BorderSide(color: AppColors.surfaceBorder)),
      elevation: 4,
      shadowColor: Colors.black54,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onPressed,
        child: SizedBox(
          width: 40,
          height: 40,
          child: Icon(icon, size: 19, color: AppColors.textPrimary),
        ),
      ),
    );
    return tooltip == null ? button : Tooltip(message: tooltip, child: button);
  }
}

/// Sélecteur de fond de carte (menu déroulant).
class GpsMapStyleButton extends StatelessWidget {
  const GpsMapStyleButton({
    required this.style,
    required this.onChanged,
    super.key,
  });

  final GpsMapStyle style;
  final ValueChanged<GpsMapStyle> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return PopupMenuButton<GpsMapStyle>(
      tooltip: l10n.translate('gps.mapStyle.title'),
      color: AppColors.surface,
      onSelected: onChanged,
      position: PopupMenuPosition.under,
      itemBuilder: (_) => [
        for (final s in GpsMapStyle.values)
          PopupMenuItem(
            value: s,
            child: Row(
              children: [
                Icon(s.icon, size: 18, color: s == style ? AppColors.primary : AppColors.textSecondary),
                const SizedBox(width: 10),
                Text(
                  l10n.translate(s.l10nKey),
                  style: TextStyle(
                    color: s == style ? AppColors.primary : AppColors.textPrimary,
                    fontWeight: s == style ? FontWeight.w600 : FontWeight.normal,
                  ),
                ),
              ],
            ),
          ),
      ],
      child: IgnorePointer(
        child: GpsMapButton(icon: Iconsax.layer, onPressed: () {}),
      ),
    );
  }
}
