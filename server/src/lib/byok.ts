import { AsyncLocalStorage } from "node:async_hooks";
import type { FastifyInstance } from "fastify";
import type { Allowance, Caps, Limiter } from "./limits.js";

/**
 * Bring your own AI: a phone that sends `X-Glyf-OpenRouter-Key: sk-or-…`
 * has every model call of that request answered through OpenRouter on that
 * person's own account (the same chains, minus anything that isn't an
 * OpenRouter model), and the request spends none of the plan's runs,
 * suggestions or translations. The per-minute burst limit, the session check
 * and every plan gate stay exactly as they are: this is a provider choice,
 * not a plan.
 *
 * The key rides the request in AsyncLocalStorage (like X-Glyf-AI in
 * lib/privateai.ts) and nowhere else: it is taken off the request's headers
 * as soon as it is read, never logged, stored or sent back, and scrubbed
 * from any text that might reach a log.
 */

export const BYOK_HEADER = "x-glyf-openrouter-key";

export type ByokCode = "byok_invalid" | "byok_no_credit";

export const BYOK_MESSAGES: Record<ByokCode, string> = {
  byok_invalid: "Your OpenRouter key was refused",
  byok_no_credit: "Your OpenRouter account is out of credit",
};

interface ByokContext {
  key: string;
  /** OpenRouter turned the person's key away during this request. */
  refusal?: ByokCode;
}

const als = new AsyncLocalStorage<ByokContext>();

/** An OpenRouter API key: "sk-or-" and then the key's own characters
 *  (today "sk-or-v1-" and 64 hex). Anything else is not one. */
export function isOpenRouterKey(value: unknown): value is string {
  return typeof value === "string" && /^sk-or-[A-Za-z0-9._-]{8,256}$/.test(value);
}

/** The key in a header value, or null when there is none. */
export function byokKeyFrom(header: string | string[] | undefined): string | null {
  const v = (Array.isArray(header) ? header[0] : header)?.trim();
  return v ? v : null;
}

/** The person's OpenRouter key for this request, or null. */
export function byokKey(): string | null {
  return als.getStore()?.key ?? null;
}

export function byokActive(): boolean {
  return byokKey() !== null;
}

/** Runs `fn` as a request that brought its own key (tests, scripts). */
export function withByok<T>(key: string, fn: () => T): T {
  return als.run({ key }, fn);
}

/** OpenRouter's answer to the person's key: 401 means the key is refused,
 *  402 that their account has no credit left. */
export function byokCodeFor(status: number): ByokCode | null {
  return status === 401 ? "byok_invalid" : status === 402 ? "byok_no_credit" : null;
}

export function noteByokRefusal(code: ByokCode): void {
  const ctx = als.getStore();
  if (ctx) ctx.refusal = code;
}

/** What OpenRouter said about the person's key during this request. */
export function byokRefusal(): { code: ByokCode; error: string } | null {
  const code = als.getStore()?.refusal;
  return code ? { code, error: BYOK_MESSAGES[code] } : null;
}

/** Thrown by the ModelRouter when OpenRouter refuses the person's key: no
 *  other model on the same key would answer. `userFacing` lets a glyf run
 *  show the message as it is (glyfengine's userFacingRunError). */
export class ByokError extends Error {
  readonly userFacing = true;
  constructor(public readonly code: ByokCode) {
    super(BYOK_MESSAGES[code]);
    this.name = "ByokError";
  }
}

/** Any OpenRouter key in `text`, and the request's own key wherever it
 *  appears, replaced so no log line can carry one. */
export function scrubByok(text: string): string {
  const key = byokKey();
  let out = key ? text.split(key).join("sk-or-…") : text;
  out = out.replace(/sk-or-[A-Za-z0-9._-]+/g, "sk-or-…");
  return out;
}

/** The run allowance with the person's own AI: the minute's burst limit is
 *  spent as always, the day's (or week's) count is left alone and only read,
 *  so the phone still shows what the plan has left. */
export async function allowBurstOnly(
  limits: Limiter, key: string, caps: Caps, now = new Date(),
): Promise<Allowance> {
  const burst = await limits.spend(key, "minute", caps.burstPerMinute, now);
  const remaining = await limits.left(key, caps.window ?? "day", caps.runsPerDay, now);
  return burst < 0 ? { ok: false, remaining, reason: "burst" } : { ok: true, remaining };
}

/** Reads the header into the request's context. A header that is there but
 *  isn't an OpenRouter key is refused outright, rather than quietly spending
 *  the plan's runs on Glyf's AI. Responses of a request whose key OpenRouter
 *  turned away say so, with a code the phone can act on. */
export function byokHooks(app: FastifyInstance): void {
  // Callback style, so the handler and everything it awaits run inside run().
  app.addHook("onRequest", (req, reply, done) => {
    const key = byokKeyFrom(req.headers[BYOK_HEADER]);
    // Off the request at once: nothing later (a log line, an error
    // serializer) can read it from there.
    delete req.headers[BYOK_HEADER];
    delete req.raw.headers[BYOK_HEADER];
    if (key === null) return done();
    if (!isOpenRouterKey(key)) {
      reply.code(400).send({ ok: false, code: "byok_invalid", error: BYOK_MESSAGES.byok_invalid });
      return;
    }
    als.run({ key }, done);
  });
  // JSON answers only: a streamed answer (SSE) writes its own error event,
  // which the streaming routes read from byokRefusal().
  app.addHook("onSend", async (_req, reply, payload) => {
    const refused = byokRefusal();
    if (!refused) return payload;
    const type = String(reply.getHeader("content-type") ?? "");
    if (!type.includes("application/json")) return payload;
    // 403, not 401: a 401 means the Glyf session ended, and the app signs
    // out on one.
    reply.code(refused.code === "byok_no_credit" ? 402 : 403);
    return JSON.stringify({ ok: false, ...refused });
  });
}
