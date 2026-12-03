import { DocumentData, Firestore, QueryDocumentSnapshot, Timestamp } from "firebase-admin/firestore";
import { logger } from "firebase-functions/v2";
import { COL } from "../config";
import { dayKey } from "./status";

/**
 * Durée des alertes, calculée sans appel WhatsGPS (les alarmes WhatsGPS sont
 * des événements ponctuels, sans fin) :
 *  - excès de vitesse : épisode continu de nos points `gps_tracks` au-dessus de
 *    la limite (`remark` WhatsGPS, ex. « 50 »), autour de l'heure de l'alerte ;
 *  - entrée / sortie de zone (`zn_*`) : durée du passage `gps_zone_visits`.
 * Autres alertes (coupure, SOS, choc…) : pas de durée (`durationStatus: "none"`).
 *
 * Champs écrits sur `gps_alerts` : `durationStatus` (pending | done | none),
 * `durationSec`, `episodeStart`, `episodeEnd`, `episodeMaxSpeed`.
 */

/** Deux points plus espacés ne font pas partie du même épisode (balise muette). */
export const MAX_GAP_MS = 3 * 60_000;
/** Un épisode encore en cours est réévalué ; abandon au-delà de 2 jours. */
const GIVE_UP_MS = 2 * 24 * 3600_000;
/** Rattrapage des alertes antérieures à ce calcul (fenêtre des rapports). */
const BACKFILL_WINDOW_MS = 35 * 24 * 3600_000;
const PER_RUN = 300;
/** Version du calcul : les alertes calculées avec une version antérieure sont recalculées. */
export const DURATION_VERSION = 2;

export type DurationStatus = "pending" | "done" | "none";

export interface TrackPt {
  t: number;
  s: number;
}

export interface Episode {
  status: DurationStatus;
  start?: number;
  end?: number;
  maxSpeed?: number;
}

/** Catégories dont la durée peut être calculée. */
export function hasDuration(category: unknown, id: string): boolean {
  if (category === "overspeed") return true;
  return (category === "geofenceIn" || category === "geofenceOut") && id.startsWith("zn_");
}

/** Vitesse limite d'un excès de vitesse : `remark` WhatsGPS (« 50 », « 50km/h »). */
export function parseSpeedLimit(remark: unknown): number | null {
  if (typeof remark !== "string" && typeof remark !== "number") return null;
  const m = String(remark).match(/\d+(?:[.,]\d+)?/);
  if (!m) return null;
  const v = Number(m[0].replace(",", "."));
  return v >= 5 && v <= 200 ? v : null;
}

/**
 * Instant où la vitesse franchit [limit] entre deux points (interpolation
 * linéaire) : les points sont espacés d'environ une minute, l'interpolation
 * donne une durée à la seconde près au lieu de « < 1 min ».
 */
export function crossingTime(a: TrackPt, b: TrackPt, limit: number): number {
  if (a.s === b.s) return a.t;
  const f = Math.min(1, Math.max(0, (limit - a.s) / (b.s - a.s)));
  return Math.round(a.t + f * (b.t - a.t));
}

/**
 * Épisode d'excès de vitesse contenant l'alerte : point le plus proche de
 * l'heure de l'alerte (±3 min) au-dessus de la limite, étendu tant que les
 * points voisins restent au-dessus ; début et fin estimés au franchissement
 * de la limite avec les points voisins. `pending` si l'épisode peut encore durer.
 */
export function overspeedEpisode(points: TrackPt[], alertMs: number, limit: number, now: number): Episode {
  const pts = [...points].sort((a, b) => a.t - b.t);
  let best = -1;
  for (let i = 0; i < pts.length; i++) {
    const p = pts[i];
    if (p.s <= limit || Math.abs(p.t - alertMs) > MAX_GAP_MS) continue;
    if (best < 0 || Math.abs(p.t - alertMs) < Math.abs(pts[best].t - alertMs)) best = i;
  }
  if (best < 0) {
    // Points de l'alerte pas encore écrits : on réessaie au prochain passage.
    const last = pts.length ? pts[pts.length - 1].t : 0;
    return last < alertMs + MAX_GAP_MS && now - alertMs < GIVE_UP_MS ? { status: "pending" } : { status: "none" };
  }
  let lo = best;
  let hi = best;
  while (lo > 0 && pts[lo - 1].s > limit && pts[lo].t - pts[lo - 1].t <= MAX_GAP_MS) lo--;
  while (hi < pts.length - 1 && pts[hi + 1].s > limit && pts[hi + 1].t - pts[hi].t <= MAX_GAP_MS) hi++;

  const stillRunning = hi === pts.length - 1 && now - pts[hi].t < MAX_GAP_MS;
  const before = lo > 0 && pts[lo].t - pts[lo - 1].t <= MAX_GAP_MS ? pts[lo - 1] : null;
  const after = hi < pts.length - 1 && pts[hi + 1].t - pts[hi].t <= MAX_GAP_MS ? pts[hi + 1] : null;
  const start = before ? crossingTime(before, pts[lo], limit) : pts[lo].t;
  const end = after ? crossingTime(pts[hi], after, limit) : pts[hi].t;
  let maxSpeed = 0;
  for (let i = lo; i <= hi; i++) maxSpeed = Math.max(maxSpeed, pts[i].s);
  return { status: stillRunning ? "pending" : "done", start, end, maxSpeed };
}

/** Durée du passage en zone d'une alerte `zn_{visitId}_in|out`. */
export function zoneEpisode(visit: DocumentData | undefined, now: number, alertMs: number): Episode {
  if (!visit) return { status: now - alertMs < GIVE_UP_MS ? "pending" : "none" };
  const enter = (visit.enterTime as Timestamp | undefined)?.toMillis();
  const exit = (visit.exitTime as Timestamp | null | undefined)?.toMillis();
  if (enter === undefined) return { status: "none" };
  if (exit === undefined || exit === null) return { status: "pending" };
  return { status: "done", start: enter, end: exit };
}

/** `zn_{visitId}_in` → visitId. */
export function visitIdOf(alertId: string): string | null {
  const m = alertId.match(/^zn_(.+)_(in|out)$/);
  return m ? m[1] : null;
}

function patchFor(ep: Episode): Record<string, unknown> {
  if (ep.status !== "done" || ep.start === undefined || ep.end === undefined) {
    return { durationStatus: ep.status, durationSec: null, durationVersion: DURATION_VERSION };
  }
  return {
    durationStatus: "done",
    durationVersion: DURATION_VERSION,
    durationSec: Math.max(0, Math.round((ep.end - ep.start) / 1000)),
    episodeStart: Timestamp.fromMillis(ep.start),
    episodeEnd: Timestamp.fromMillis(ep.end),
    episodeMaxSpeed: ep.maxSpeed ?? null,
  };
}

/**
 * Calcule les durées en attente, puis rattrape les alertes plus anciennes
 * (une page par passage, curseur `gps_config/alert_durations`).
 */
export async function computeAlertDurations(db: Firestore, now = Date.now()): Promise<Record<string, number>> {
  const alerts = db.collection(COL.alerts);
  const pending = await alerts.where("durationStatus", "==", "pending").limit(PER_RUN).get();

  // Curseur par version : un nouveau calcul repasse sur les 35 derniers jours.
  const cursorRef = db.collection(COL.config).doc(`alert_durations_v${DURATION_VERSION}`);
  const cursorSnap = await cursorRef.get();
  const backfillDone = cursorSnap.get("backfillDone") === true;
  let backfill: QueryDocumentSnapshot[] = [];
  if (!backfillDone) {
    const before = (cursorSnap.get("backfillBefore") as Timestamp | undefined) ?? Timestamp.fromMillis(now);
    const page = await alerts
      .where("time", "<", before)
      .where("time", ">=", Timestamp.fromMillis(now - BACKFILL_WINDOW_MS))
      .orderBy("time", "desc")
      .limit(PER_RUN)
      .get();
    backfill = page.docs.filter(
      (d) => d.get("durationVersion") !== DURATION_VERSION && d.get("durationStatus") !== "pending",
    );
    const last = page.docs[page.docs.length - 1];
    await cursorRef.set(
      page.size < PER_RUN
        ? { backfillDone: true, backfillBefore: before }
        : { backfillDone: false, backfillBefore: last.get("time") as Timestamp },
      { merge: true },
    );
  }

  const docs = [...pending.docs, ...backfill];
  if (docs.length === 0) return { pending: 0, done: 0 };

  // Points des jours concernés (lus une seule fois par passage).
  const trackCache = new Map<string, TrackPt[]>();
  const loadTrack = async (carId: string, ms: number): Promise<TrackPt[]> => {
    const days = new Set([dayKey(ms - MAX_GAP_MS * 20), dayKey(ms), dayKey(ms + MAX_GAP_MS * 20)]);
    const out: TrackPt[] = [];
    for (const day of days) {
      const id = `${carId}_${day}`;
      if (!trackCache.has(id)) {
        const snap = await db.collection(COL.tracks).doc(id).get();
        const raw = (snap.get("points") as { t?: unknown; s?: unknown }[] | undefined) ?? [];
        trackCache.set(
          id,
          raw.filter((p) => typeof p.t === "number").map((p) => ({ t: p.t as number, s: Number(p.s ?? 0) || 0 })),
        );
      }
      out.push(...trackCache.get(id)!);
    }
    return out;
  };

  let batch = db.batch();
  let ops = 0;
  const counts: Record<string, number> = { pending: 0, done: 0, none: 0 };
  for (const doc of docs) {
    const a = doc.data();
    const alertMs = (a.time as Timestamp | undefined)?.toMillis();
    let ep: Episode = { status: "none" };
    try {
      if (alertMs === undefined || !hasDuration(a.category, doc.id)) {
        ep = { status: "none" };
      } else if (a.category === "overspeed") {
        const limit = parseSpeedLimit(a.remark);
        ep = limit === null || !a.carId ? { status: "none" } : overspeedEpisode(await loadTrack(String(a.carId), alertMs), alertMs, limit, now);
      } else {
        const visitId = visitIdOf(doc.id);
        const visit = visitId ? await db.collection(COL.zoneVisits).doc(visitId).get() : null;
        ep = zoneEpisode(visit?.data(), now, alertMs);
      }
      if (ep.status === "pending" && alertMs !== undefined && now - alertMs > GIVE_UP_MS) ep = { status: "none" };
    } catch (err) {
      logger.warn("[gps-durations] calcul impossible", { id: doc.id, message: (err as Error).message });
      continue;
    }
    // Inutile de réécrire une alerte toujours en attente.
    if (ep.status === "pending" && a.durationStatus === "pending") {
      counts.pending++;
      continue;
    }
    batch.update(doc.ref, patchFor(ep));
    counts[ep.status]++;
    if (++ops >= 400) {
      await batch.commit();
      batch = db.batch();
      ops = 0;
    }
  }
  if (ops > 0) await batch.commit();
  return counts;
}
