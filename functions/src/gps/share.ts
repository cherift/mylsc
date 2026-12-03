import { createHmac, randomBytes, randomInt, scryptSync, timingSafeEqual } from "crypto";
import { DocumentData, FieldValue, Firestore, Timestamp, getFirestore } from "firebase-admin/firestore";
import { logger } from "firebase-functions";
import { defineString } from "firebase-functions/params";
import { CallableRequest, HttpsError } from "firebase-functions/v2/https";
import { COL } from "../config";
import { escapeHtml, sendEmail } from "../email/brevo";
import { ROLE_ALIASES } from "./mark_read";

/**
 * Partage du suivi GPS en direct avec une équipe externe (G.9).
 *
 * - La direction crée un partage : liste de véhicules, destinataires, date de fin,
 *   mot de passe (généré ou choisi). Le lien `APP_URL/?suivi={shareId}` est envoyé
 *   par e-mail (Brevo) ; le mot de passe n'y figure que sur demande explicite.
 * - L'équipe externe n'a pas de compte : elle ouvre le lien, saisit le mot de passe
 *   (`gpsShareLogin` → jeton de session signé, 12 h) puis l'app interroge
 *   `gpsSharePositions` toutes les 30 s. Seules les positions en direct des véhicules
 *   du partage sont renvoyées (ni historique, ni chauffeur, ni flotte).
 * - Les secrets (empreinte du mot de passe, clé de session) sont dans
 *   `gps_shares/{id}/private/auth`, inaccessible depuis l'app (règles : false).
 *   Changer le mot de passe change la clé : toutes les sessions ouvertes sont coupées.
 */

export const APP_URL = defineString("APP_URL", {
  default: "https://soguifleet-manager.web.app",
  description: "Adresse publique de l'app web (liens de suivi partagé)",
});

export const SHARES = "gps_shares";
const MAX_VEHICLES = 150;
const MAX_RECIPIENTS = 20;
const MAX_DAYS = 365;
const MIN_PASSWORD = 8;
const SESSION_MS = 12 * 3600_000;
const MAX_FAILED = 5;
const LOCK_MS = 15 * 60_000;
const ACCESS_LOG_EVERY_MS = 5 * 60_000;

const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/;
const PASSWORD_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz23456789";

// =============== OUTILS (exportés pour les tests) ===============

/** Mot de passe lisible : 3 groupes de 4 caractères sans ambiguïté (0/O, 1/l…). */
export function generatePassword(): string {
  const groups: string[] = [];
  for (let g = 0; g < 3; g++) {
    let part = "";
    for (let i = 0; i < 4; i++) part += PASSWORD_ALPHABET[randomInt(PASSWORD_ALPHABET.length)];
    groups.push(part);
  }
  return groups.join("-");
}

export function hashPassword(password: string): string {
  const salt = randomBytes(16);
  const hash = scryptSync(password, salt, 32, { N: 16384, r: 8, p: 1 });
  return `scrypt$16384$${salt.toString("base64")}$${hash.toString("base64")}`;
}

export function verifyPassword(password: string, stored: string): boolean {
  const [algo, n, saltB64, hashB64] = stored.split("$");
  if (algo !== "scrypt" || !saltB64 || !hashB64) return false;
  const expected = Buffer.from(hashB64, "base64");
  const actual = scryptSync(password, Buffer.from(saltB64, "base64"), expected.length, { N: Number(n), r: 8, p: 1 });
  return actual.length === expected.length && timingSafeEqual(actual, expected);
}

export function newSessionKey(): string {
  return randomBytes(32).toString("base64");
}

function sign(payload: string, key: string): string {
  return createHmac("sha256", Buffer.from(key, "base64")).update(payload).digest("base64url");
}

/** Jeton de session `{shareId}.{expiration ms}.{signature}`. */
export function createSessionToken(shareId: string, expiresAt: number, key: string): string {
  const payload = `${shareId}.${expiresAt}`;
  return `${payload}.${sign(payload, key)}`;
}

export function parseSessionToken(token: string): { shareId: string; expiresAt: number; signature: string } | null {
  const parts = token.split(".");
  if (parts.length !== 3) return null;
  const expiresAt = Number(parts[1]);
  if (!parts[0] || !Number.isFinite(expiresAt) || !parts[2]) return null;
  return { shareId: parts[0], expiresAt, signature: parts[2] };
}

export function verifySessionToken(token: string, key: string, now = Date.now()): string | null {
  const parsed = parseSessionToken(token);
  if (!parsed || parsed.expiresAt < now) return null;
  const expected = Buffer.from(sign(`${parsed.shareId}.${parsed.expiresAt}`, key));
  const actual = Buffer.from(parsed.signature);
  return expected.length === actual.length && timingSafeEqual(expected, actual) ? parsed.shareId : null;
}

/** Même libellé que `GpsDeviceModel.displayName` (n° interne · immatriculation, sinon nom balise). */
export function vehicleLabel(d: DocumentData): string {
  if (d.truckId) {
    const parts = [d.numeroInterneFlotte, d.immatriculation].filter((p) => typeof p === "string" && p.length > 0);
    if (parts.length > 0) return parts.join(" · ");
  }
  return (d.name as string) || (d.plate as string) || "—";
}

export function normalizeRecipients(raw: unknown): string[] {
  if (!Array.isArray(raw)) throw new HttpsError("invalid-argument", "recipients : liste d'adresses e-mail attendue");
  const emails = [...new Set(raw.map((e) => String(e).trim().toLowerCase()).filter((e) => e.length > 0))];
  const invalid = emails.filter((e) => !EMAIL_RE.test(e));
  if (invalid.length > 0) throw new HttpsError("invalid-argument", `Adresse e-mail invalide : ${invalid.join(", ")}`);
  if (emails.length > MAX_RECIPIENTS) throw new HttpsError("invalid-argument", `${MAX_RECIPIENTS} destinataires au maximum`);
  return emails;
}

/** Langues des e-mails et de la page partagée (celles de l'app). */
export type ShareLang = "fr" | "en" | "zh";
export const SHARE_LANGS: readonly ShareLang[] = ["fr", "en", "zh"];

export function parseLang(raw: unknown, fallback: ShareLang = "fr"): ShareLang {
  return typeof raw === "string" && (SHARE_LANGS as readonly string[]).includes(raw) ? (raw as ShareLang) : fallback;
}

/** Lien public ; `lang` ouvre la page dans la langue de l'e-mail. */
export function shareUrl(shareId: string, lang: ShareLang = "fr", base = APP_URL.value()): string {
  return `${base.replace(/\/+$/, "")}/?suivi=${encodeURIComponent(shareId)}&lang=${lang}`;
}

// =============== DIRECTION : GESTION DES PARTAGES ===============

interface ManageRequest {
  action?: unknown;
  shareId?: unknown;
  name?: unknown;
  carIds?: unknown;
  recipients?: unknown;
  expiresAt?: unknown;
  password?: unknown;
  sendEmail?: unknown;
  includePassword?: unknown;
  lang?: unknown;
}

async function requireDirection(db: Firestore, uid: string | undefined): Promise<{ uid: string; name: string }> {
  if (!uid) throw new HttpsError("unauthenticated", "Connexion requise");
  const user = await db.collection("users").doc(uid).get();
  const rawRole = (user.get("role") as string | undefined) ?? "";
  const role = ROLE_ALIASES[rawRole] ?? rawRole;
  if (!user.exists || user.get("isActive") === false || role !== "direction") {
    throw new HttpsError("permission-denied", "Partage du suivi réservé à la direction");
  }
  const name = [user.get("firstName"), user.get("lastName")].filter(Boolean).join(" ") || (user.get("email") as string) || "";
  return { uid, name };
}

function parseName(raw: unknown): string {
  const name = typeof raw === "string" ? raw.trim() : "";
  if (name.length < 2 || name.length > 80) throw new HttpsError("invalid-argument", "Nom du partage : 2 à 80 caractères");
  return name;
}

function parseExpiry(raw: unknown, now: number): Timestamp {
  const ms = typeof raw === "number" ? raw : NaN;
  if (!Number.isFinite(ms) || ms <= now) throw new HttpsError("invalid-argument", "Date de fin : dans le futur");
  if (ms > now + MAX_DAYS * 86_400_000) throw new HttpsError("invalid-argument", `Date de fin : ${MAX_DAYS} jours au maximum`);
  return Timestamp.fromMillis(ms);
}

function parsePassword(raw: unknown): string {
  if (raw === undefined || raw === null || raw === "") return generatePassword();
  if (typeof raw !== "string" || raw.length < MIN_PASSWORD || raw.length > 64) {
    throw new HttpsError("invalid-argument", `Mot de passe : ${MIN_PASSWORD} à 64 caractères`);
  }
  return raw;
}

/** Véhicules du partage, vérifiés dans `gps_devices` (libellés gardés pour l'affichage). */
async function loadVehicles(db: Firestore, raw: unknown): Promise<{ carIds: string[]; vehicles: { carId: string; label: string }[] }> {
  if (!Array.isArray(raw)) throw new HttpsError("invalid-argument", "carIds : liste attendue");
  const carIds = [...new Set(raw.filter((x): x is string => typeof x === "string" && x.length > 0))];
  if (carIds.length === 0) throw new HttpsError("invalid-argument", "Sélectionnez au moins un véhicule");
  if (carIds.length > MAX_VEHICLES) throw new HttpsError("invalid-argument", `${MAX_VEHICLES} véhicules au maximum`);
  const snaps = await db.getAll(...carIds.map((id) => db.collection(COL.devices).doc(id)));
  const missing = snaps.filter((s) => !s.exists).map((s) => s.id);
  if (missing.length > 0) throw new HttpsError("invalid-argument", `Balise inconnue : ${missing.join(", ")}`);
  return { carIds, vehicles: snaps.map((s) => ({ carId: s.id, label: vehicleLabel(s.data()!) })) };
}

/** Textes de l'e-mail de partage, par langue. */
const EMAIL_TEXT: Record<ShareLang, {
  locale: string;
  tag: string;
  subject: (name: string) => string;
  hello: string;
  defaultSender: string;
  access: (sender: string, vehicles: string, date: string) => string;
  vehicles: (n: number) => string;
  button: string;
  password: string;
  passwordLater: (sender: string) => string;
  link: string;
  personal: string;
}> = {
  fr: {
    locale: "fr-FR",
    tag: "MY LSC · SUIVI GPS",
    subject: (name) => `Suivi GPS en direct — ${name}`,
    hello: "Bonjour,",
    defaultSender: "La direction",
    access: (sender, vehicles, date) =>
      `${sender} vous donne accès au suivi en direct de ${vehicles}, jusqu'au ${date}.`,
    vehicles: (n) => `${n} véhicule${n > 1 ? "s" : ""}`,
    button: "Ouvrir le suivi en direct",
    password: "Mot de passe :",
    passwordLater: (sender) => `Le mot de passe vous sera communiqué séparément par ${sender}.`,
    link: "Lien :",
    personal: "Ce lien est personnel : ne le transférez pas.",
  },
  en: {
    locale: "en-GB",
    tag: "MY LSC · GPS TRACKING",
    subject: (name) => `Live GPS tracking — ${name}`,
    hello: "Hello,",
    defaultSender: "Management",
    access: (sender, vehicles, date) =>
      `${sender} has given you access to the live tracking of ${vehicles}, until ${date}.`,
    vehicles: (n) => `${n} vehicle${n > 1 ? "s" : ""}`,
    button: "Open live tracking",
    password: "Password:",
    passwordLater: (sender) => `${sender} will send you the password separately.`,
    link: "Link:",
    personal: "This link is personal: please do not forward it.",
  },
  zh: {
    locale: "zh-CN",
    tag: "MY LSC · GPS 跟踪",
    subject: (name) => `GPS 实时跟踪 — ${name}`,
    hello: "您好，",
    defaultSender: "管理层",
    access: (sender, vehicles, date) => `${sender}已授权您实时跟踪${vehicles}，有效期至 ${date}。`,
    vehicles: (n) => ` ${n} 辆车`,
    button: "打开实时跟踪",
    password: "密码：",
    passwordLater: (sender) => `密码将由${sender}另行发送给您。`,
    link: "链接：",
    personal: "此链接仅供您本人使用，请勿转发。",
  },
};

export function shareEmail(p: {
  name: string;
  url: string;
  vehicles: number;
  expiresAt: Date;
  sender: string;
  password?: string;
  lang?: ShareLang;
}): { subject: string; html: string; text: string } {
  const t = EMAIL_TEXT[p.lang ?? "fr"];
  const date = p.expiresAt.toLocaleString(t.locale, { timeZone: "Africa/Conakry", dateStyle: "long", timeStyle: "short" });
  const senderText = p.sender || t.defaultSender;
  const vehicles = t.vehicles(p.vehicles);
  const passwordHtml = p.password
    ? `<p>${t.password} <strong style="font-family:monospace;font-size:16px">${escapeHtml(p.password)}</strong></p>`
    : `<p>${escapeHtml(t.passwordLater(senderText))}</p>`;
  const accessHtml = escapeHtml(t.access(senderText, vehicles, date))
    .replace(escapeHtml(vehicles), `<strong>${escapeHtml(vehicles)}</strong>`)
    .replace(escapeHtml(date), `<strong>${escapeHtml(date)}</strong>`);
  const url = escapeHtml(p.url);
  const html = `<!doctype html><html lang="${p.lang ?? "fr"}"><body style="margin:0;background:#f3f4f6;font-family:Arial,Helvetica,sans-serif;color:#111827">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="padding:24px 12px"><tr><td align="center">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;background:#ffffff;border-radius:12px;padding:28px">
<tr><td>
<p style="margin:0 0 4px;color:#0066FF;font-weight:bold;font-size:13px;letter-spacing:.5px">${t.tag}</p>
<h1 style="margin:0 0 16px;font-size:20px">${escapeHtml(p.name)}</h1>
<p>${t.hello}</p>
<p>${accessHtml}</p>
<p style="text-align:center;margin:28px 0"><a href="${url}" style="background:#0066FF;color:#ffffff;text-decoration:none;padding:12px 22px;border-radius:8px;font-weight:bold;display:inline-block">${t.button}</a></p>
${passwordHtml}
<p style="font-size:12px;color:#6b7280">${t.link} <a href="${url}" style="color:#0066FF">${url}</a><br>${t.personal}</p>
<p style="font-size:11px;color:#9ca3af;margin-top:20px">My LSC by Sogela</p>
</td></tr></table></td></tr></table></body></html>`;
  const text = [
    `My LSC — ${t.subject(p.name)}`,
    "",
    t.hello,
    t.access(senderText, vehicles, date),
    `${t.link} ${p.url}`,
    p.password ? `${t.password} ${p.password}` : t.passwordLater(senderText),
    t.personal,
  ].join("\n");
  return { subject: t.subject(p.name), html, text };
}

async function emailRecipients(
  recipients: string[],
  content: { subject: string; html: string; text: string },
): Promise<{ emailed: number; emailErrors: string[] }> {
  let emailed = 0;
  const emailErrors: string[] = [];
  for (const to of recipients) {
    try {
      await sendEmail({ to, ...content });
      emailed++;
    } catch (err) {
      logger.warn("[gps-share] e-mail non envoyé", { to, message: (err as Error).message });
      emailErrors.push(`${to} : ${(err as Error).message}`);
    }
  }
  return { emailed, emailErrors };
}

/**
 * Callable réservé à la direction. Actions : `create`, `update`, `revoke`,
 * `resend` (lien seul), `resetPassword` (nouveau mot de passe, sessions coupées).
 */
export async function manageGpsShare(req: CallableRequest<ManageRequest>) {
  const db = getFirestore();
  const me = await requireDirection(db, req.auth?.uid);
  const data = req.data ?? {};
  const action = data.action;
  const now = Date.now();
  const col = db.collection(SHARES);

  const loadShare = async () => {
    const id = typeof data.shareId === "string" ? data.shareId : "";
    if (!id) throw new HttpsError("invalid-argument", "shareId manquant");
    const snap = await col.doc(id).get();
    if (!snap.exists) throw new HttpsError("not-found", "Partage introuvable");
    return snap;
  };

  switch (action) {
    case "create": {
      const name = parseName(data.name);
      const recipients = normalizeRecipients(data.recipients ?? []);
      const expiresAt = parseExpiry(data.expiresAt, now);
      const { carIds, vehicles } = await loadVehicles(db, data.carIds);
      const password = parsePassword(data.password);
      const lang = parseLang(data.lang);
      const ref = col.doc();
      const batch = db.batch();
      batch.set(ref, {
        name,
        carIds,
        vehicles,
        recipients,
        expiresAt,
        lang,
        isActive: true,
        createdBy: me.uid,
        createdByName: me.name,
        createdAt: FieldValue.serverTimestamp(),
        updatedAt: FieldValue.serverTimestamp(),
        accessCount: 0,
        lastAccessAt: null,
        lastEmailAt: null,
      });
      batch.set(ref.collection("private").doc("auth"), {
        passwordHash: hashPassword(password),
        sessionKey: newSessionKey(),
        failedAttempts: 0,
        lockedUntil: null,
      });
      await batch.commit();

      const url = shareUrl(ref.id, lang);
      let result = { emailed: 0, emailErrors: [] as string[] };
      if (data.sendEmail === true && recipients.length > 0) {
        result = await emailRecipients(
          recipients,
          shareEmail({
            name,
            url,
            vehicles: carIds.length,
            expiresAt: expiresAt.toDate(),
            sender: me.name,
            password: data.includePassword === true ? password : undefined,
            lang,
          }),
        );
        if (result.emailed > 0) await ref.update({ lastEmailAt: FieldValue.serverTimestamp() });
      }
      logger.info("[gps-share] partage créé", { shareId: ref.id, by: me.uid, vehicles: carIds.length });
      return { shareId: ref.id, url, password, ...result };
    }

    case "update": {
      const snap = await loadShare();
      const patch: Record<string, unknown> = { updatedAt: FieldValue.serverTimestamp(), updatedBy: me.uid };
      if (data.name !== undefined) patch.name = parseName(data.name);
      if (data.recipients !== undefined) patch.recipients = normalizeRecipients(data.recipients);
      if (data.expiresAt !== undefined) patch.expiresAt = parseExpiry(data.expiresAt, now);
      if (data.carIds !== undefined) Object.assign(patch, await loadVehicles(db, data.carIds));
      if (data.lang !== undefined) patch.lang = parseLang(data.lang);
      await snap.ref.update(patch);
      return { shareId: snap.id, url: shareUrl(snap.id, parseLang(patch.lang ?? snap.get("lang"))) };
    }

    case "revoke": {
      const snap = await loadShare();
      const batch = db.batch();
      batch.update(snap.ref, {
        isActive: false,
        revokedAt: FieldValue.serverTimestamp(),
        revokedBy: me.uid,
        updatedAt: FieldValue.serverTimestamp(),
      });
      // Nouvelle clé : les sessions ouvertes sont coupées immédiatement.
      batch.update(snap.ref.collection("private").doc("auth"), { sessionKey: newSessionKey() });
      await batch.commit();
      logger.info("[gps-share] partage révoqué", { shareId: snap.id, by: me.uid });
      return { shareId: snap.id };
    }

    case "resend": {
      const snap = await loadShare();
      const share = snap.data()!;
      if (share.isActive !== true) throw new HttpsError("failed-precondition", "Partage révoqué");
      const recipients = share.recipients as string[];
      if (!recipients?.length) throw new HttpsError("failed-precondition", "Aucun destinataire");
      const lang = parseLang(data.lang, parseLang(share.lang));
      const result = await emailRecipients(
        recipients,
        shareEmail({
          name: share.name,
          url: shareUrl(snap.id, lang),
          vehicles: (share.carIds as string[]).length,
          expiresAt: (share.expiresAt as Timestamp).toDate(),
          sender: me.name,
          lang,
        }),
      );
      if (result.emailed > 0) await snap.ref.update({ lastEmailAt: FieldValue.serverTimestamp() });
      return { shareId: snap.id, url: shareUrl(snap.id, lang), ...result };
    }

    case "resetPassword": {
      const snap = await loadShare();
      const share = snap.data()!;
      if (share.isActive !== true) throw new HttpsError("failed-precondition", "Partage révoqué");
      const password = parsePassword(data.password);
      await snap.ref.collection("private").doc("auth").set({
        passwordHash: hashPassword(password),
        sessionKey: newSessionKey(),
        failedAttempts: 0,
        lockedUntil: null,
      });
      await snap.ref.update({ updatedAt: FieldValue.serverTimestamp(), updatedBy: me.uid });
      const lang = parseLang(data.lang, parseLang(share.lang));
      const url = shareUrl(snap.id, lang);
      let result = { emailed: 0, emailErrors: [] as string[] };
      const recipients = (share.recipients as string[]) ?? [];
      if (data.sendEmail === true && recipients.length > 0) {
        result = await emailRecipients(
          recipients,
          shareEmail({
            name: share.name,
            url,
            vehicles: (share.carIds as string[]).length,
            expiresAt: (share.expiresAt as Timestamp).toDate(),
            sender: me.name,
            password: data.includePassword === true ? password : undefined,
            lang,
          }),
        );
        if (result.emailed > 0) await snap.ref.update({ lastEmailAt: FieldValue.serverTimestamp() });
      }
      logger.info("[gps-share] mot de passe changé", { shareId: snap.id, by: me.uid });
      return { shareId: snap.id, url, password, ...result };
    }

    default:
      throw new HttpsError("invalid-argument", "Action inconnue");
  }
}

// =============== ÉQUIPE EXTERNE (sans compte) ===============

/** Même message pour un lien inconnu et un mauvais mot de passe. */
const INVALID = "Lien ou mot de passe incorrect";

function shareState(share: DocumentData, now: number): "ok" | "revoked" | "expired" {
  if (share.isActive !== true) return "revoked";
  if ((share.expiresAt as Timestamp).toMillis() <= now) return "expired";
  return "ok";
}

/** Connexion au lien partagé : mot de passe → jeton de session (12 h, borné à la fin du partage). */
export async function gpsShareLogin(req: CallableRequest<{ shareId?: unknown; password?: unknown }>) {
  const shareId = typeof req.data?.shareId === "string" ? req.data.shareId : "";
  const password = typeof req.data?.password === "string" ? req.data.password : "";
  if (!/^[A-Za-z0-9]{10,40}$/.test(shareId) || password.length === 0 || password.length > 64) {
    throw new HttpsError("permission-denied", INVALID);
  }

  const db = getFirestore();
  const ref = db.collection(SHARES).doc(shareId);
  const authRef = ref.collection("private").doc("auth");
  const now = Date.now();

  const outcome = await db.runTransaction(async (tx) => {
    const [share, auth] = await Promise.all([tx.get(ref), tx.get(authRef)]);
    if (!share.exists || !auth.exists) return { kind: "invalid" as const };
    const lockedUntil = (auth.get("lockedUntil") as Timestamp | null)?.toMillis() ?? 0;
    if (lockedUntil > now) return { kind: "locked" as const, until: lockedUntil };

    if (!verifyPassword(password, auth.get("passwordHash") as string)) {
      const failed = ((auth.get("failedAttempts") as number) ?? 0) + 1;
      tx.update(authRef, {
        failedAttempts: failed >= MAX_FAILED ? 0 : failed,
        lockedUntil: failed >= MAX_FAILED ? Timestamp.fromMillis(now + LOCK_MS) : null,
      });
      return { kind: failed >= MAX_FAILED ? ("locked" as const) : ("invalid" as const), until: now + LOCK_MS };
    }

    if (auth.get("failedAttempts")) tx.update(authRef, { failedAttempts: 0, lockedUntil: null });
    const state = shareState(share.data()!, now);
    if (state !== "ok") return { kind: state };
    return { kind: "ok" as const, share: share.data()!, key: auth.get("sessionKey") as string };
  });

  switch (outcome.kind) {
    case "invalid":
      throw new HttpsError("permission-denied", INVALID);
    case "locked":
      throw new HttpsError("resource-exhausted", "Trop d'essais : réessayez dans 15 minutes", { until: outcome.until });
    case "revoked":
      throw new HttpsError("failed-precondition", "Ce partage a été désactivé", { reason: "revoked" });
    case "expired":
      throw new HttpsError("failed-precondition", "Ce partage a expiré", { reason: "expired" });
  }

  const shareEnd = (outcome.share.expiresAt as Timestamp).toMillis();
  const sessionExpiresAt = Math.min(now + SESSION_MS, shareEnd);
  logger.info("[gps-share] connexion", { shareId });
  return {
    token: createSessionToken(shareId, sessionExpiresAt, outcome.key),
    sessionExpiresAt,
    name: outcome.share.name as string,
    expiresAt: shareEnd,
  };
}

/** Positions en direct des véhicules du partage (jeton de session obligatoire). */
export async function gpsSharePositions(req: CallableRequest<{ token?: unknown }>) {
  const token = typeof req.data?.token === "string" ? req.data.token : "";
  const parsed = parseSessionToken(token);
  const now = Date.now();
  if (!parsed || parsed.expiresAt < now || !/^[A-Za-z0-9]{10,40}$/.test(parsed.shareId)) {
    throw new HttpsError("unauthenticated", "Session expirée");
  }

  const db = getFirestore();
  const ref = db.collection(SHARES).doc(parsed.shareId);
  const [share, auth] = await Promise.all([ref.get(), ref.collection("private").doc("auth").get()]);
  if (!share.exists || !auth.exists || !verifySessionToken(token, auth.get("sessionKey") as string, now)) {
    throw new HttpsError("unauthenticated", "Session expirée");
  }
  const data = share.data()!;
  const state = shareState(data, now);
  if (state !== "ok") {
    throw new HttpsError("failed-precondition", state === "expired" ? "Ce partage a expiré" : "Ce partage a été désactivé", {
      reason: state,
    });
  }

  const carIds = (data.carIds as string[]) ?? [];
  const snaps = carIds.length ? await db.getAll(...carIds.map((id) => db.collection(COL.devices).doc(id))) : [];
  const ms = (v: unknown) => (v instanceof Timestamp ? v.toMillis() : null);
  const vehicles = snaps
    .filter((s) => s.exists)
    .map((s) => {
      const d = s.data()!;
      return {
        carId: s.id,
        label: vehicleLabel(d),
        plate: (d.immatriculation as string) || (d.plate as string) || "",
        status: (d.status as string) ?? "aucuneDonnee",
        statusSince: ms(d.statusSince),
        lat: typeof d.lat === "number" ? d.lat : null,
        lon: typeof d.lon === "number" ? d.lon : null,
        speed: typeof d.speed === "number" ? d.speed : 0,
        dir: typeof d.dir === "number" ? d.dir : 0,
        online: d.online === true,
        pointTime: ms(d.pointTime),
      };
    });

  // Journal d'accès (au plus toutes les 5 min, pour ne pas écrire à chaque rafraîchissement)
  const last = (data.lastAccessAt as Timestamp | null)?.toMillis() ?? 0;
  if (now - last > ACCESS_LOG_EVERY_MS) {
    await ref.update({ lastAccessAt: Timestamp.fromMillis(now), accessCount: FieldValue.increment(1) }).catch(() => undefined);
  }

  return {
    name: data.name as string,
    expiresAt: (data.expiresAt as Timestamp).toMillis(),
    sessionExpiresAt: parsed.expiresAt,
    serverTime: now,
    vehicles,
  };
}
