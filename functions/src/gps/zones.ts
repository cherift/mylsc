import { haversineKm, toNumber } from "./status";

/**
 * Zones géographiques (géoclôtures) — G.8.
 *
 * Deux sources dans `gps_zones` :
 *  - `mylsc` : zones dessinées dans l'app (cercle ou polygone), modifiables ;
 *  - `whatsgps` : zones du portail, importées en lecture seule (`wg_{carFenceId}`).
 * Les entrées/sorties sont calculées ici à chaque nouveau point GPS, pour les deux sources.
 */

export type ZoneShape = "circle" | "polygon";
/** Valeurs de l'enum Dart `GpsZoneType`. */
export type ZoneType = "mine" | "stockage" | "port" | "authorized" | "forbidden" | "other";

export interface LatLon {
  lat: number;
  lon: number;
}

export interface Zone {
  id: string;
  name: string;
  type: ZoneType;
  shape: ZoneShape;
  center: LatLon | null;
  radiusM: number | null;
  points: LatLon[];
  alertOnEnter: boolean;
  alertOnExit: boolean;
  /** Vide : tous les camions. */
  fleetIds: string[];
  source: "mylsc" | "whatsgps";
}

/**
 * Une sortie n'est retenue qu'au-delà de cette distance du bord : la précision GPS
 * (±15 m) ferait sinon « clignoter » un camion garé en limite de zone.
 */
export const EXIT_MARGIN_M = 40;

const ZONE_TYPES = new Set<ZoneType>(["mine", "stockage", "port", "authorized", "forbidden", "other"]);

/** Document `gps_zones` → zone évaluable ; null si inactive ou géométrie invalide. */
export function zoneFromDoc(id: string, d: Record<string, unknown>): Zone | null {
  if (d.isActive === false) return null;
  const shape = d.shape === "circle" || d.shape === "polygon" ? d.shape : null;
  if (!shape) return null;
  const center = toLatLon(d.center);
  const radiusM = toNumber(d.radiusM);
  const points = Array.isArray(d.points) ? d.points.map(toLatLon).filter((p): p is LatLon => p !== null) : [];
  if (shape === "circle" && (!center || radiusM === null || radiusM <= 0)) return null;
  if (shape === "polygon" && points.length < 3) return null;
  return {
    id,
    name: typeof d.name === "string" && d.name ? d.name : id,
    type: ZONE_TYPES.has(d.type as ZoneType) ? (d.type as ZoneType) : "other",
    shape,
    center,
    radiusM,
    points,
    alertOnEnter: d.alertOnEnter === true,
    alertOnExit: d.alertOnExit === true,
    fleetIds: Array.isArray(d.fleetIds) ? d.fleetIds.filter((x): x is string => typeof x === "string") : [],
    source: d.source === "whatsgps" ? "whatsgps" : "mylsc",
  };
}

function toLatLon(v: unknown): LatLon | null {
  if (!v || typeof v !== "object") return null;
  const o = v as Record<string, unknown>;
  const lat = toNumber(o.lat);
  const lon = toNumber(o.lon ?? o.lng);
  if (lat === null || lon === null || Math.abs(lat) > 90 || Math.abs(lon) > 180) return null;
  return { lat, lon };
}

/** La zone s'applique-t-elle à ce camion (restriction par flotte) ? */
export function appliesTo(zone: Zone, fleetId: string | null | undefined): boolean {
  return zone.fleetIds.length === 0 || (!!fleetId && zone.fleetIds.includes(fleetId));
}

export function containsPoint(zone: Zone, p: LatLon): boolean {
  if (zone.shape === "circle") {
    return haversineKm(zone.center!.lat, zone.center!.lon, p.lat, p.lon) * 1000 <= zone.radiusM!;
  }
  // Lancer de rayon (lon = x, lat = y) : suffisant à l'échelle d'un site.
  let inside = false;
  const pts = zone.points;
  for (let i = 0, j = pts.length - 1; i < pts.length; j = i++) {
    const a = pts[i];
    const b = pts[j];
    if (a.lat > p.lat !== b.lat > p.lat && p.lon < ((b.lon - a.lon) * (p.lat - a.lat)) / (b.lat - a.lat) + a.lon) {
      inside = !inside;
    }
  }
  return inside;
}

/** Distance (m) entre un point extérieur et le bord de la zone ; 0 à l'intérieur. */
export function distanceOutsideM(zone: Zone, p: LatLon): number {
  if (containsPoint(zone, p)) return 0;
  if (zone.shape === "circle") {
    return haversineKm(zone.center!.lat, zone.center!.lon, p.lat, p.lon) * 1000 - zone.radiusM!;
  }
  // Projection équirectangulaire locale centrée sur le point (erreur négligeable < 50 km).
  const mPerDegLat = 111_320;
  const mPerDegLon = 111_320 * Math.cos((p.lat * Math.PI) / 180);
  const xy = (q: LatLon) => ({ x: (q.lon - p.lon) * mPerDegLon, y: (q.lat - p.lat) * mPerDegLat });
  let best = Infinity;
  const pts = zone.points;
  for (let i = 0; i < pts.length; i++) {
    const a = xy(pts[i]);
    const b = xy(pts[(i + 1) % pts.length]);
    const dx = b.x - a.x;
    const dy = b.y - a.y;
    const len2 = dx * dx + dy * dy;
    const t = len2 === 0 ? 0 : Math.max(0, Math.min(1, -(a.x * dx + a.y * dy) / len2));
    best = Math.min(best, Math.hypot(a.x + t * dx, a.y + t * dy));
  }
  return best;
}

/** Appartenance avec hystérésis : un camion déjà dedans n'en sort qu'au-delà de la marge. */
export function isInside(zone: Zone, p: LatLon, wasInside: boolean): boolean {
  if (containsPoint(zone, p)) return true;
  return wasInside && distanceOutsideM(zone, p) <= EXIT_MARGIN_M;
}

// -----------------------------------------------------------------------------
// Import des zones WhatsGPS
// -----------------------------------------------------------------------------

/**
 * Liste de points WhatsGPS → coordonnées. Formats acceptés : `a,b;a,b`, `a,b|a,b`,
 * `a b,a b`, JSON `[[a,b]]` ou `[{lat,lng}]`. L'ordre lat/lon n'est pas documenté :
 * une valeur hors de ±90 désigne la longitude ; sinon on retient l'ordre qui place
 * la zone le plus près de [reference] (position moyenne de la flotte).
 */
export function parseFencePoints(text: string | undefined, reference?: LatLon): LatLon[] {
  if (!text || !text.trim()) return [];
  const raw = text.trim();

  if (raw.startsWith("[")) {
    try {
      const parsed = JSON.parse(raw) as unknown[];
      const objs = parsed.map(toLatLon).filter((p): p is LatLon => p !== null);
      if (objs.length === parsed.length && objs.length > 0) return objs;
      const pairs = parsed
        .filter((x): x is unknown[] => Array.isArray(x) && x.length >= 2)
        .map((x) => [toNumber(x[0]), toNumber(x[1])] as const)
        .filter((x): x is readonly [number, number] => x[0] !== null && x[1] !== null);
      return orient(pairs, reference);
    } catch {
      // pas du JSON : format texte ci-dessous
    }
  }

  const sep = /[;|]/.test(raw) ? /[;|]/ : /\s+/;
  const pairs = raw
    .split(sep)
    .map((part) => part.trim().split(/[,\s]+/).map(Number))
    .filter((xy) => xy.length >= 2 && Number.isFinite(xy[0]) && Number.isFinite(xy[1]))
    .map((xy) => [xy[0], xy[1]] as const);
  return orient(pairs, reference);
}

function orient(pairs: readonly (readonly [number, number])[], reference?: LatLon): LatLon[] {
  if (pairs.length === 0) return [];
  const latFirst = pairs.map(([a, b]) => ({ lat: a, lon: b }));
  const lonFirst = pairs.map(([a, b]) => ({ lat: b, lon: a }));
  const valid = (pts: LatLon[]) => pts.every((p) => Math.abs(p.lat) <= 90 && Math.abs(p.lon) <= 180);
  if (!valid(latFirst)) return valid(lonFirst) ? lonFirst : [];
  if (!valid(lonFirst) || !reference) return latFirst;
  const dist = (pts: LatLon[]) => haversineKm(pts[0].lat, pts[0].lon, reference.lat, reference.lon);
  return dist(lonFirst) < dist(latFirst) ? lonFirst : latFirst;
}
