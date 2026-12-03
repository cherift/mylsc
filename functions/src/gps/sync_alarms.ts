import { FieldValue, Timestamp, getFirestore } from "firebase-admin/firestore";
import { logger } from "firebase-functions/v2";
import { COL, whatsGps } from "../config";
import { WhatsGpsAlarm } from "../whatsgps/types";
import { CRITICAL_CATEGORIES, alarmCategory, alarmLabel } from "./alarm_types";
import { computeAlertDurations, hasDuration } from "./alert_durations";
import { isValidPosition, toNumber } from "./status";

const PAGE_SIZE = 100;
/** 5 pages max par passage (quota : chaque page = 1 appel). */
const MAX_PAGES = 5;
/** Recouvrement avec le passage précédent, pour ne rien perdre aux bornes. */
const OVERLAP_MS = 60 * 60_000;
/** Premier passage : on ne remonte pas plus loin que 24 h. */
const FIRST_RUN_LOOKBACK_MS = 24 * 3600_000;

/** Texte UTC `yyyy-MM-dd HH:mm:ss` (ou `/`) ou epoch ms → epoch ms. */
export function parseAlarmTime(value: unknown): number | null {
  const n = toNumber(value);
  if (n !== null && n > 1e11) return n;
  if (typeof value !== "string" || !value.trim()) return null;
  const iso = value.trim().replace(/\//g, "-").replace(" ", "T");
  const ms = Date.parse(/[zZ]|[+-]\d\d:?\d\d$/.test(iso) ? iso : `${iso}Z`);
  return Number.isFinite(ms) ? ms : null;
}

/**
 * Récupère les alarmes WhatsGPS récentes et crée les nouvelles dans `gps_alerts`.
 * Identifiant de document déterministe (`wg_{alarmId}`) : pas de doublon, et le
 * statut lu/non lu d'une alerte existante n'est jamais écrasé.
 */
export async function syncAlarmsOnce(): Promise<Record<string, number>> {
  const result = await importAlarms();
  // Durée des alertes (excès de vitesse, zones) : lecture Firestore seule, sans
  // quota WhatsGPS ; un échec n'empêche pas l'import des alarmes.
  try {
    const d = await computeAlertDurations(getFirestore());
    return { ...result, durationsDone: d.done ?? 0, durationsPending: d.pending ?? 0 };
  } catch (err) {
    logger.warn("[gps-alarms] durées non calculées", { message: (err as Error).message });
    return result;
  }
}

async function importAlarms(): Promise<Record<string, number>> {
  const db = getFirestore();
  const stateRef = db.collection(COL.config).doc("sync_alarms");
  const state = await stateRef.get();
  const watermark = (state.get("lastAlarmTime") as Timestamp | undefined)?.toMillis() ?? Date.now() - FIRST_RUN_LOOKBACK_MS;
  const since = watermark - OVERLAP_MS;

  const fresh: { alarm: WhatsGpsAlarm; time: number }[] = [];
  for (let page = 1; page <= MAX_PAGES; page++) {
    const alarms = await whatsGps().getAlarms(page, PAGE_SIZE, new Date(since));
    let reachedOld = false;
    for (const alarm of alarms) {
      const time = parseAlarmTime(alarm.alarmTime) ?? parseAlarmTime(alarm.pointTime);
      if (alarm.alarmId === undefined || time === null) continue;
      if (time < since) {
        reachedOld = true;
        continue;
      }
      fresh.push({ alarm, time });
    }
    if (reachedOld || alarms.length < PAGE_SIZE) break;
  }
  if (fresh.length === 0) return { fetched: 0, created: 0 };

  // Camion / flotte de chaque balise, depuis le dernier état synchronisé.
  const devices = await db.collection(COL.devices).get();
  const deviceById = new Map(devices.docs.map((d) => [d.id, d.data()]));

  const refs = fresh.map(({ alarm }) => db.collection(COL.alerts).doc(`wg_${alarm.alarmId}`));
  const existing = new Set<string>();
  for (let i = 0; i < refs.length; i += 300) {
    const snaps = await db.getAll(...refs.slice(i, i + 300));
    for (const s of snaps) if (s.exists) existing.add(s.id);
  }

  let batch = db.batch();
  let ops = 0;
  let created = 0;
  let maxTime = watermark;
  for (let i = 0; i < fresh.length; i++) {
    const { alarm, time } = fresh[i];
    maxTime = Math.max(maxTime, time);
    if (existing.has(refs[i].id)) continue;

    const carId = alarm.carId !== undefined ? String(alarm.carId) : null;
    const device = carId ? deviceById.get(carId) : undefined;
    const category = alarmCategory(alarm.alarmType);
    const lat = alarm.lat ?? alarm.latC;
    const lon = alarm.lon ?? alarm.lonC;

    batch.set(refs[i], {
      source: "whatsgps",
      alarmId: String(alarm.alarmId),
      alarmType: alarm.alarmType ?? null,
      category,
      label: alarmLabel(alarm.alarmType),
      critical: CRITICAL_CATEGORIES.has(category),
      carId,
      deviceName: alarm.machineName ?? device?.name ?? null,
      truckId: device?.truckId ?? null,
      fleetId: device?.fleetId ?? null,
      immatriculation: device?.immatriculation ?? null,
      lat: isValidPosition(lat, lon) ? lat : null,
      lon: isValidPosition(lat, lon) ? lon : null,
      speed: alarm.speed ?? null,
      fenceName: alarm.fenceName || null,
      // Contexte WhatsGPS : vitesse limite pour un excès de vitesse (ex. "50"),
      // nom de zone/itinéraire pour d'autres alarmes (ex. "TRANSPORT TBA,206628")
      remark: alarm.remark || null,
      time: Timestamp.fromMillis(time),
      isRead: false,
      ...(hasDuration(category, refs[i].id) ? { durationStatus: "pending", durationSec: null } : {}),
      createdAt: FieldValue.serverTimestamp(),
    });
    created++;
    if (++ops >= 450) {
      await batch.commit();
      batch = db.batch();
      ops = 0;
    }
  }
  await batch.commit();
  await stateRef.set({ lastAlarmTime: Timestamp.fromMillis(maxTime) }, { merge: true });

  return { fetched: fresh.length, created };
}
