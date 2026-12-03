import { FieldValue, getFirestore } from "firebase-admin/firestore";
import { logger } from "firebase-functions";
import { COL, DAILY_QUOTA, pendingCalls } from "../config";
import { dayKey } from "./status";

/** Nombre d'échecs consécutifs qui déclenche une alerte système (G.1.6). */
export const FAILURES_BEFORE_ALERT = 5;
/** Seuil d'alerte sur le quota journalier (G.0.5). */
export const QUOTA_ALERT_RATIO = 0.8;

/**
 * Exécute une tâche de synchronisation et suit sa santé dans `gps_config/sync_{job}`,
 * puis enregistre les appels WhatsGPS consommés dans `gps_config/quota_{yyyyMMdd}`.
 * Ne stocke aucun jeton ni identifiant : seulement des horodatages, compteurs et messages.
 */
export async function runTracked(job: string, fn: () => Promise<Record<string, unknown> | void>): Promise<void> {
  const db = getFirestore();
  const ref = db.collection(COL.config).doc(`sync_${job}`);
  try {
    const stats = (await fn()) ?? {};
    await ref.set(
      { job, consecutiveFailures: 0, lastSuccessAt: FieldValue.serverTimestamp(), lastStats: stats },
      { merge: true },
    );
  } catch (err) {
    const message = (err as Error).message ?? String(err);
    const kind = (err as { kind?: string }).kind;
    logger.error(`[gps] ${job} a échoué`, { message, kind });
    // `loginRate` (login limité à 1/min) compte comme un échec ordinaire : isolé, il se
    // résout au passage suivant ; répété 5 fois, il signale un jeton refusé en boucle.
    const failures = await db.runTransaction(async (tx) => {
      const snap = await tx.get(ref);
      const n = ((snap.get("consecutiveFailures") as number | undefined) ?? 0) + 1;
      tx.set(ref, { job, consecutiveFailures: n, lastFailureAt: FieldValue.serverTimestamp(), lastError: message }, { merge: true });
      return n;
    });
    // Quota épuisé ou clés refusées : alerte immédiate, inutile d'attendre 5 échecs.
    const immediate = (kind === "quota" || kind === "auth" || kind === "forbidden") && failures === 1;
    if (failures === FAILURES_BEFORE_ALERT || immediate) {
      await systemAlert(`Synchronisation GPS en échec (${job})`, message, job);
    }
    throw err; // pour que l'échec apparaisse aussi dans les journaux Cloud Functions
  } finally {
    await flushQuota().catch((e) => logger.warn("[gps] compteur de quota non enregistré", { message: e.message }));
  }
}

/** Enregistre les appels de l'instance et alerte la direction à 80 % du quota. */
async function flushQuota(): Promise<void> {
  if (pendingCalls.size === 0) return;
  const calls = Object.fromEntries(pendingCalls);
  pendingCalls.clear();
  const total = Object.values(calls).reduce((a, b) => a + b, 0);

  const db = getFirestore();
  const day = dayKey(Date.now());
  const ref = db.collection(COL.config).doc(`quota_${day}`);
  const byEndpoint: Record<string, FieldValue> = {};
  for (const [endpoint, n] of Object.entries(calls)) byEndpoint[endpoint] = FieldValue.increment(n);
  await ref.set({ day, total: FieldValue.increment(total), byEndpoint, updatedAt: FieldValue.serverTimestamp() }, { merge: true });

  const threshold = Math.floor(DAILY_QUOTA * QUOTA_ALERT_RATIO);
  const shouldAlert = await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    if ((snap.get("total") as number) < threshold || snap.get("alerted80") === true) return false;
    tx.update(ref, { alerted80: true });
    return true;
  });
  if (shouldAlert) {
    await systemAlert(
      "Quota WhatsGPS bientôt atteint",
      `Plus de ${threshold} appels sur ${DAILY_QUOTA} aujourd'hui (${day}).`,
      "quota",
    );
  }
}

async function systemAlert(label: string, message: string, job: string): Promise<void> {
  await getFirestore().collection(COL.alerts).add({
    source: "system",
    category: "syncFailure",
    label,
    message,
    job,
    isRead: false,
    critical: true,
    time: FieldValue.serverTimestamp(),
    createdAt: FieldValue.serverTimestamp(),
  });
}
