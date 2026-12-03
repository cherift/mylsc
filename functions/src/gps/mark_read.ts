import { FieldValue, getFirestore } from "firebase-admin/firestore";
import { CallableRequest, HttpsError } from "firebase-functions/v2/https";
import { COL } from "../config";

/**
 * Même correspondance que `canonicalize()` dans firestore.rules : en production,
 * `users/{uid}.role` contient soit l'identifiant de l'enum, soit le libellé affiché.
 */
export const ROLE_ALIASES: Record<string, string> = {
  "Superviseur Flotte": "superviseurFlotte",
  "Superviseur Général": "superviseurGeneral",
  "Responsable Opérations": "responsableOperations",
  Direction: "direction",
};

/** Rôles qui ont accès au suivi GPS (Permission.viewGpsTracking + direction). */
const GPS_ROLES = new Set(["direction", "superviseurGeneral", "responsableOperations", "superviseurFlotte"]);

const MAX_IDS = 200;

/**
 * Marque des alertes GPS comme lues. Le superviseur flotte ne peut marquer que
 * les alertes des camions de ses flottes (`fleets/{id}.supervisorId`).
 */
export async function markGpsAlertsRead(req: CallableRequest<{ alertIds?: unknown }>) {
  const uid = req.auth?.uid;
  if (!uid) throw new HttpsError("unauthenticated", "Connexion requise");

  const ids = Array.isArray(req.data?.alertIds) ? req.data.alertIds.filter((x): x is string => typeof x === "string") : [];
  if (ids.length === 0 || ids.length > MAX_IDS) {
    throw new HttpsError("invalid-argument", `alertIds : entre 1 et ${MAX_IDS} identifiants`);
  }

  const db = getFirestore();
  const user = await db.collection("users").doc(uid).get();
  const rawRole = (user.get("role") as string | undefined) ?? "";
  const role = ROLE_ALIASES[rawRole] ?? rawRole;
  if (!user.exists || user.get("isActive") === false || !GPS_ROLES.has(role)) {
    throw new HttpsError("permission-denied", "Accès au suivi GPS non autorisé");
  }

  let allowedFleets: Set<string> | null = null; // null = toutes les flottes
  if (role === "superviseurFlotte") {
    const fleets = await db.collection("fleets").where("supervisorId", "==", uid).get();
    allowedFleets = new Set(fleets.docs.map((d) => d.id));
  }

  const snaps = await db.getAll(...ids.map((id) => db.collection(COL.alerts).doc(id)));
  const batch = db.batch();
  let updated = 0;
  for (const snap of snaps) {
    if (!snap.exists || snap.get("isRead") === true) continue;
    const fleetId = snap.get("fleetId") as string | null;
    if (allowedFleets && (!fleetId || !allowedFleets.has(fleetId))) continue;
    batch.update(snap.ref, { isRead: true, readBy: uid, readAt: FieldValue.serverTimestamp() });
    updated++;
  }
  if (updated > 0) await batch.commit();
  return { updated };
}
