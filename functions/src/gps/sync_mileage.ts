import { FieldValue, getFirestore } from "firebase-admin/firestore";
import { logger } from "firebase-functions";
import { COL, whatsGps } from "../config";
import { WhatsGpsError } from "../whatsgps/client";
import { dayKey, toNumber } from "./status";

/**
 * Passage nocturne (≈ 2 appels par balise activée, ≈ 110/jour) :
 *  - km total (`position/mileageSta.do`) → `gps_devices.totalKm` ;
 *  - statistiques de la veille (`position/mileageStaByDay.do`) → `gps_daily/{carId}_{yyyyMMdd}`
 *    (km, excès de vitesse, arrêts), base des rapports G.7.
 * Les km du jour sont calculés en continu par `syncGpsPositions` à partir de nos points.
 * Un échec sur une balise ne bloque pas les autres ; un quota épuisé arrête le passage.
 */
export async function syncMileageOnce(now = new Date()): Promise<Record<string, number>> {
  const db = getFirestore();
  const devices = (await db.collection(COL.devices).where("activated", "==", true).get()).docs;

  const start = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate() - 1));
  const end = new Date(start.getTime() + 24 * 3600_000 - 1000);
  const day = dayKey(start.getTime());

  let updated = 0;
  let failed = 0;
  for (const doc of devices) {
    try {
      const total = toNumber((await whatsGps().getMileage(doc.id)).totalMileages);
      const stats = (await whatsGps().getMileageByDay(doc.id, start, end))[0];

      const batch = db.batch();
      batch.update(doc.ref, {
        totalKm: total !== null ? Math.round(total / 10) / 100 : null,
        mileageUpdatedAt: FieldValue.serverTimestamp(),
      });
      if (stats) {
        const meters = toNumber(stats.mileage);
        batch.set(db.collection(COL.daily).doc(`${doc.id}_${day}`), {
          carId: doc.id,
          day,
          truckId: doc.get("truckId") ?? null,
          fleetId: doc.get("fleetId") ?? null,
          km: meters !== null ? Math.round(meters / 10) / 100 : null,
          overSpeedCount: toNumber(stats.overSpeedCount),
          overSpeedValue: toNumber(stats.overSpeedValue),
          stopCount: toNumber(stats.stopCount),
          fuelConsumptionSum: toNumber(stats.fuelConsumptionSum),
          updatedAt: FieldValue.serverTimestamp(),
        });
      }
      await batch.commit();
      updated++;
    } catch (err) {
      if (err instanceof WhatsGpsError && (err.kind === "quota" || err.kind === "auth")) throw err;
      failed++;
      logger.warn(`[gps] kilométrage indisponible pour ${doc.id}`, { message: (err as Error).message });
    }
  }
  if (devices.length > 0 && updated === 0) {
    throw new Error(`Kilométrage : aucune balise mise à jour (${failed} échecs)`);
  }
  return { devices: devices.length, updated, failed };
}
