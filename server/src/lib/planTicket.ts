/** The plan, signed by the server, for a keyboard to keep (Arpit, 15 Dec
 *  2026: "It should always consider the server as the truth").
 *
 *  The keyboards never take the plan from the phone's settings file: anyone
 *  can write "max" there. They ask GET /meter/:deviceId each time they open
 *  and keep the answer's ticket, which only this server can sign (ECDSA P-256
 *  over SHA-256, the curve both iOS CryptoKit and Android's java.security
 *  check without a library). A ticket names one phone and runs out after
 *  TICKET_TTL_MS, so a keyboard offline for a while drops to free instead of
 *  keeping a plan forever, and a ticket copied to another phone is no use.
 *
 *  Format: base64url(JSON {p, d, iat, exp}) "." base64url(DER signature over
 *  the first part's ASCII).
 */
import { createPrivateKey, createPublicKey, sign, verify, type KeyObject } from "node:crypto";
import type { Plan } from "./limits.js";

/** Three days: long enough for a trip without signal, short enough that a
 *  plan that ended stops working soon after. */
export const TICKET_TTL_MS = 3 * 24 * 60 * 60 * 1000;

export interface TicketBody {
  /** The plan. */
  p: Plan;
  /** The phone it was signed for (the keyboard's deviceId). */
  d: string;
  /** Signed at, ms. */
  iat: number;
  /** Good until, ms. */
  exp: number;
}

const b64url = (b: Buffer) => b.toString("base64url");

/** The signing key from PLAN_TICKET_KEY (a PKCS#8 PEM; "\n" may be written
 *  as the two characters, the way one-line env editors keep it). Null when
 *  unset: the meter then answers without a ticket and keyboards use the live
 *  answer only. */
export function ticketKeyFromEnv(raw = process.env.PLAN_TICKET_KEY): KeyObject | null {
  const pem = (raw ?? "").replace(/\\n/g, "\n").trim();
  if (!pem) return null;
  try {
    const key = createPrivateKey(pem);
    const details = key.asymmetricKeyDetails;
    return key.asymmetricKeyType === "ec" && details?.namedCurve === "prime256v1" ? key : null;
  } catch {
    return null;
  }
}

export function signTicket(key: KeyObject, plan: Plan, deviceId: string, now = Date.now()): string {
  const body: TicketBody = { p: plan, d: deviceId, iat: now, exp: now + TICKET_TTL_MS };
  const head = b64url(Buffer.from(JSON.stringify(body)));
  return `${head}.${b64url(sign("sha256", Buffer.from(head), key))}`;
}

/** The same check the keyboards make: signed by this key, for this phone,
 *  not run out. Null when any of that fails. */
export function readTicket(publicKey: KeyObject, ticket: string, deviceId: string, now = Date.now()): TicketBody | null {
  const [head, sig, extra] = ticket.split(".");
  if (!head || !sig || extra !== undefined) return null;
  try {
    if (!verify("sha256", Buffer.from(head), publicKey, Buffer.from(sig, "base64url"))) return null;
    const body = JSON.parse(Buffer.from(head, "base64url").toString("utf8")) as TicketBody;
    if (body.d !== deviceId || typeof body.exp !== "number" || body.exp <= now) return null;
    return ["free", "plus", "max"].includes(body.p) ? body : null;
  } catch {
    return null;
  }
}

export const publicKeyOf = (key: KeyObject) => createPublicKey(key);
