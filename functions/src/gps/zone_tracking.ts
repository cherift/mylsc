import { LatLon, Zone, appliesTo, isInside } from "./zones";

/** Passage en cours d'un camion dans une zone (`gps_devices.zoneVisits[]`). */
export interface ZoneVisitRef {
  zoneId: string;
  visitId: string;
  /** entrée, epoch ms */
  since: number;
}

export type ZoneEvent =
  /** Entrée. `initial` : camion déjà dans la zone à sa première évaluation (zone
   *  créée, premier déploiement) : passage ouvert, mais pas d'alerte. */
  | { kind: "enter"; zone: Zone; visitId: string; time: number; initial: boolean }
  | { kind: "exit"; zone: Zone; visitId: string; time: number; since: number }
  /** Zone supprimée, désactivée ou plus applicable au camion : passage clos sans alerte. */
  | { kind: "close"; zoneId: string; visitId: string; time: number; since: number };

export interface ZoneDiffInput {
  carId: string;
  fleetId: string | null;
  zones: Zone[];
  /** null : pas de position exploitable */
  point: LatLon | null;
  pointMs: number;
  /** la balise a envoyé une position plus récente que la dernière connue */
  isNewPoint: boolean;
  prevVisits: ZoneVisitRef[];
  /** zones déjà évaluées pour ce camion */
  prevKnown: string[];
  now: number;
}

/**
 * Compare la position d'un camion aux zones et renvoie les passages à jour et les
 * événements à enregistrer. Fonction pure (testée sans Firestore).
 */
export function diffZones(input: ZoneDiffInput): { visits: ZoneVisitRef[]; known: string[]; events: ZoneEvent[] } {
  const applicable = new Map(input.zones.filter((z) => appliesTo(z, input.fleetId)).map((z) => [z.id, z]));
  const events: ZoneEvent[] = [];
  const current = new Map<string, ZoneVisitRef>();

  for (const v of input.prevVisits) {
    if (applicable.has(v.zoneId)) {
      current.set(v.zoneId, v);
    } else {
      events.push({ kind: "close", zoneId: v.zoneId, visitId: v.visitId, time: input.now, since: v.since });
    }
  }

  // Sans nouvelle position, l'appartenance ne change pas.
  if (!input.isNewPoint || !input.point) {
    return {
      visits: [...current.values()],
      known: input.prevKnown.filter((id) => applicable.has(id)),
      events,
    };
  }

  const known = new Set(input.prevKnown);
  for (const zone of applicable.values()) {
    const prev = current.get(zone.id);
    const inside = isInside(zone, input.point, prev !== undefined);
    if (inside && !prev) {
      const visitId = `${input.carId}_${zone.id}_${input.pointMs}`;
      current.set(zone.id, { zoneId: zone.id, visitId, since: input.pointMs });
      events.push({ kind: "enter", zone, visitId, time: input.pointMs, initial: !known.has(zone.id) });
    } else if (!inside && prev) {
      current.delete(zone.id);
      events.push({ kind: "exit", zone, visitId: prev.visitId, time: input.pointMs, since: prev.since });
    }
  }
  return { visits: [...current.values()], known: [...applicable.keys()], events };
}

/** Alerte critique : entrée en zone interdite, sortie de zone autorisée. */
export function isCriticalZoneEvent(kind: "enter" | "exit", zone: Zone): boolean {
  return (kind === "enter" && zone.type === "forbidden") || (kind === "exit" && zone.type === "authorized");
}
