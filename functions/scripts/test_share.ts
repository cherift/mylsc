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

// Langue de l'e-mail et du lien
assert.strictEqual(sh.parseLang("en"), "en");
assert.strictEqual(sh.parseLang("de"), "fr");
assert.strictEqual(sh.parseLang(undefined, "zh"), "zh");
assert.strictEqual(sh.shareUrl("AbCdEfGhIj", "en", "https://x.web.app/"), "https://x.web.app/?suivi=AbCdEfGhIj&lang=en");
const mail = (lang: sh.ShareLang, password?: string) =>
  sh.shareEmail({ name: "Équipe <CBG>", url: "https://x/?suivi=a", vehicles: 2, expiresAt: new Date(Date.UTC(2026, 11, 9, 23, 59)), sender: "A. Touré", password, lang });
const fr = mail("fr");
assert.strictEqual(fr.subject, "Suivi GPS en direct — Équipe <CBG>");
assert.match(fr.html, /<strong>2 véhicules<\/strong>/);
assert.match(fr.html, /Équipe &lt;CBG&gt;/, "nom échappé");
assert.match(fr.text, /communiqué séparément/);
const en = mail("en", "Kx7m-Qp4r-Zt9w");
assert.strictEqual(en.subject, "Live GPS tracking — Équipe <CBG>");
assert.match(en.html, /Open live tracking/);
assert.match(en.html, /December 2026/);
assert.match(en.text, /Password: Kx7m-Qp4r-Zt9w/);
assert.doesNotMatch(en.html, /véhicule|Bonjour/, "pas de français dans l'e-mail anglais");
const zh = mail("zh");
assert.match(zh.subject, /GPS 实时跟踪/);
assert.match(zh.html, /打开实时跟踪/);
assert.match(zh.html, /2026年12月/);

console.log("Partage : tous les tests passent");
