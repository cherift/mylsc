/**
 * Tests de la durée des alertes (excès de vitesse, passages en zone), sans Firebase :
 *   cd functions && npm test
 */
import assert from "assert";
import { Timestamp } from "firebase-admin/firestore";
import * as du from "../src/gps/alert_durations";

const min = 60_000;
const t0 = Date.UTC(2026, 11, 2, 10, 0, 0);
const pts = (speeds: number[], start = t0) => speeds.map((s, i) => ({ t: start + i * min, s }));

// Limite lue dans `remark`
assert.strictEqual(du.parseSpeedLimit("50"), 50);
assert.strictEqual(du.parseSpeedLimit("60km/h"), 60);
assert.strictEqual(du.parseSpeedLimit("TRANSPORT TBA,206628"), null, "nom de zone, pas une limite");
assert.strictEqual(du.parseSpeedLimit(null), null);

// Épisode : 40 50 [62 71 68] 45 → au-dessus de 50 de 10:01 (franchissement
// entre 50 et 62) à 10:04:47 (entre 68 et 45 : 18/23 de minute)
const track = pts([40, 50, 62, 71, 68, 45, 30]);
const ep = du.overspeedEpisode(track, t0 + 3 * min, 50, t0 + 60 * min);
assert.strictEqual(ep.status, "done");
assert.strictEqual(ep.start, t0 + 1 * min);
assert.strictEqual(ep.end, t0 + 4 * min + Math.round((18 / 23) * min));
assert.strictEqual(ep.maxSpeed, 71);

// Un seul point au-dessus : durée à la seconde (plus de « < 1 min »)
const blip = du.overspeedEpisode(pts([40, 70, 40]), t0 + min, 60, t0 + 60 * min);
// montée 40→70 : limite 60 atteinte aux 2/3 de la minute ; descente 70→40 : au 1/3
assert.strictEqual((blip.end! - blip.start!) / 1000, 40);
assert.strictEqual(du.crossingTime({ t: 0, s: 40 }, { t: 60_000, s: 70 }, 60), 40_000);

// Un trou de plus de 3 min coupe l'épisode
const gap = [...pts([62, 65]), { t: t0 + 10 * min, s: 70 }];
const epGap = du.overspeedEpisode(gap, t0, 50, t0 + 60 * min);
assert.strictEqual(epGap.end, t0 + min, "pas d'interpolation au-delà d'un trou");

// Toujours au-dessus de la limite au dernier point récent → en attente
const running = du.overspeedEpisode(pts([62, 70]), t0, 50, t0 + 2 * min);
assert.strictEqual(running.status, "pending");

// Points de l'alerte pas encore écrits → en attente ; très ancienne → aucune durée
assert.strictEqual(du.overspeedEpisode(pts([30]), t0 + 5 * min, 50, t0 + 6 * min).status, "pending");
assert.strictEqual(du.overspeedEpisode(pts([30, 30, 30, 30, 30, 30, 30, 30, 30, 30]), t0 + 2 * min, 50, t0 + 3 * 24 * 3600_000).status, "none");

// Passage en zone
assert.strictEqual(du.visitIdOf("zn_abc_123_in"), "abc_123");
assert.strictEqual(du.visitIdOf("wg_42"), null);
assert.strictEqual(du.zoneEpisode({ enterTime: Timestamp.fromMillis(t0), exitTime: null }, t0 + min, t0).status, "pending");
const zone = du.zoneEpisode({ enterTime: Timestamp.fromMillis(t0), exitTime: Timestamp.fromMillis(t0 + 95 * min) }, t0 + 99 * min, t0);
assert.strictEqual(zone.status, "done");
assert.strictEqual((zone.end! - zone.start!) / min, 95);

// Catégories avec durée
assert(du.hasDuration("overspeed", "wg_1"));
assert(du.hasDuration("geofenceIn", "zn_v_in"));
assert(!du.hasDuration("geofenceIn", "wg_2"), "zone WhatsGPS : pas de passage My LSC");
assert(!du.hasDuration("powerCut", "wg_3"));

console.log("Durées : tous les tests passent");
