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
 * Max only (Arpit, 19 Dec 2026: "10$ one will get ... connect your own
 * ai"): on any other plan the server drops the key before the handler runs
 * (dropByokUnlessMax, called from index.ts with the database's plan), so the
 * request is answered by Glyf's AI and counted like any other. The keyboards
 * don't send it below Max either; this is what holds when one does.
 *
 * The key rides the request in AsyncLocalStorage (like X-Glyf-AI in
 * lib/privateai.ts) and nowhere else: it is taken off the request's headers
 * as soon as it is read, never logged, stored or sent back, and scrubbed
 * from any text that might reach a log.
 */

export const BYOK_HEADER = "x-glyf-openrouter-key";

export type ByokCode = "byok_invalid" | "byok_no_credit";

export const BYOK_MESSAGES: Record<ByokCode, string> = {
  byok_invalid: "Your AI key was refused",
  byok_no_credit: "Your AI account is out of credit",
};

interface ByokContext {
  /** Null once the plan turned the key away (dropByokUnlessMax). */
  key: string | null;
  /** OpenRouter turned the person's key away during this request. */
  refusal?: ByokCode;
}

const als = new AsyncLocalStorage<ByokContext>();

/** An OpenRouter API key: "sk-or-" and then the key's own characters
 *  (today "sk-or-v1-" and 64 hex). Anything else is not one. */
export function isOpenRouterKey(value: unknown): value is string {
  return typeof value === "string" && /^sk-or-[A-Za-z0-9._-]{8,256}$/.test(value);
}

/** Which AI provider a person's own key belongs to (16 Dec 2026, Arpit:
 *  "allow anyone to enter api key"): OpenRouter as before, or a key straight
 *  from OpenAI, Anthropic or Google's Gemini API, told apart by how each
 *  provider's keys begin. Each answers with its own small, fast model. */
export type ByokProvider = "openrouter" | "openai" | "anthropic" | "gemini";

export interface DirectProvider {
  url: string;
  /** The model for a quick job, and for the Builder ("smart"). */
  fast: string;
  smart: string;
}

export const DIRECT_PROVIDERS: Record<Exclude<ByokProvider, "openrouter">, DirectProvider> = {
  openai: { url: "https://api.openai.com/v1/chat/completions", fast: "gpt-4.1-nano", smart: "gpt-4.1-mini" },
  // Anthropic's OpenAI-compatible endpoint, Bearer key.
  anthropic: { url: "https://api.anthropic.com/v1/chat/completions", fast: "claude-haiku-5-5", smart: "claude-haiku-5-5" },
  gemini: { url: "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions",
    fast: "gemini-3.1-flash-lite", smart: "gemini-3.1-flash-lite" },
};

const KEY_SHAPES: [ByokProvider, RegExp][] = [
  ["openrouter", /^sk-or-[A-Za-z0-9._-]{8,256}$/],
  ["anthropic", /^sk-ant-[A-Za-z0-9._-]{8,256}$/],
  ["openai", /^sk-(?!or-|ant-)[A-Za-z0-9._-]{16,256}$/],
  // Google's classic keys, and the newer "AQ." ones.
  ["gemini", /^(AIza[A-Za-z0-9_-]{30,60}|AQ\.[A-Za-z0-9_.-]{20,160})$/],
];

/** The provider a key belongs to, or null for anything that is no key. */
export function byokProviderOf(value: unknown): ByokProvider | null {
  if (typeof value !== "string") return null;
  return KEY_SHAPES.find(([, re]) => re.test(value))?.[0] ?? null;
}

/** The provider of this request's own key, or null. */
export function byokProvider(): ByokProvider | null {
  return byokProviderOf(byokKey());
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

/** Only Max brings its own AI: on any other plan this request forgets the
 *  key, so it runs on Glyf's AI and spends the plan's runs as usual. Returns
 *  whether a key was dropped. */
export function dropByokUnlessMax(plan: string): boolean {
  const ctx = als.getStore();
  if (!ctx?.key || plan === "max") return false;
  ctx.key = null;
  return true;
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
  const mask = key?.startsWith("sk-or-") ? "sk-or-…" : key?.startsWith("sk-ant-") ? "sk-ant-…"
    : key?.startsWith("AIza") ? "AIza…" : key?.startsWith("AQ.") ? "AQ.…" : "sk-…";
  let out = key ? text.split(key).join(mask) : text;
  out = out.replace(/sk-or-[A-Za-z0-9._-]+/g, "sk-or-…");
  out = out.replace(/sk-ant-[A-Za-z0-9._-]+/g, "sk-ant-…");
  out = out.replace(/\bsk-[A-Za-z0-9._-]{16,}/g, "sk-…");
  out = out.replace(/\bAIza[A-Za-z0-9_-]{30,60}/g, "AIza…");
  out = out.replace(/\bAQ\.[A-Za-z0-9_.-]{20,160}/g, "AQ.…");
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
    if (!byokProviderOf(key)) {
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
