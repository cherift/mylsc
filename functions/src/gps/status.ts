import { MonitorCar } from "../whatsgps/types";

/**
 * Statut affiché dans l'app (calculé ici pour que tous les clients aient le même).
 * Les valeurs sont celles de l'enum Dart `GpsVehicleStatus` (lib/features/gps).
 */
export type GpsVehicleStatus =
  | "enMouvement"
  | "ralenti"
  | "arrete"
  | "inactif"
  | "horsLigne"
  | "aucuneDonnee";

/** Immobile depuis plus longtemps que ce seuil : "inactif" plutôt que "arrêté". */
export const INACTIVE_AFTER_MS = 24 * 3600_000;
/** Sans communication depuis plus longtemps que ce seuil : "hors ligne". */
export const OFFLINE_AFTER_MS = 30 * 60_000;

export function computeStatus(car: MonitorCar, now = Date.now()): GpsVehicleStatus {
  const s = car.carStatus;
  if (car.active === 0) return "inactif";
  if (!s || !isValidPosition(s.lat, s.lon) || !s.pointTime) return "aucuneDonnee";

  const lastContact = s.heartTime ?? s.pointTime;
  if (s.online === 0 || now - lastContact > OFFLINE_AFTER_MS) return "horsLigne";

  const stoppedFor = now - (s.staticTime ?? s.pointTime);
  switch (s.runStatus) {
    case 2:
    case 3:
      return "enMouvement";
    case 4:
      return "ralenti";
    case 1:
      // Arrêt : on suit le portail (runStatus), même si le contact est mis
      return stoppedFor > INACTIVE_AFTER_MS ? "inactif" : "arrete";
    case 0:
      return "aucuneDonnee";
    default:
      // runStatus absent : déduction à partir de la vitesse et du contact
      if ((s.speed ?? 0) > 3) return "enMouvement";
      if (s.accStatus === 1) return "ralenti";
      return stoppedFor > INACTIVE_AFTER_MS ? "inactif" : "arrete";
  }
}

/**
 * Tension d'alimentation en volts. `exData.v` est en millivolts sur les balises
 * SOGELA (ex. `v=26740` = 26,74 V, circuit 24 V) ; une petite valeur est déjà en volts.
 */
export function voltageFromExData(ex: Record<string, string>): number | null {
  const v = toNumber(ex.v);
  if (v === null) return null;
  return v > 100 ? Math.round(v / 10) / 100 : v;
}

export function isValidPosition(lat?: number, lon?: number): lat is number {
  return typeof lat === "number" && typeof lon === "number" && !(lat === 0 && lon === 0) &&
    Math.abs(lat) <= 90 && Math.abs(lon) <= 180;
}

/** `power=100;v=12.7;t=9` → { power: "100", v: "12.7", t: "9" } */
export function parseExData(text?: string): Record<string, string> {
  const out: Record<string, string> = {};
  for (const part of (text ?? "").split(";")) {
    const i = part.indexOf("=");
    if (i > 0) out[part.slice(0, i).trim()] = part.slice(i + 1).trim();
  }
  return out;
}

export function toNumber(v: unknown): number | null {
  const n = typeof v === "number" ? v : typeof v === "string" && v.trim() !== "" ? Number(v) : NaN;
  return Number.isFinite(n) ? n : null;
}

/** Clé de jour UTC (Guinée = UTC+0) : `20261130`. */
export function dayKey(epochMs: number): string {
  return new Date(epochMs).toISOString().slice(0, 10).replace(/-/g, "");
}

/** Distance à vol d'oiseau entre deux points WGS-84, en km. */
export function haversineKm(lat1: number, lon1: number, lat2: number, lon2: number): number {
  const r = 6371;
  const rad = Math.PI / 180;
  const dLat = (lat2 - lat1) * rad;
  const dLon = (lon2 - lon1) * rad;
  const a = Math.sin(dLat / 2) ** 2 + Math.cos(lat1 * rad) * Math.cos(lat2 * rad) * Math.sin(dLon / 2) ** 2;
  return 2 * r * Math.asin(Math.sqrt(a));
}
