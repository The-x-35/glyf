import Fastify from "fastify";
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { Feedback } from "../src/lib/feedback.js";
import { MAX_REQUIRED } from "../src/lib/guard.js";
import { MemoryLimiter, type Plan } from "../src/lib/limits.js";
import { FEEDBACK_PER_DAY, FEEDBACK_PER_MINUTE, feedbackRoutes } from "../src/routes/feedback.js";
import type { SqlQuery } from "../src/lib/users.js";
import { Users } from "../src/lib/users.js";
import { buildApp } from "../src/index.js";
import { testToken } from "./helpers.js";

/** Talk to us (19 Dec 2026): Max's direct line to the team, stored in
 *  glyf_feedback with the account's email and priority; 402 below Max. */

function memoryDb(fail = false) {
  const rows: unknown[][] = [];
  const statements: string[] = [];
  const sql: SqlQuery = async (text, params = []) => {
    const t = text.replace(/\s+/g, " ").trim();
    statements.push(t);
    if (/^create\b/i.test(t)) return [];
    if (t.startsWith("insert into glyf_feedback")) {
      if (fail) throw new Error("db down");
      rows.push(params as unknown[]);
      return [];
    }
    throw new Error(`unexpected sql: ${t}`);
  };
  return { sql, rows, statements };
}

function app(plan: Plan, feedback: Feedback, opts: { user?: string | null; now?: () => Date } = {}) {
  const a = Fastify();
  const user = opts.user === undefined ? "google:max-member" : opts.user;
  a.addHook("onRequest", async req => { if (user) req.glyfUser = user; });
  feedbackRoutes(a, { guard: { plan: async () => plan }, feedback, limits: new MemoryLimiter(), now: opts.now });
  return a;
}

const message = { text: "  The translate bar is slow on my phone  ", deviceId: "device-12345678",
  platform: "ios", appVersion: "1.0.0 (23)" };

describe("POST /feedback (Talk to us)", () => {
  it("keeps a Max member's message with their plan, email and priority", async () => {
    const db = memoryDb();
    const res = await app("max", new Feedback(db.sql)).inject({ method: "POST", url: "/feedback", payload: message });
    expect(res.statusCode).toBe(200);
    expect(res.json()).toEqual({ ok: true });
    expect(db.rows).toEqual([["google:max-member", "max", "The translate bar is slow on my phone",
      "device-12345678", "ios", "1.0.0 (23)", true]]);
    // The email comes from the account's row, not from the phone.
    const insert = db.statements.find(s => s.startsWith("insert into glyf_feedback"))!;
    expect(insert).toContain("(select email from glyf_users where user_id = $1)");
    expect(db.statements.some(s => s.startsWith("create table if not exists glyf_feedback"))).toBe(true);
  });

  it("is Max's: free and Plus hear 402 plan_required and nothing is kept", async () => {
    for (const plan of ["free", "plus"] as const) {
      const db = memoryDb();
      const res = await app(plan, new Feedback(db.sql)).inject({ method: "POST", url: "/feedback", payload: message });
      expect(res.statusCode, plan).toBe(402);
      expect(res.json()).toEqual(MAX_REQUIRED);
      expect(res.json().code).toBe("plan_required");
      expect(db.rows).toHaveLength(0);
    }
  });

  it("needs words, and not a book", async () => {
    const db = memoryDb();
    const a = app("max", new Feedback(db.sql));
    for (const text of ["", "   ", "x".repeat(4001)]) {
      expect((await a.inject({ method: "POST", url: "/feedback", payload: { text } })).statusCode).toBe(400);
    }
    expect((await a.inject({ method: "POST", url: "/feedback", payload: { text: "x".repeat(4000) } })).statusCode)
      .toBe(200);
    expect(db.rows).toHaveLength(1);
  });

  it("takes a few a minute and a day's worth, then asks them to wait", async () => {
    const db = memoryDb();
    let t = new Date("2026-12-19T10:00:00Z");
    const a = app("max", new Feedback(db.sql), { now: () => t });
    const send = () => a.inject({ method: "POST", url: "/feedback", payload: { text: "hi" } });
    for (let i = 0; i < FEEDBACK_PER_MINUTE; i++) expect((await send()).statusCode).toBe(200);
    expect((await send()).statusCode).toBe(429);
    // Minutes later: the rest of the day's.
    for (let m = 1; db.rows.length < FEEDBACK_PER_DAY; m++) {
      t = new Date(Date.parse("2026-12-19T10:00:00Z") + m * 60_000);
      await send();
    }
    t = new Date("2026-12-19T12:00:00Z");
    expect((await send()).statusCode).toBe(429);
    t = new Date("2026-12-20T09:00:00Z");
    expect((await send()).statusCode).toBe(200);
  });

  it("says so when it can't be kept, and is fine with no database (a local run)", async () => {
    expect((await app("max", new Feedback(memoryDb(true).sql))
      .inject({ method: "POST", url: "/feedback", payload: message })).statusCode).toBe(503);
    expect((await app("max", new Feedback(undefined))
      .inject({ method: "POST", url: "/feedback", payload: message })).json()).toEqual({ ok: true });
  });

  it("is behind the sign-in gate in the real app, and asks the database for the plan", async () => {
    const unsigned = await buildApp().inject({ method: "POST", url: "/feedback", payload: message });
    expect(unsigned.statusCode).toBe(401);
    // Signed in, with no database: free, so 402.
    const free = await buildApp().inject({ method: "POST", url: "/feedback",
      headers: { authorization: `Bearer ${testToken()}` }, payload: message });
    expect(free.statusCode).toBe(402);
    const users = new Users();
    Object.defineProperty(users, "enabled", { get: () => true });
    users.plan = async () => "max";
    const max = await buildApp(undefined, { users }).inject({ method: "POST", url: "/feedback",
      headers: { authorization: `Bearer ${testToken()}` }, payload: message });
    expect(max.statusCode).toBe(200);
  });
});

describe("shared/plans/features.json's Max list", () => {
  it("names what only Max gets: own AI, Talk to us, early access", () => {
    const file = JSON.parse(readFileSync(new URL("../../shared/plans/features.json", import.meta.url), "utf8"));
    expect(file.max).toEqual(["byok", "talkToUs", "earlyAccess"]);
  });
});
