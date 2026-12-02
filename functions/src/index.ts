/**
 * Cloud Functions My LSC — module GPS (Itération 7, G.1).
 *
 * Secrets requis (une fois) :
 *   firebase functions:secrets:set WHATSGPS_USER
 *   firebase functions:secrets:set WHATSGPS_PASSWORD
 *   firebase functions:secrets:set WHATSGPS_OPENAPI_KEY
 *   firebase functions:secrets:set WHATSGPS_OPENAPI_SECRET
 *
 * Budget OpenAPI (5 000 appels/jour, 1/s) : positions 1 440 +
 * inventaire 48 + alarmes 288 + kilométrage nocturne ≈ 110 + zones 4 → ≈ 1 890/jour, le reste pour l'historique.
 */

import { initializeApp } from "firebase-admin/app";
import { setGlobalOptions } from "firebase-functions/v2";
import { onCall } from "firebase-functions/v2/https";
import { onSchedule } from "firebase-functions/v2/scheduler";
import { REGION, TIME_ZONE, WHATSGPS_SECRETS } from "./config";
import { markGpsAlertsRead as markGpsAlertsReadHandler } from "./gps/mark_read";
import { syncAlarmsOnce } from "./gps/sync_alarms";
import { runTracked } from "./gps/sync_health";
import { syncMileageOnce } from "./gps/sync_mileage";
import { syncPositionsOnce } from "./gps/sync_positions";
import { refreshGpsZones as refreshGpsZonesHandler } from "./gps/refresh_zones";
import { syncZonesOnce } from "./gps/sync_zones";

initializeApp();
setGlobalOptions({ region: REGION });

const scheduled = { timeZone: TIME_ZONE, secrets: WHATSGPS_SECRETS, retryCount: 0, maxInstances: 1 };

/** Positions de toute la flotte + points d'historique, chaque minute. */
export const syncGpsPositions = onSchedule(
  { ...scheduled, schedule: "every 1 minutes", timeoutSeconds: 55, memory: "512MiB" },
  () => runTracked("positions", syncPositionsOnce),
);

/** Alarmes WhatsGPS → gps_alerts, toutes les 5 minutes. */
export const syncGpsAlarms = onSchedule(
  { ...scheduled, schedule: "every 5 minutes", timeoutSeconds: 120 },
  () => runTracked("alarms", syncAlarmsOnce),
);

/** Km total + statistiques de la veille, chaque nuit à 02:00 (heure de Conakry). */
export const syncGpsMileage = onSchedule(
  { ...scheduled, schedule: "0 2 * * *", timeoutSeconds: 540 },
  () => runTracked("mileage", () => syncMileageOnce()),
);

/** Marque des alertes GPS comme lues (contrôle du rôle et de la flotte). */
export const markGpsAlertsRead = onCall({ maxInstances: 5 }, markGpsAlertsReadHandler);

/** Zones du portail WhatsGPS → gps_zones (lecture seule), toutes les 6 heures. */
export const syncGpsZones = onSchedule(
  { ...scheduled, schedule: "0 */6 * * *", timeoutSeconds: 60 },
  () => runTracked("zones", syncZonesOnce),
);

/** Import immédiat des zones WhatsGPS (bouton « Actualiser » de l'écran Zones). */
export const refreshGpsZones = onCall({ maxInstances: 1, secrets: WHATSGPS_SECRETS, timeoutSeconds: 60 }, refreshGpsZonesHandler);
