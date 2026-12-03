/**
 * Tests du statut des camions (ralenti limité, « depuis » d'un camion immobile) :
 *   cd functions && npm test
 */
import assert from "assert";
import * as st from "../src/gps/status";
import { MonitorCar } from "../src/whatsgps/types";

const now = Date.UTC(2026, 11, 2, 12, 0, 0);
const min = 60_000;
const car = (s: Partial<NonNullable<MonitorCar["carStatus"]>>): MonitorCar => ({
  carId: "1",
  active: 1,
  carStatus: { lat: 10.8, lon: -14.2, online: 1, pointTime: now - min, heartTime: now - min, ...s },
});

// Contact mis à l'arrêt : ralenti 10 min au plus, puis arrêté
const idle = car({ runStatus: 4, accStatus: 1, staticTime: now - 3 * min });
assert.strictEqual(st.computeStatus(idle, now, st.computeStoppedSince(idle, null, now)), "ralenti");
const parkedOn = car({ runStatus: 4, accStatus: 1, staticTime: now - 3 * 3600_000 });
assert.strictEqual(st.computeStatus(parkedOn, now, st.computeStoppedSince(parkedOn, null, now)), "arrete");
// Sans staticTime : l'heure d'arrêt gardée au passage précédent fait foi
const noStatic = car({ runStatus: 4, accStatus: 1 });
assert.strictEqual(st.computeStoppedSince(noStatic, now - 2 * 3600_000, now), now - 2 * 3600_000);
assert.strictEqual(st.computeStatus(noStatic, now, now - 2 * 3600_000), "arrete");
assert.strictEqual(st.computeStatus(noStatic, now, now - 2 * min), "ralenti");
// Premier arrêt vu, sans staticTime : maintenant
assert.strictEqual(st.computeStoppedSince(noStatic, null, now), now);
// Au-delà de 24 h : inactif
assert.strictEqual(st.computeStatus(car({ runStatus: 1 }), now, now - 25 * 3600_000), "inactif");
// En mouvement : pas d'heure d'arrêt
const moving = car({ runStatus: 2, speed: 40, staticTime: now - 3 * 3600_000 });
assert.strictEqual(st.computeStoppedSince(moving, now - 3600_000, now), null);
assert.strictEqual(st.computeStatus(moving, now, null), "enMouvement");
// runStatus absent : vitesse
assert.strictEqual(st.computeStoppedSince(car({ speed: 30 }), null, now), null);
assert.strictEqual(st.computeStatus(car({ speed: 0, accStatus: 1 }), now, now - 20 * min), "arrete");

// « Depuis » : immobile → début de l'arrêt, même si ralenti devient arrêté
const stopped = now - 3 * 3600_000;
assert.strictEqual(st.computeStatusSince("arrete", "ralenti", now - min, stopped, now), stopped);
assert.strictEqual(st.computeStatusSince("ralenti", "enMouvement", now - 30 * min, now - 2 * min, now), now - 2 * min);
// Autres statuts : conservé tant qu'il ne change pas
assert.strictEqual(st.computeStatusSince("enMouvement", "enMouvement", now - 30 * min, null, now), now - 30 * min);
assert.strictEqual(st.computeStatusSince("horsLigne", "arrete", now - 30 * min, stopped, now), now);
assert.strictEqual(st.computeStatusSince("enMouvement", "arrete", now - 30 * min, null, now), now);

console.log("Statut : tous les tests passent");
