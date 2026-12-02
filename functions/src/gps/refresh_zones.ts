import { Timestamp, getFirestore } from "firebase-admin/firestore";
import { CallableRequest, HttpsError } from "firebase-functions/v2/https";
import { COL } from "../config";
import { ROLE_ALIASES } from "./mark_read";
import { runTracked } from "./sync_health";
import { syncZonesOnce } from "./sync_zones";

/** Rôles qui gèrent les zones (mêmes que la règle `gps_zones`). */
const ZONE_MANAGERS = new Set(["direction", "superviseurGeneral", "responsableOperations"]);
/** Un import coûte 1 appel du quota : au plus un toutes les 2 minutes. */
const MIN_INTERVAL_MS = 2 * 60_000;

/** Importe tout de suite les zones du portail WhatsGPS. */
export async function refreshGpsZones(req: CallableRequest<unknown>) {
  const uid = req.auth?.uid;
  if (!uid) throw new HttpsError("unauthenticated", "Connexion requise");

  const db = getFirestore();
  const user = await db.collection("users").doc(uid).get();
  const rawRole = (user.get("role") as string | undefined) ?? "";
  const role = ROLE_ALIASES[rawRole] ?? rawRole;
  if (!user.exists || user.get("isActive") === false || !ZONE_MANAGERS.has(role)) {
    throw new HttpsError("permission-denied", "Gestion des zones non autorisée");
  }

  const state = await db.collection(COL.config).doc("sync_zones").get();
  const last = (state.get("lastImportAt") as Timestamp | undefined)?.toMillis() ?? 0;
  if (Date.now() - last < MIN_INTERVAL_MS) return { skipped: true };

  try {
    await runTracked("zones", syncZonesOnce);
  } catch (err) {
    throw new HttpsError("unavailable", `Import des zones WhatsGPS impossible : ${(err as Error).message}`);
  }
  const after = await db.collection(COL.config).doc("sync_zones").get();
  return { skipped: false, stats: after.get("lastStats") ?? {} };
}
