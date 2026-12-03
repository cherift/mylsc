import { FieldValue, getFirestore } from "firebase-admin/firestore";
import { COL, whatsGps } from "../config";
import { WhatsGpsFence } from "../whatsgps/types";
import { isValidPosition, toNumber } from "./status";
import { LatLon, parseFencePoints } from "./zones";

/**
 * Importe les zones du portail WhatsGPS dans `gps_zones/wg_{carFenceId}` (1 appel,
 * toutes les 6 h + bouton « Actualiser »). Seules la géométrie et les informations
 * du portail sont écrasées : le type (mine, port…), les alertes My LSC et la
 * restriction par flotte choisis dans l'app sont conservés.
 * Une zone supprimée du portail est désactivée (pas supprimée : ses passages restent).
 */
export async function syncZonesOnce(): Promise<Record<string, number>> {
  const db = getFirestore();
  const [fences, devices, existingSnap] = await Promise.all([
    whatsGps().getFences(),
    db.collection(COL.devices).get(),
    db.collection(COL.zones).where("source", "==", "whatsgps").get(),
  ]);
  const reference = fleetCentroid(devices.docs.map((d) => d.data()));
  const existing = new Map(existingSnap.docs.map((d) => [d.id, d.data()]));

  const batch = db.batch();
  const seen = new Set<string>();
  let imported = 0;
  let unsupported = 0;
  for (const fence of fences) {
    if (fence.carFenceId === undefined) continue;
    const id = `wg_${fence.carFenceId}`;
    seen.add(id);
    const geometry = fenceGeometry(fence, reference);
    if (!geometry.shape) unsupported++;

    const data: Record<string, unknown> = {
      source: "whatsgps",
      externalId: String(fence.carFenceId),
      name: fence.name?.trim() || `Zone ${fence.carFenceId}`,
      ...geometry,
      // Une zone administrative (type 2) n'a pas de géométrie exploitable.
      supported: geometry.shape !== null,
      whatsGpsType: fence.type ?? null,
      whatsGpsInAlarm: fence.inSwitch === true,
      whatsGpsOutAlarm: fence.outSwitch === true,
      whatsGpsEnabled: fence.isEnable !== 0,
      speedLimitKmh: fence.openFenceSpeedLimit === 1 ? toNumber(fence.fenceLimitSpeed) : null,
      boundCarCount: toNumber(fence.carNum),
      areaName: fence.areaName || null,
      isActive: true,
      syncedAt: FieldValue.serverTimestamp(),
    };
    if (!existing.has(id)) {
      // Les alarmes de zone du portail remontent déjà dans gps_alerts : pas de doublon
      // par défaut. Les passages (temps sur site) sont suivis dans tous les cas.
      Object.assign(data, {
        type: "other",
        alertOnEnter: false,
        alertOnExit: false,
        fleetIds: [],
        createdAt: FieldValue.serverTimestamp(),
      });
    }
    batch.set(db.collection(COL.zones).doc(id), data, { merge: true });
    imported++;
  }

  let removed = 0;
  for (const [id, data] of existing) {
    if (seen.has(id) || data.isActive === false) continue;
    batch.update(db.collection(COL.zones).doc(id), {
      isActive: false,
      removedAt: FieldValue.serverTimestamp(),
    });
    removed++;
  }
  await batch.commit();
  await db.collection(COL.config).doc("sync_zones").set({ lastImportAt: FieldValue.serverTimestamp() }, { merge: true });
  return { fences: fences.length, imported, unsupported, removed };
}

/** Géométrie d'une zone WhatsGPS (points WGS-84 d'origine de préférence). */
export function fenceGeometry(fence: WhatsGpsFence, reference?: LatLon) {
  const points = parseFencePoints(fence.sourcePoints || fence.points, reference);
  const radius = toNumber(fence.radius);
  if (fence.type === 0 && points.length >= 1 && radius !== null && radius > 0) {
    return { shape: "circle" as const, center: points[0], radiusM: radius, points: [] as LatLon[] };
  }
  if (fence.type === 1 && points.length >= 3) {
    return { shape: "polygon" as const, center: null, radiusM: null, points };
  }
  return { shape: null, center: null, radiusM: null, points: [] as LatLon[] };
}

/** Position moyenne des balises : sert à lever l'ambiguïté lat/lon des points. */
function fleetCentroid(devices: Record<string, unknown>[]): LatLon | undefined {
  let lat = 0;
  let lon = 0;
  let n = 0;
  for (const d of devices) {
    const a = d.lat as number | undefined;
    const b = d.lon as number | undefined;
    if (isValidPosition(a, b)) {
      lat += a;
      lon += b!;
      n++;
    }
  }
  return n > 0 ? { lat: lat / n, lon: lon / n } : undefined;
}
