import { MonitorCar } from "../whatsgps/types";

/**
 * Association balise WhatsGPS ↔ camion My LSC.
 *
 * Formes de `machineName` / `carNO` observées :
 *   - `514 BL-3578-02`   → n° interne `514`, plaque `BL-3578-02` (compte SOGELA)
 *   - `*AT068* AV 2505`  → n° interne `AT068`, plaque `AV 2505`
 * On génère toutes les formes candidates normalisées (majuscules, sans espaces ni
 * tirets) et on les compare à `immatriculation` puis à `numeroInterneFlotte`.
 */

export interface TruckRef {
  id: string;
  immatriculation: string;
  numeroInterneFlotte: string;
  identifiantGPS?: string | null;
  fleetId?: string | null;
}

export function normalize(value?: string | null): string {
  return (value ?? "").toUpperCase().replace(/[^A-Z0-9]/g, "");
}

/**
 * Formes candidates normalisées d'une balise :
 *  - `plates` : texte complet, texte sans le 1er mot, sans les segments *…* ;
 *  - `internal` : segments *…* et 1er mot (jamais un mot quelconque comme « 02 »).
 */
export function deviceKeys(car: MonitorCar): { plates: string[]; internal: string[] } {
  const plates = new Set<string>();
  const internal = new Set<string>();
  for (const raw of [car.machineName, car.carNO]) {
    const text = (raw ?? "").trim();
    if (!text) continue;
    for (const m of text.matchAll(/\*([^*]+)\*/g)) internal.add(normalize(m[1]));
    const withoutStars = text.replace(/\*[^*]+\*/g, " ").trim();
    const words = withoutStars.split(/\s+/).filter(Boolean);
    if (!text.includes("*")) plates.add(normalize(text));
    plates.add(normalize(withoutStars));
    if (words.length > 1) {
      // « 514 BL-3578-02 » : le 1er mot est le n° interne (sauf forme *AT068* déjà traitée)
      if (!text.includes("*")) internal.add(normalize(words[0]));
      plates.add(normalize(words.slice(1).join(" ")));
    }
  }
  plates.delete("");
  internal.delete("");
  return { plates: [...plates], internal: [...internal] };
}

export class TruckMatcher {
  private readonly byGpsId = new Map<string, TruckRef>();
  private readonly byPlate = new Map<string, TruckRef[]>();
  private readonly byInternal = new Map<string, TruckRef[]>();

  constructor(trucks: TruckRef[]) {
    for (const t of trucks) {
      if (t.identifiantGPS) this.byGpsId.set(String(t.identifiantGPS), t);
      push(this.byPlate, normalize(t.immatriculation), t);
      push(this.byInternal, normalize(t.numeroInterneFlotte), t);
    }
  }

  /**
   * Camion déjà associé (identifiantGPS = carId) ou, à défaut, unique candidat
   * par plaque puis par n° interne. Un candidat déjà lié à une autre balise est
   * ignoré ; plusieurs candidats = ambigu, laissé à l'association manuelle (G.2.2).
   */
  match(car: MonitorCar): { truck: TruckRef; source: "linked" | "auto" } | null {
    const linked = this.byGpsId.get(String(car.carId));
    if (linked) return { truck: linked, source: "linked" };

    const keys = deviceKeys(car);
    for (const [index, values] of [[this.byPlate, keys.plates], [this.byInternal, keys.internal]] as const) {
      const candidates = new Map<string, TruckRef>();
      for (const k of values) {
        for (const t of index.get(k) ?? []) {
          if (!t.identifiantGPS) candidates.set(t.id, t);
        }
      }
      if (candidates.size === 1) return { truck: [...candidates.values()][0], source: "auto" };
      if (candidates.size > 1) return null;
    }
    return null;
  }

  /** À appeler après une association automatique pour ne pas réutiliser le camion. */
  markLinked(truck: TruckRef, carId: string): void {
    truck.identifiantGPS = carId;
    this.byGpsId.set(carId, truck);
  }
}

function push(map: Map<string, TruckRef[]>, key: string, t: TruckRef) {
  if (!key) return;
  const list = map.get(key) ?? [];
  list.push(t);
  map.set(key, list);
}
