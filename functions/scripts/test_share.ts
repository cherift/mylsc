/**
 * Tests du partage du suivi (mot de passe, jeton de session, adresses), sans Firebase :
 *   cd functions && npm test
 */
import assert from "assert";
import * as sh from "../src/gps/share";

const pwd = sh.generatePassword();
assert.match(pwd, /^[A-Za-z2-9]{4}-[A-Za-z2-9]{4}-[A-Za-z2-9]{4}$/);
assert.doesNotMatch(pwd, /[01OIl]/);
assert.notStrictEqual(sh.generatePassword(), pwd);

const hash = sh.hashPassword("Kx7m-Qp4r-Zt9w");
assert(sh.verifyPassword("Kx7m-Qp4r-Zt9w", hash));
assert(!sh.verifyPassword("kx7m-Qp4r-Zt9w", hash));
assert(!sh.verifyPassword("Kx7m-Qp4r-Zt9w", "bcrypt$x"));

const key = sh.newSessionKey();
const now = 1_800_000_000_000;
const token = sh.createSessionToken("AbCdEfGhIj0123456789", now + 3600_000, key);
assert.strictEqual(sh.verifySessionToken(token, key, now), "AbCdEfGhIj0123456789");
assert.strictEqual(sh.verifySessionToken(token, key, now + 2 * 3600_000), null, "expiré");
assert.strictEqual(sh.verifySessionToken(token, sh.newSessionKey(), now), null, "clé changée (mot de passe réinitialisé)");
const [id, , sig] = token.split(".");
assert.strictEqual(sh.verifySessionToken(`${id}.${now + 99 * 3600_000}.${sig}`, key, now), null, "expiration falsifiée");
assert.strictEqual(sh.verifySessionToken("n'importe quoi", key, now), null);

assert.deepStrictEqual(sh.normalizeRecipients([" A@Ex.com ", "a@ex.com", "b@ex.org", ""]), ["a@ex.com", "b@ex.org"]);
assert.throws(() => sh.normalizeRecipients(["pas-une-adresse"]));

assert.strictEqual(sh.vehicleLabel({ truckId: "t", numeroInterneFlotte: "AT068", immatriculation: "AV-2505" }), "AT068 · AV-2505");
assert.strictEqual(sh.vehicleLabel({ truckId: null, name: "106 BL-3150-02" }), "106 BL-3150-02");

console.log("Partage : tous les tests passent");
