/**
 * Codes d'alarme WhatsGPS (annexe « Vehicle alarm type definition » de la
 * documentation WhatsGPS API). Le portail en connaît davantage (0 à 143) :
 * les codes inconnus restent affichés sous la forme « Alarme n ».
 * La traduction FR/EN/ZH se fait côté app à partir de `category`.
 */

export type GpsAlertCategory =
  | "overspeed"
  | "geofenceIn"
  | "geofenceOut"
  | "powerCut"
  | "tamper"
  | "lowBattery"
  | "offline"
  | "fatigue"
  | "fuel"
  | "ignition"
  | "sos"
  | "movement"
  | "collision"
  | "other";

const CATEGORIES: Record<number, GpsAlertCategory> = {
  1: "movement", // vibration
  2: "powerCut", // coupure d'alimentation
  3: "lowBattery",
  4: "sos",
  5: "overspeed",
  6: "geofenceIn", // clôture (plateforme)
  7: "movement", // déplacement
  8: "lowBattery",
  9: "geofenceOut", // sortie de zone (terminal)
  10: "tamper", // débranchement
  13: "tamper", // anti-démontage
  15: "tamper", // brouillage du signal
  16: "tamper", // fausse station de base
  19: "geofenceIn", // clôture (terminal)
  21: "fatigue",
  25: "offline", // terminal hors ligne
  27: "geofenceIn",
  28: "geofenceIn",
  29: "geofenceOut",
  30: "fuel",
  31: "ignition", // contact mis
  32: "ignition", // contact coupé
  116: "overspeed", // survitesse dans une zone
  120: "geofenceIn", // arrivée
  121: "geofenceOut", // départ
  122: "fuel", // carburant bas
  123: "collision",
  124: "collision",
  125: "fuel", // vol carburant réservoir auxiliaire
  127: "fuel",
  119: "collision", // basculement
};

const LABELS_FR: Record<number, string> = {
  1: "Vibration",
  2: "Coupure d'alimentation",
  3: "Batterie faible",
  4: "SOS",
  5: "Excès de vitesse",
  6: "Clôture électronique",
  7: "Déplacement",
  8: "Batterie faible",
  9: "Sortie de zone",
  10: "Débranchement de la balise",
  13: "Anti-démontage",
  15: "Brouillage du signal",
  16: "Fausse station de base",
  19: "Clôture électronique (balise)",
  20: "Porte ouverte",
  21: "Conduite fatigante",
  25: "Balise hors ligne",
  28: "Entrée dans une clôture",
  29: "Sortie d'une clôture",
  30: "Vol de carburant (réservoir principal)",
  31: "Contact mis",
  32: "Contact coupé",
  114: "Alarme 114 (zone / itinéraire)",
  116: "Survitesse dans une zone",
  119: "Basculement",
  120: "Arrivée dans une zone",
  121: "Départ d'une zone",
  122: "Carburant bas",
  123: "Choc léger",
  124: "Choc moyen",
  125: "Vol de carburant (réservoir auxiliaire)",
  127: "Vol de carburant (réservoir auxiliaire)",
  141: "Changement de voie brusque",
  142: "Début de trajet",
};

export function alarmCategory(type?: number): GpsAlertCategory {
  return (type !== undefined && CATEGORIES[type]) || "other";
}

export function alarmLabel(type?: number): string {
  return (type !== undefined && LABELS_FR[type]) || `Alarme ${type ?? "?"}`;
}

/** Catégories qui méritent d'être signalées en priorité (badge rouge). */
export const CRITICAL_CATEGORIES: ReadonlySet<GpsAlertCategory> = new Set([
  "sos",
  "powerCut",
  "tamper",
  "overspeed",
  "geofenceOut",
  "fuel",
  "collision",
]);
