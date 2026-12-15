import { generateKeyPairSync } from "node:crypto";
import { describe, expect, it } from "vitest";
import Fastify from "fastify";
import { Guard, PAID_ROUTES, PLAN_REQUIRED, isPaidRoute } from "../src/lib/guard.js";
import { MemoryLimiter, type Plan } from "../src/lib/limits.js";
import { meterRoutes } from "../src/routes/meter.js";
import { TICKET_TTL_MS, publicKeyOf, readTicket, signTicket, ticketKeyFromEnv } from "../src/lib/planTicket.js";
import { Users } from "../src/lib/users.js";
import { buildApp } from "../src/index.js";
import { env } from "../src/env.js";
import { testToken } from "./helpers.js";

const { privateKey } = generateKeyPairSync("ec", { namedCurve: "prime256v1" });
const pub = publicKeyOf(privateKey);

/** A Users whose database says `plan` for everyone signed in. */
function usersOn(plan: Plan): Users {
  const u = new Users();
  Object.defineProperty(u, "enabled", { get: () => true });
  u.plan = async () => plan;
  return u;
}

function guardOn(plan: Plan) {
  return new Guard({ limits: new MemoryLimiter(), freePerDay: 10, users: usersOn(plan),
    verify: async t => (t === "good" ? "google:someone" : null) });
}

describe("plan ticket (server is the truth, 15 Dec 2026)", () => {
  it("reads back what it signed, for that phone only", () => {
    const t = signTicket(privateKey, "plus", "phone-a", 1_000);
    expect(readTicket(pub, t, "phone-a", 2_000)).toMatchObject({ p: "plus", d: "phone-a" });
    expect(readTicket(pub, t, "phone-b", 2_000)).toBeNull();
  });

  it("runs out", () => {
    const t = signTicket(privateKey, "max", "phone-a", 0);
    expect(readTicket(pub, t, "phone-a", TICKET_TTL_MS - 1)).not.toBeNull();
    expect(readTicket(pub, t, "phone-a", TICKET_TTL_MS)).toBeNull();
  });

  it("a changed plan or another key's signature is refused", () => {
    const t = signTicket(privateKey, "free", "phone-a", 0);
    const [head, sig] = t.split(".");
    const body = JSON.parse(Buffer.from(head, "base64url").toString());
    const forged = Buffer.from(JSON.stringify({ ...body, p: "max" })).toString("base64url");
    expect(readTicket(pub, `${forged}.${sig}`, "phone-a", 1)).toBeNull();
    const other = generateKeyPairSync("ec", { namedCurve: "prime256v1" }).privateKey;
    expect(readTicket(pub, signTicket(other, "max", "phone-a", 0), "phone-a", 1)).toBeNull();
    expect(readTicket(pub, "nonsense", "phone-a", 1)).toBeNull();
  });

  it("takes the key from env, one-line \\n form included, and only a P-256 one", () => {
    const pem = privateKey.export({ type: "pkcs8", format: "pem" }).toString();
    expect(ticketKeyFromEnv(pem)).not.toBeNull();
    expect(ticketKeyFromEnv(pem.replace(/\n/g, "\\n"))).not.toBeNull();
    expect(ticketKeyFromEnv("")).toBeNull();
    const ed = generateKeyPairSync("ed25519").privateKey.export({ type: "pkcs8", format: "pem" }).toString();
    expect(ticketKeyFromEnv(ed)).toBeNull();
  });

  it("/meter signs the database's plan, not anything the phone says", async () => {
    const app = Fastify();
    meterRoutes(app, guardOn("plus"), { ticketKey: privateKey });
    const res = await app.inject({ method: "GET", url: "/meter/phone-a?plan=max",
      headers: { authorization: "Bearer good" } });
    const body = res.json();
    expect(body.plan).toBe("plus");
    expect(readTicket(pub, body.ticket, "phone-a")?.p).toBe("plus");
    const anon = (await app.inject({ method: "GET", url: "/meter/phone-a" })).json();
    expect(readTicket(pub, anon.ticket, "phone-a")?.p).toBe("free");
  });

  it("/meter without a key still answers, with no ticket", async () => {
    const app = Fastify();
    meterRoutes(app, guardOn("max"), { ticketKey: null });
    const body = (await app.inject({ method: "GET", url: "/meter/phone-a",
      headers: { authorization: "Bearer good" } })).json();
    expect(body.plan).toBe("max");
    expect(body.ticket).toBeUndefined();
  });
});

describe("paid routes ask the database", () => {
  it("names the paid tools' routes and nothing public", () => {
    for (const url of ["/search", "/search/photo", "/search/staticmap", "/flash/quote", "/uniswap/swap",
      "/near/quote", "/near/submit", "/near/earn/vaults"]) expect(isPaidRoute(url), url).toBe(true);
    for (const url of ["/searchx", "/pay/:id", "/pay/:id/quote", "/scheduling/book", "/market/card",
      "/rates/token", "/meter/:deviceId", "/billing/crypto/request", "/near/requests", "/wallet/rpc"])
      expect(isPaidRoute(url), url).toBe(false);
    expect(PAID_ROUTES.length).toBeGreaterThan(0);
  });

  it("guard.paid is the database's plan", async () => {
    const req = (auth?: string) => ({ headers: auth ? { authorization: auth } : {} }) as never;
    expect(await guardOn("plus").paid(req("Bearer good"))).toBe(true);
    expect(await guardOn("free").paid(req("Bearer good"))).toBe(false);
    expect(await guardOn("max").paid(req())).toBe(false);
    expect(await guardOn("max").paid(req("Bearer forged"))).toBe(false);
  });

  it("a free account hears 402 plan_required on a paid route", async () => {
    const was = env.lockPaidRoutes;
    env.lockPaidRoutes = true;
    try {
      const app = buildApp();
      const res = await app.inject({ method: "POST", url: "/search",
        headers: { authorization: `Bearer ${testToken()}` }, payload: { q: "coffee", deviceId: "x" } });
      expect(res.statusCode).toBe(402);
      expect(res.json()).toEqual(PLAN_REQUIRED);
    } finally {
      env.lockPaidRoutes = was;
    }
  });
});
