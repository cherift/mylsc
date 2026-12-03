import { defineSecret } from "firebase-functions/params";
import { WhatsGpsClient } from "./whatsgps/client";

export const REGION = "europe-west1";
export const TIME_ZONE = "Africa/Conakry";

// À définir une fois avec : firebase functions:secrets:set WHATSGPS_USER (etc.)
export const WHATSGPS_USER = defineSecret("WHATSGPS_USER");
export const WHATSGPS_PASSWORD = defineSecret("WHATSGPS_PASSWORD");
/** Clés de l'application OpenAPI délivrées par WhatsGPS (en-têtes X-App-Key / X-Secret-Key). */
export const WHATSGPS_OPENAPI_KEY = defineSecret("WHATSGPS_OPENAPI_KEY");
export const WHATSGPS_OPENAPI_SECRET = defineSecret("WHATSGPS_OPENAPI_SECRET");

export const WHATSGPS_SECRETS = [WHATSGPS_USER, WHATSGPS_PASSWORD, WHATSGPS_OPENAPI_KEY, WHATSGPS_OPENAPI_SECRET];

/** Quota journalier du compte OpenAPI (tous endpoints confondus). */
export const DAILY_QUOTA = 5000;

/** Appels envoyés depuis le dernier enregistrement du compteur, par endpoint. */
export const pendingCalls = new Map<string, number>();

let client: WhatsGpsClient | null = null;
let clientKey = "";

/** Client partagé par l'instance (le jeton reste en mémoire entre deux exécutions). */
export function whatsGps(): WhatsGpsClient {
  const creds = {
    user: WHATSGPS_USER.value(),
    password: WHATSGPS_PASSWORD.value(),
    appKey: WHATSGPS_OPENAPI_KEY.value(),
    secretKey: WHATSGPS_OPENAPI_SECRET.value(),
  };
  const key = JSON.stringify(creds);
  if (!client || key !== clientKey) {
    client = new WhatsGpsClient(creds, (endpoint) => {
      pendingCalls.set(endpoint, (pendingCalls.get(endpoint) ?? 0) + 1);
    });
    clientKey = key;
  }
  return client;
}

/** Collections Firestore du module GPS. */
export const COL = {
  devices: "gps_devices",
  tracks: "gps_tracks",
  daily: "gps_daily",
  alerts: "gps_alerts",
  config: "gps_config",
  zones: "gps_zones",
  zoneVisits: "gps_zone_visits",
} as const;
