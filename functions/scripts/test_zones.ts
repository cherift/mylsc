/**
 * Tests des zones (géométrie, import WhatsGPS, entrées/sorties), sans Firebase :
 *   cd functions && npm test
 */
import assert from "assert";
import * as sz from "../src/gps/sync_zones";
import * as t from "../src/gps/zone_tracking";
import * as z from "../src/gps/zones";

const circle = z.zoneFromDoc("c", { shape: "circle", center: { lat: 10.0, lon: -13.0 }, radiusM: 500, type: "mine", alertOnEnter: true, alertOnExit: true })!;
const poly = z.zoneFromDoc("p", { shape: "polygon", points: [{lat:10,lon:-13},{lat:10,lon:-12.99},{lat:10.01,lon:-12.99},{lat:10.01,lon:-13}], type: "forbidden" })!;
assert(z.containsPoint(circle, { lat: 10.002, lon: -13 }));
assert(!z.containsPoint(circle, { lat: 10.01, lon: -13 }));
assert(z.containsPoint(poly, { lat: 10.005, lon: -12.995 }));
assert(!z.containsPoint(poly, { lat: 10.02, lon: -12.995 }));
const d = z.distanceOutsideM(poly, { lat: 10.005, lon: -12.9895 }); // ~55 m east
assert(d > 45 && d < 65, `distance ${d}`);
// hystérésis : 20 m dehors, déjà dedans → reste dedans
const near = { lat: 10.005, lon: -12.98982 };
assert(z.isInside(poly, near, true) && !z.isInside(poly, near, false));
// points : ordre lon,lat détecté par la référence
const ref = { lat: 10, lon: -13 };
assert.deepStrictEqual(z.parseFencePoints("-13.1,10.2;-13.2,10.3", ref)[0], { lat: 10.2, lon: -13.1 });
assert.deepStrictEqual(z.parseFencePoints("10.2,-13.1;10.3,-13.2", ref)[0], { lat: 10.2, lon: -13.1 });
assert.deepStrictEqual(z.parseFencePoints('[{"lat":10.2,"lng":-13.1}]')[0], { lat: 10.2, lon: -13.1 });
assert.strictEqual(sz.fenceGeometry({ type: 0, radius: 300, points: "-13.1,10.2" }, ref).shape, "circle");
assert.strictEqual(sz.fenceGeometry({ type: 2, points: "" }, ref).shape, null);
// diff : premier passage = initial, puis sortie, puis entrée réelle
const base = { carId: "1", fleetId: null, zones: [circle], pointMs: 1000, isNewPoint: true, now: 1000 };
let r: ReturnType<typeof t.diffZones> = t.diffZones({ ...base, point: { lat: 10, lon: -13 }, prevVisits: [], prevKnown: [] });
const first = r.events[0];
assert(first.kind === "enter" && first.initial);
r = t.diffZones({ ...base, pointMs: 61000, point: { lat: 10.02, lon: -13 }, prevVisits: r.visits, prevKnown: r.known });
assert.strictEqual(r.events[0].kind, "exit"); assert.strictEqual(r.visits.length, 0);
r = t.diffZones({ ...base, pointMs: 121000, point: { lat: 10, lon: -13 }, prevVisits: r.visits, prevKnown: r.known });
const again = r.events[0];
assert(again.kind === "enter" && !again.initial);
// pas de nouveau point : rien ne change
const same = t.diffZones({ ...base, isNewPoint: false, point: { lat: 10.02, lon: -13 }, prevVisits: r.visits, prevKnown: r.known });
assert.strictEqual(same.events.length, 0); assert.strictEqual(same.visits.length, 1);
// zone supprimée → close
const closed = t.diffZones({ ...base, zones: [], point: { lat: 10, lon: -13 }, prevVisits: r.visits, prevKnown: r.known });
assert.strictEqual(closed.events[0].kind, "close");
// restriction par flotte
const fleetZone = z.zoneFromDoc("f", { shape: "circle", center: ref, radiusM: 500, fleetIds: ["A"] })!;
assert.strictEqual(t.diffZones({ ...base, zones: [fleetZone], fleetId: "B", point: ref, prevVisits: [], prevKnown: [] }).events.length, 0);
const authorized = z.zoneFromDoc("a", { shape: "circle", center: ref, radiusM: 1, type: "authorized" })!;
assert(t.isCriticalZoneEvent("enter", poly) && t.isCriticalZoneEvent("exit", authorized));
console.log("Zones : tous les tests passent");
