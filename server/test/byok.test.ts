import fs from "node:fs";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { env } from "../src/env.js";
import { buildApp } from "../src/index.js";
import {
  allowBurstOnly, byokKeyFrom, ByokError, isOpenRouterKey, scrubByok, withByok,
} from "../src/lib/byok.js";
import { MemoryLimiter, capsFor } from "../src/lib/limits.js";
import { withNearAI } from "../src/lib/privateai.js";
import { completeStreaming, endpointFor, resetCooldowns } from "../src/providers/openrouter.js";
import { testToken } from "./helpers.js";

/** Bring your own AI: a phone that sends its own OpenRouter key is answered
 *  on that key alone, spends none of the plan's runs (the minute's burst
 *  limit still holds), hears a clear code when OpenRouter refuses the key,
 *  and the key never reaches a log, a cooldown or a response. */

const KEY = "sk-or-v1-" + "ab12".repeat(16);
const OR_URL = "https://openrouter.ai/api/v1/chat/completions";

function sse(text: string): string {
  return `data: ${JSON.stringify({ choices: [{ delta: { content: text } }] })}\n\ndata: [DONE]\n\n`;
}

type Call = { url: string; auth: string; model: string };

describe("the key itself", () => {
  it("takes OpenRouter keys only", () => {
    expect(isOpenRouterKey(KEY)).toBe(true);
    expect(isOpenRouterKey("sk-or-v1-short")).toBe(true);
    expect(isOpenRouterKey("sk-ant-api03-abcdefghijkl")).toBe(false);
    expect(isOpenRouterKey("sk-or-")).toBe(false);
    expect(isOpenRouterKey(`${KEY} extra`)).toBe(false);
    expect(isOpenRouterKey(undefined)).toBe(false);
    expect(byokKeyFrom(`  ${KEY} `)).toBe(KEY);
    expect(byokKeyFrom([KEY, "other"])).toBe(KEY);
    expect(byokKeyFrom(undefined)).toBeNull();
    expect(byokKeyFrom("  ")).toBeNull();
  });

  it("is scrubbed from any text", () => {
    expect(withByok(KEY, () => scrubByok(`failed with ${KEY}!`))).toBe("failed with sk-or-…!");
    expect(scrubByok("401 for sk-or-v1-deadbeef")).toBe("401 for sk-or-…");
  });
});

describe("the model chain on a phone's own key", () => {
  const saved = { mockAI: env.mockAI, or: env.openrouterKey, gemini: env.geminiKey, fast: env.fastModels,
    near: env.nearAIKey, nearModels: env.nearAIModels };
  let calls: Call[] = [];
  let answer: (c: Call) => Response;

  beforeEach(() => {
    env.mockAI = false;
    env.openrouterKey = "glyf-or-key";
    env.geminiKey = "glyf-gemini-key";
    env.fastModels = ["gemini:gemini-3.5-flash-lite", "test/first", "test/second"];
    calls = [];
    answer = () => new Response(sse("Paris"), { status: 200 });
    resetCooldowns();
    vi.stubGlobal("fetch", vi.fn(async (url: string, init: { body: string; headers: Record<string, string> }) => {
      const call = { url, auth: init.headers.Authorization, model: (JSON.parse(init.body) as { model: string }).model };
      calls.push(call);
      return answer(call);
    }));
  });

  afterEach(() => {
    Object.assign(env, { mockAI: saved.mockAI, openrouterKey: saved.or, geminiKey: saved.gemini, fastModels: saved.fast,
      nearAIKey: saved.near, nearAIModels: saved.nearModels });
    vi.unstubAllGlobals();
    resetCooldowns();
  });

  const ask = () => completeStreaming("fast", [{ role: "user", content: "capital of France" }], { onToken: () => {} });

  it("routes OpenRouter ids to the person's key and skips Glyf's own providers", () => {
    withByok(KEY, () => {
      expect(endpointFor("test/first")).toMatchObject({ url: OR_URL, key: KEY, openrouter: true });
      expect(endpointFor("openrouter:openrouter/free")).toMatchObject({ key: KEY, model: "openrouter/free" });
      expect(endpointFor("gemini:gemini-3.5-flash-lite")).toBeNull();
    });
    // Without it, Glyf's keys as always.
    expect(endpointFor("test/first")?.key).toBe("glyf-or-key");
    expect(endpointFor("gemini:gemini-3.5-flash-lite")?.key).toBe("glyf-gemini-key");
  });

  it("answers on the person's key, the same chain minus Gemini", async () => {
    const res = await withByok(KEY, ask);
    expect(res.text).toBe("Paris");
    expect(calls).toEqual([{ url: OR_URL, auth: `Bearer ${KEY}`, model: "test/first" }]);
  });

  it("wins over private AI, which runs on Glyf's account", async () => {
    env.nearAIKey = "near-key";
    env.nearAIModels = ["nearai:test/private"];
    await withNearAI(() => withByok(KEY, ask));
    expect(calls.map(c => [c.url, c.model])).toEqual([[OR_URL, "test/first"]]);
  });

  it("stops at once with byok_invalid when OpenRouter refuses the key, and cools nothing for anyone else", async () => {
    answer = c => c.auth === `Bearer ${KEY}` ? new Response("{\"error\":\"User not found\"}", { status: 401 })
      : new Response(sse("Paris"), { status: 200 });
    const err = await withByok(KEY, ask).catch(e => e);
    expect(err).toBeInstanceOf(ByokError);
    expect(err).toMatchObject({ code: "byok_invalid", message: "Your AI key was refused" });
    expect(String(err.message)).not.toContain(KEY);
    expect(calls.map(c => c.model)).toEqual(["test/first"]);
    // Everyone else still starts at the top of the chain.
    calls = [];
    expect((await ask()).text).toBe("Paris");
    expect(calls.map(c => c.model)).toEqual(["gemini-3.5-flash-lite"]);
  });

  it("says byok_no_credit on 402", async () => {
    answer = () => new Response("{\"error\":\"Insufficient credits\"}", { status: 402 });
    await expect(withByok(KEY, ask)).rejects.toMatchObject({ code: "byok_no_credit",
      message: "Your AI account is out of credit" });
  });

  it("moves down the chain on anything else (a busy model)", async () => {
    answer = c => c.model === "test/first" ? new Response("busy", { status: 503 }) : new Response(sse("Paris"));
    const res = await withByok(KEY, ask);
    expect(res.model).toBe("test/second");
    expect(calls.every(c => c.auth === `Bearer ${KEY}`)).toBe(true);
  });
});

describe("the plan's allowance on a phone's own key", () => {
  it("spends the minute, never the day or week", async () => {
    const limits = new MemoryLimiter();
    const caps = capsFor("free", 2);
    for (let i = 0; i < 5; i++) expect(await allowBurstOnly(limits, "user:x", caps)).toEqual({ ok: true, remaining: 2 });
    expect(await limits.left("user:x", "week", 2)).toBe(2);
    // Free's burst is 8 a minute.
    for (let i = 0; i < 3; i++) await allowBurstOnly(limits, "user:x", caps);
    expect(await allowBurstOnly(limits, "user:x", caps)).toMatchObject({ ok: false, reason: "burst" });
  });
});

describe("POST /act with X-Glyf-OpenRouter-Key", () => {
  const saved = { runs: env.freeRunsPerDay, mockAI: env.mockAI, or: env.openrouterKey, gemini: env.geminiKey,
    fast: env.fastModels, smart: env.smartModels, suggest: env.suggestModels, answer: env.answerModels };
  afterEach(() => {
    Object.assign(env, { freeRunsPerDay: saved.runs, mockAI: saved.mockAI, openrouterKey: saved.or,
      geminiKey: saved.gemini, fastModels: saved.fast, smartModels: saved.smart, suggestModels: saved.suggest,
      answerModels: saved.answer });
    vi.unstubAllGlobals();
    resetCooldowns();
  });

  /** A tidy-up asks the model, so it is what a run counts. */
  const TIDY = "hey im late dont order without me";
  const as = (user: string, extra: Record<string, string> = {}) =>
    ({ authorization: `Bearer ${testToken(user)}`, ...extra });

  it("spends no run, while the plan's runs still count without it", async () => {
    env.freeRunsPerDay = 1;
    env.mockAI = true;
    const app = buildApp();
    const send = (headers: Record<string, string>) => app.inject({ method: "POST", url: "/act", headers,
      payload: { text: TIDY, deviceId: "byok-dev-00000001" } });
    for (let i = 0; i < 3; i++) {
      const res = await send(as("google:byok-runs", { "x-glyf-openrouter-key": KEY }));
      expect(res.statusCode).toBe(200);
      expect(res.json().remaining).toBe(1);
    }
    expect((await send(as("google:byok-runs"))).json().remaining).toBe(0);
    expect((await send(as("google:byok-runs"))).statusCode).toBe(429);
    // The plan is used up; the person's own AI still answers.
    expect((await send(as("google:byok-runs", { "x-glyf-openrouter-key": KEY }))).statusCode).toBe(200);
  });

  it("keeps the minute's burst limit", async () => {
    env.mockAI = true;
    const app = buildApp();
    const send = () => app.inject({ method: "POST", url: "/act",
      headers: as("google:byok-burst", { "x-glyf-openrouter-key": KEY }),
      payload: { text: TIDY, deviceId: "byok-dev-00000002" } });
    const codes: number[] = [];
    for (let i = 0; i < 9; i++) codes.push((await send()).statusCode);
    expect(codes.slice(0, 8).every(c => c === 200)).toBe(true);
    expect(codes[8]).toBe(429);
  });

  it("still needs a session, and refuses a header that isn't any provider's key", async () => {
    env.mockAI = true;
    const app = buildApp();
    const unsigned = await app.inject({ method: "POST", url: "/act", headers: { "x-glyf-openrouter-key": KEY },
      payload: { text: TIDY, deviceId: "byok-dev-00000003" } });
    expect(unsigned.statusCode).toBe(401);
    const wrong = await app.inject({ method: "POST", url: "/act",
      headers: as("google:byok-wrong", { "x-glyf-openrouter-key": "not-a-key-at-all" }),
      payload: { text: TIDY, deviceId: "byok-dev-00000003" } });
    expect(wrong.statusCode).toBe(400);
    expect(wrong.json()).toEqual({ ok: false, code: "byok_invalid", error: "Your AI key was refused" });
  });

  it("answers byok_invalid / byok_no_credit when OpenRouter refuses, and the key is in no log or reply", async () => {
    env.mockAI = false;
    env.openrouterKey = "glyf-or-key";
    env.geminiKey = "glyf-gemini-key";
    const chain = ["gemini:gemini-3.5-flash-lite", "test/first"];
    Object.assign(env, { fastModels: chain, smartModels: chain, suggestModels: chain, answerModels: chain });
    let status = 401;
    const seen: Call[] = [];
    vi.stubGlobal("fetch", vi.fn(async (url: string, init: { body: string; headers: Record<string, string> }) => {
      seen.push({ url, auth: init.headers.Authorization, model: (JSON.parse(init.body) as { model: string }).model });
      // A provider that echoes the key back in its error.
      return new Response(JSON.stringify({ error: { message: `bad key ${KEY}` } }), { status });
    }));

    // Everything written to stdout while it runs: pino writes with
    // fs.writeSync, anything else through process.stdout.
    let logged = "";
    const writeSync = fs.writeSync;
    const stdoutWrite = process.stdout.write.bind(process.stdout);
    (fs as { writeSync: unknown }).writeSync = (fd: number, buf: unknown, ...rest: unknown[]) => {
      if (fd === 1 || fd === 2) logged += String(buf);
      return (writeSync as (...a: unknown[]) => number)(fd, buf, ...rest);
    };
    process.stdout.write = ((chunk: unknown, ...rest: unknown[]) => {
      logged += String(chunk);
      return (stdoutWrite as (...a: unknown[]) => boolean)(chunk, ...rest);
    }) as typeof process.stdout.write;
    try {
      const app = buildApp();
      const send = (stream: boolean) => app.inject({ method: "POST", url: "/act",
        headers: as("google:byok-refused", { "x-glyf-openrouter-key": KEY }),
        payload: { text: TIDY, deviceId: "byok-dev-00000004", stream } });

      const refused = await send(false);
      expect(refused.statusCode).toBe(403);
      expect(refused.json()).toEqual({ ok: false, code: "byok_invalid", error: "Your AI key was refused" });
      // Only OpenRouter, only on their key: Gemini (Glyf's) was never asked.
      expect(seen.length).toBeGreaterThan(0);
      expect(seen.every(c => c.url === OR_URL && c.auth === `Bearer ${KEY}`)).toBe(true);

      const streamed = await send(true);
      expect(streamed.body).toContain("event: error");
      expect(streamed.body).toContain("\"code\":\"byok_invalid\"");

      status = 402;
      const broke = await send(false);
      expect(broke.statusCode).toBe(402);
      expect(broke.json()).toEqual({ ok: false, code: "byok_no_credit", error: "Your AI account is out of credit" });

      for (const res of [refused, streamed, broke]) {
        expect(res.body).not.toContain(KEY);
        expect(JSON.stringify(res.headers)).not.toContain(KEY);
      }
    } finally {
      (fs as { writeSync: unknown }).writeSync = writeSync;
      process.stdout.write = stdoutWrite;
    }
    // Something was logged (the failed runs), and none of it holds the key.
    expect(logged.length).toBeGreaterThan(0);
    expect(logged).not.toContain(KEY);
    expect(logged).not.toContain(KEY.slice(6));
  });
});

describe("any provider's key (16 Dec 2026)", () => {
  it("tells OpenRouter, Anthropic, OpenAI and Gemini keys apart, and nothing else is a key", async () => {
    const { byokProviderOf } = await import("../src/lib/byok.js");
    expect(byokProviderOf("sk-or-v1-" + "a".repeat(64))).toBe("openrouter");
    expect(byokProviderOf("sk-ant-api03-" + "b".repeat(40))).toBe("anthropic");
    expect(byokProviderOf("sk-proj-" + "c".repeat(48))).toBe("openai");
    expect(byokProviderOf("AIza" + "d".repeat(35))).toBe("gemini");
    expect(byokProviderOf("AQ.Ab8RN6" + "e".repeat(44))).toBe("gemini");
    for (const bad of ["", "hello", "sk-short", "AIzashort", 42, null]) expect(byokProviderOf(bad)).toBeNull();
  });

  it("a direct key is answered by that provider's own model and by nothing of Glyf's", async () => {
    const { withByok, DIRECT_PROVIDERS } = await import("../src/lib/byok.js");
    const { endpointFor } = await import("../src/providers/openrouter.js");
    const key = "sk-ant-api03-" + "b".repeat(40);
    withByok(key, () => {
      const ep = endpointFor(`byok:${DIRECT_PROVIDERS.anthropic.fast}`);
      expect(ep).toMatchObject({ url: DIRECT_PROVIDERS.anthropic.url, key, model: "claude-haiku-5-5", openrouter: false });
      // Glyf's own Gemini key is never used for this request.
      expect(endpointFor("gemini:gemini-3.5-flash-lite")).toBeNull();
    });
  });

  it("keeps every provider's keys out of text that might be logged", async () => {
    const { scrubByok } = await import("../src/lib/byok.js");
    const text = `a sk-ant-api03-${"b".repeat(40)} b sk-proj-${"c".repeat(48)} c AIza${"d".repeat(35)} d AQ.Ab8RN6${"e".repeat(44)}`;
    const out = scrubByok(text);
    expect(out).not.toMatch(/b{10}|c{10}|d{10}|e{10}/);
  });
});
