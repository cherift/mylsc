import { defineSecret, defineString } from "firebase-functions/params";

/** Clé API Brevo (SMTP & API → Clés API) : firebase functions:secrets:set BREVO_API_KEY */
export const BREVO_API_KEY = defineSecret("BREVO_API_KEY");
/** Expéditeur validé dans Brevo (Expéditeurs, domaines et IP dédiées). Demandé au déploiement. */
export const BREVO_SENDER_EMAIL = defineString("BREVO_SENDER_EMAIL", {
  description: "Adresse d'expédition validée dans Brevo (ex. suivi@votre-domaine.com)",
});
export const BREVO_SENDER_NAME = defineString("BREVO_SENDER_NAME", { default: "My LSC" });

const ENDPOINT = "https://api.brevo.com/v3/smtp/email";
const TIMEOUT_MS = 15_000;

export interface EmailMessage {
  to: string;
  subject: string;
  html: string;
  text: string;
}

/** Envoie un e-mail transactionnel. Lève une erreur lisible si Brevo refuse. */
export async function sendEmail(message: EmailMessage): Promise<string | null> {
  const res = await fetch(ENDPOINT, {
    method: "POST",
    headers: {
      "api-key": BREVO_API_KEY.value(),
      "content-type": "application/json",
      accept: "application/json",
    },
    body: JSON.stringify({
      sender: { email: BREVO_SENDER_EMAIL.value(), name: BREVO_SENDER_NAME.value() },
      to: [{ email: message.to }],
      subject: message.subject,
      htmlContent: message.html,
      textContent: message.text,
    }),
    signal: AbortSignal.timeout(TIMEOUT_MS),
  });
  const body = (await res.json().catch(() => ({}))) as { messageId?: string; code?: string; message?: string };
  if (!res.ok) {
    throw new Error(`Brevo ${res.status}${body.code ? ` ${body.code}` : ""} : ${body.message ?? "envoi refusé"}`);
  }
  return body.messageId ?? null;
}

/** Échappe un texte pour l'insérer dans du HTML. */
export function escapeHtml(text: string): string {
  return text
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}
