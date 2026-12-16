import { env } from "../env.js";
import { createHash } from "node:crypto";
import { aiContext, noteNearAI, sha256 } from "../lib/privateai.js";
import { byokCodeFor, ByokError, byokKey, byokProvider, DIRECT_PROVIDERS, noteByokRefusal } from "../lib/byok.js";
import { KEEP_PLACEHOLDERS, SecretVault } from "../lib/secrets.js";

/** §8: OpenRouter, backend only, OpenAI-compatible, streamed — plus any
 *  OpenAI-compatible provider named by a prefix in the model chain. */

export interface Endpoint {
  url: string;
  key: string;
  model: string;
  openrouter: boolean;
}

/** OpenAI-compatible providers a model chain can name by prefix. */
const PROVIDERS: Record<string, { url: string; key: () => string }> = {
  groq: { url: "https://api.groq.com/openai/v1/chat/completions", key: () => env.groqKey },
  gemini: { url: "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions", key: () => env.geminiKey },
  mistral: { url: "https://api.mistral.ai/v1/chat/completions", key: () => env.mistralKey },
  inception: { url: "https://api.inceptionlabs.ai/v1/chat/completions", key: () => env.inceptionKey },
  cerebras: { url: "https://api.cerebras.ai/v1/chat/completions", key: () => env.cerebrasKey },
  // NEAR AI Cloud: open models in TEEs, each answer signed (lib/privateai.ts
  // says who is sent here).
  nearai: { url: "https://cloud-api.near.ai/v1/chat/completions", key: () => env.nearAIKey },
};

/** "groq:<model>", "gemini:<model>", … go to that provider; everything else
 *  is an OpenRouter id (which may itself contain ":free"). A provider without
 *  a key is skipped, so the chain falls through to the next model. */
export function endpointFor(spec: string): Endpoint | null {
  const colon = spec.indexOf(":");
  const prefix = colon > 0 ? spec.slice(0, colon) : "";
  const rest = colon > 0 ? spec.slice(colon + 1) : "";
  const provider = PROVIDERS[prefix];
  // A phone that brought its own OpenRouter key (lib/byok.ts) is answered on
  // that key and nothing else: Glyf's own providers are skipped.
  const own = byokKey();
  // A person's own OpenAI, Anthropic or Gemini key: that provider, that key.
  if (prefix === "byok" && rest) {
    const direct = own ? DIRECT_PROVIDERS[byokProvider() as keyof typeof DIRECT_PROVIDERS] : undefined;
    return direct && own ? { url: direct.url, key: own, model: rest, openrouter: false } : null;
  }
  if (provider && rest) {
    if (own) return null;
    const key = provider.key();
    return key ? { url: provider.url, key, model: rest, openrouter: false } : null;
  }
  const model = prefix === "openrouter" && rest ? rest : spec;
  const key = own ?? env.openrouterKey;
  return key ? { url: "https://openrouter.ai/api/v1/chat/completions",
    key, model, openrouter: true } : null;
}

const createSha256 = () => createHash("sha256");
const isNearAI = (ep: Endpoint) => ep.url.startsWith("https://cloud-api.near.ai/");

/** "fast" answers someone holding space, "smart" builds and rewrites at
 *  length, and "suggest" reads a pause in typing for the strip's chip: a
 *  read nobody asked for, so it has its own small, cheap chain. */
export type Tier = "fast" | "smart" | "suggest" | "answer";

function chainFor(tier: Tier): string[] {
  // A phone that asked for private AI gets NEAR AI and nothing else: falling
  // through to another provider would send its typing somewhere it said no
  // to. Without a NEAR AI key the ask is ignored, so nothing breaks before
  // one is set.
  // A phone's own OpenRouter key wins over private AI: NEAR AI runs on
  // Glyf's account, and this request is on theirs.
  if (aiContext()?.near && env.nearAIKey && !byokKey()) return tier === "smart" ? env.nearAISmartModels : env.nearAIModels;
  // A direct provider key (not OpenRouter) is answered by that provider's
  // own fast model, and by nothing else.
  const own = byokProvider();
  if (own && own !== "openrouter") {
    const d = DIRECT_PROVIDERS[own];
    return [`byok:${tier === "smart" ? d.smart : d.fast}`];
  }
  return tier === "smart" ? env.smartModels : tier === "suggest" ? env.suggestModels
    : tier === "answer" ? env.answerModels : env.fastModels;
}

/** Per-model request settings. Reasoning models think before the first
 *  token unless told not to — seconds a keyboard can't spend — and some put
 *  that thinking into the answer text. */
export function requestOptions(ep: Endpoint, tier: Tier): Record<string, unknown> {
  const opts: Record<string, unknown> = { max_tokens: tier === "suggest" ? 200 : tier === "fast" ? 1500 : 4000 };
  const quick = tier !== "smart";
  const id = ep.model.toLowerCase();
  if (tier === "suggest") {
    // A few words of JSON, the same every time.
    opts.temperature = 0;
  }
  // Every tier, only to providers that neither keep nor train on what they
  // are sent: it is someone's typing (the privacy policy says so, and
  // Google's OAuth review asked, 2026-10-01).
  if (ep.openrouter) opts.provider = { data_collection: "deny" };
  if (isNearAI(ep)) {
    // Qwen and GLM think first unless told not to (vLLM's chat template).
    opts.chat_template_kwargs = { enable_thinking: false };
    return opts;
  }
  if (ep.openrouter) {
    // Hybrid models (Qwen 3.7 Flash, DeepSeek V4 Flash, Ling) think first
    // unless told not to: measured, a rewrite took 16 s and ten times the
    // tokens. Every tier turns thinking off, the Builder too (it makes valid
    // glyfs without it, in about 2 s). OpenRouter's own routers
    // (openrouter/free) can land on a model that must think, so there it is
    // only kept out of the answer.
    opts.reasoning = id.includes("gpt-oss")
      ? { effort: quick ? "low" : "medium", exclude: true }
      : !id.startsWith("openrouter/") ? { enabled: false } : { exclude: true };
    return opts;
  }
  if (id.includes("gpt-oss")) {
    opts.reasoning_effort = quick ? "low" : "medium";
  } else if (ep.url.includes("groq.com") && id.includes("qwen")) {
    // Groq returns Qwen's thinking as raw <think> text otherwise.
    opts.reasoning_effort = "none";
  } else if (ep.url.includes("googleapis.com") && /gemini-[\d.]+-(flash|pro)(?!-lite)/.test(id)) {
    // Gemini's full flash/pro models think first; the lite ones don't take the
    // option at all (400 Invalid argument), so never send it to them.
    opts.reasoning_effort = quick ? "none" : "low";
  }
  return opts;
}

/** A model that just hit its rate limit is skipped until it recovers, so an
 *  exhausted free quota doesn't cost every request a failed round trip. */
const coolingUntil = new Map<string, number>();

export function noteRateLimited(model: string, retryAfter: string | null, now = Date.now()): void {
  const seconds = Number(retryAfter);
  const wait = Number.isFinite(seconds) && seconds > 0 ? Math.min(seconds, 600) : 60;
  coolingUntil.set(model, now + wait * 1000);
}

/** Models ready now, in chain order; if every one is cooling, try them all. */
export function readyModels(models: string[], now = Date.now()): string[] {
  const ready = models.filter(m => (coolingUntil.get(m) ?? 0) <= now);
  return ready.length > 0 ? ready : models;
}

export function resetCooldowns(): void {
  coolingUntil.clear();
}

/** How long a model gets to start answering before the next one is tried.
 *  A suggestion that comes late comes after the message has gone. */
export const FIRST_BYTE_MS: Record<Tier, number> = { fast: 4000, smart: 20000, suggest: 2500, answer: 4000 };

/** NEAR AI's private models start slower than OpenRouter's (a TEE, fewer
 *  replicas). */
export const NEARAI_FIRST_BYTE_MS = 8000;

/** The last model in a chain gets this long to start (and between chunks). */
export const LAST_FIRST_BYTE_MS = 15000;

export interface StreamHandlers {
  onToken: (t: string) => void;
  signal?: AbortSignal;
  /** For callers that wait for the whole reply (nothing is streamed to a
   *  person): a model that goes quiet this long mid-answer is dropped for
   *  the next one instead of holding the reply hostage. */
  stallMs?: number;
  /** A model that had started answering was dropped for the next one: what
   *  it streamed so far is void, and the next model starts over. */
  onRestart?: () => void;
  /** A fact asked for is answered the same way every time: 0 kept "France
   *  won the 2022 World Cup" from coming back one run in several. */
  temperature?: number;
  /** Caps the reply below the tier's own max_tokens (the health check's
   *  one-word probe). */
  maxTokens?: number;
}

/** One model in the chain that did not answer, and why: an HTTP status, or
 *  "no-key", "slow", "empty", "classifier", an error name. */
export type Attempt = { model: string; status: number | string };

export class ModelExhaustedError extends Error {
  constructor(public attempts: Attempt[]) {
    super(`all models failed: ${attempts.map(a => `${a.model}(${a.status})`).join(", ")}`);
  }
}

/**
 * §8.3 ModelRouter: walk the fallback chain; a model that answers wins.
 * Returns the full text; tokens stream through `onToken` as they arrive.
 *
 * Every model call goes through here, so this is where card numbers, codes,
 * passwords and keys are swapped for placeholders (lib/secrets.ts) and put
 * back into the reply: no model ever reads one.
 */
export async function completeStreaming(
  tier: Tier,
  messages: { role: string; content: string }[],
  handlers: StreamHandlers,
): Promise<{ text: string; model: string; attempts: Attempt[] }> {
  const vault = new SecretVault();
  const safe = messages.map(m => ({ role: m.role, content: vault.mask(m.content) }));
  if (vault.count > 0) {
    const last = safe.length - 1;
    safe[last] = { ...safe[last], content: safe[last].content + KEEP_PLACEHOLDERS };
  }
  const stream = vault.restoringStream(handlers.onToken);
  const res = await completeMasked(tier, safe, { ...handlers, onToken: stream.push,
    onRestart: () => { stream.reset(); handlers.onRestart?.(); } });
  stream.flush();
  return { text: vault.restore(res.text), model: res.model, attempts: res.attempts ?? [] };
}

/** What a model is actually sent: messages with nothing private left in them. */
export let lastOutboundForTests: { role: string; content: string }[] = [];

async function completeMasked(
  tier: Tier,
  messages: { role: string; content: string }[],
  handlers: StreamHandlers,
): Promise<{ text: string; model: string; attempts?: Attempt[] }> {
  if (process.env.VITEST) lastOutboundForTests = messages;
  if (env.mockAI) {
    return mockStream(messages, handlers);
  }
  // Cooldowns are about Glyf's own keys: a phone on its own key tries the
  // whole chain, and its refusals never cool a model for anyone else.
  const own = byokKey() !== null;
  const models = own ? chainFor(tier) : readyModels(chainFor(tier));
  const attempts: Attempt[] = [];

  // Whether the model being tried has put anything in front of the person:
  // if it then fails, they are told to discard it before the next one starts.
  let spoke = false;
  const forward = (t: string) => {
    spoke = true;
    handlers.onToken(t);
  };
  const dropped = () => {
    if (spoke) handlers.onRestart?.();
    spoke = false;
  };
  for (const [index, model] of models.entries()) {
    // The last model has nobody to hand over to: it gets time to answer
    // rather than a quick give-up (Gemini straight from Google can take
    // 10 s or more to start when busy).
    const last = index === models.length - 1;
    const ep = endpointFor(model);
    if (!ep) {
      attempts.push({ model, status: "no-key" });
      continue;
    }
    // A model that has not started answering in a few seconds is stuck (a
    // queue, a silent rate limit): someone is holding the space bar, so move
    // on to the next one rather than wait it out.
    const attempt = new AbortController();
    let stallTimer: ReturnType<typeof setTimeout> | undefined;
    const firstByte = isNearAI(ep) ? Math.max(FIRST_BYTE_MS[tier], NEARAI_FIRST_BYTE_MS) : FIRST_BYTE_MS[tier];
    const stuck = setTimeout(() => attempt.abort(), last ? Math.max(firstByte, LAST_FIRST_BYTE_MS) : firstByte);
    const onAbort = () => attempt.abort();
    handlers.signal?.addEventListener("abort", onAbort);
    // The exact bytes sent: NEAR AI signs their hash.
    const body = JSON.stringify({ model: ep.model, messages, stream: true, ...requestOptions(ep, tier),
      ...(handlers.temperature !== undefined ? { temperature: handlers.temperature } : {}),
      ...(handlers.maxTokens !== undefined ? { max_tokens: handlers.maxTokens } : {}) });
    try {
      const res = await fetch(ep.url, {
        method: "POST",
        headers: {
          Authorization: `Bearer ${ep.key}`,
          "Content-Type": "application/json",
          ...(ep.openrouter ? { "HTTP-Referer": "https://tryglyf.com", "X-Title": "Glyf" } : {}),
        },
        body,
        signal: attempt.signal,
      });
      clearTimeout(stuck);
      if (handlers.stallMs) {
        // Re-armed on every chunk below; fires only if the stream goes quiet.
        stallTimer = setTimeout(() => attempt.abort(), last ? Math.max(handlers.stallMs, LAST_FIRST_BYTE_MS) : handlers.stallMs);
      }
      if (!res.ok || !res.body) {
        if (own) {
          // The person's key refused or out of credit: every other model
          // would answer the same, so say so now.
          const code = byokCodeFor(res.status);
          if (code) {
            noteByokRefusal(code);
            throw new ByokError(code);
          }
          attempts.push({ model, status: res.status });
          continue;
        }
        if (res.status === 429) noteRateLimited(model, res.headers.get("retry-after"));
        // A key the provider refuses won't work on the next request either:
        // skip that model for ten minutes rather than pay a round trip each time.
        if (res.status === 401 || res.status === 402 || res.status === 403) noteRateLimited(model, "600");
        attempts.push({ model, status: res.status });
        continue;
      }
      const gate = new VerdictGate(forward);
      const near = isNearAI(ep) ? { hash: createSha256(), chatId: "" } : null;
      const text = await drainSSE(res.body, { ...handlers, onToken: t => gate.push(t) }, () => {
        if (!handlers.stallMs) return;
        clearTimeout(stallTimer);
        stallTimer = setTimeout(() => attempt.abort(), last ? Math.max(handlers.stallMs, LAST_FIRST_BYTE_MS) : handlers.stallMs);
      }, near ? { onBytes: b => near.hash.update(b), onObject: o => { if (!near.chatId && typeof o.id === "string") near.chatId = o.id; } }
        : undefined);
      if (text.trim().length === 0) {
        attempts.push({ model, status: "empty" });
        dropped();
        continue;
      }
      if (gate.finish(text)) {
        // A router picked a moderation model: its verdict is not an answer,
        // and none of it reached the client — try the next model.
        attempts.push({ model, status: "classifier" });
        dropped();
        continue;
      }
      if (near && near.chatId) {
        noteNearAI({ chatId: near.chatId, model: ep.model, requestHash: sha256(body),
          responseHash: near.hash.digest("hex"), at: Date.now() });
      }
      return { text, model, attempts };
    } catch (err) {
      if (handlers.signal?.aborted || err instanceof ByokError) throw err;
      attempts.push({ model, status: attempt.signal.aborted ? "slow" : (err as Error).name || "error" });
      dropped();
    } finally {
      clearTimeout(stuck);
      clearTimeout(stallTimer);
      handlers.signal?.removeEventListener("abort", onAbort);
    }
  }
  throw new ModelExhaustedError(attempts);
}

/** Free routers ("openrouter/free") can land on content-safety classifiers,
 *  which answer any prompt with a verdict like "User Safety: safe". */
export function isClassifierVerdict(text: string): boolean {
  return /^\s*(user|agent|response|prompt)\s+safety\s*:/i.test(text)
    || /^\s*(safe|unsafe)\s*$/i.test(text);
}

/** Holds back the first few tokens until it is clear the model is answering
 *  rather than classifying, so a verdict never streams to the keyboard. */
export class VerdictGate {
  private buffer = "";
  private decided = false;
  private verdict = false;
  private static readonly WINDOW = 24;

  constructor(private readonly forward: (t: string) => void) {}

  push(token: string): void {
    if (this.decided) {
      if (!this.verdict) this.forward(token);
      return;
    }
    this.buffer += token;
    if (this.buffer.trimStart().length >= VerdictGate.WINDOW) this.decide(this.buffer);
  }

  /** Call when the stream ends; returns true when the reply was a verdict. */
  finish(full: string): boolean {
    if (!this.decided) this.decide(full);
    return this.verdict;
  }

  private decide(text: string): void {
    this.decided = true;
    this.verdict = isClassifierVerdict(text);
    if (!this.verdict && this.buffer) this.forward(this.buffer);
    this.buffer = "";
  }
}

/** For NEAR AI: every byte as it came (its signature covers their hash) and
 *  each parsed chunk (the chat id rides in them). */
interface RawTap {
  onBytes(bytes: Uint8Array): void;
  onObject(obj: Record<string, unknown>): void;
}

async function drainSSE(
  body: ReadableStream<Uint8Array>,
  handlers: StreamHandlers,
  onChunk: () => void = () => {},
  tap?: RawTap,
): Promise<string> {
  const reader = body.getReader();
  const decoder = new TextDecoder();
  let buffer = "";
  let text = "";
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    onChunk();
    tap?.onBytes(value);
    buffer += decoder.decode(value, { stream: true });
    let idx: number;
    while ((idx = buffer.indexOf("\n")) >= 0) {
      const line = buffer.slice(0, idx).trim();
      buffer = buffer.slice(idx + 1);
      if (!line.startsWith("data:")) continue;
      const payload = line.slice(5).trim();
      // NEAR AI's hash covers the whole stream, so it is read to the end.
      if (payload === "[DONE]") {
        if (tap) continue;
        return text;
      }
      try {
        const obj = JSON.parse(payload);
        tap?.onObject(obj);
        const delta: string = obj.choices?.[0]?.delta?.content ?? "";
        if (delta) {
          text += delta;
          handlers.onToken(delta);
        }
      } catch {
        /* keep-alive comments etc. */
      }
    }
  }
  return text;
}

/** §8.4 MOCK_AI: deterministic, offline, burns zero quota. */
async function mockStream(
  messages: { role: string; content: string }[],
  handlers: StreamHandlers,
): Promise<{ text: string; model: string }> {
  const user = messages.filter(m => m.role === "user").map(m => m.content).join("\n");
  const tagMatch = user.match(/^\[\[(.+?)\]\]/m);
  const tag = tagMatch ? tagMatch[1] : "run";
  const input = user.split("\n").slice(-1)[0]?.slice(0, 140) ?? "";
  // A rewrite asks for JSON, one key per style; the mock keeps that shape
  // (a plain echo would be the model talking about the message, which the
  // real path rightly refuses to offer).
  const text = tag === "act.rewrite.options"
    ? JSON.stringify({ basic: input, work: `MOCK professional: ${input}`, shorter: `MOCK shorter: ${input}` })
    : `MOCK ${tag}: ${input}`;
  for (const word of text.split(/(?<= )/)) {
    if (handlers.signal?.aborted) break;
    handlers.onToken(word);
    await new Promise(r => setTimeout(r, 12));
  }
  return { text, model: "mock" };
}
