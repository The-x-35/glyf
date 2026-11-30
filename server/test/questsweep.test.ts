import { readFileSync } from "node:fs";
import Fastify from "fastify";
import { describe, expect, it } from "vitest";
import type { Rpc } from "../src/lib/cryptopay.js";
import { isOpen } from "../src/lib/protect.js";
import { QuestClaims } from "../src/lib/quests.js";
import { QuestLedger, questWeekStart } from "../src/lib/questsweep.js";
import { Users, type SqlQuery } from "../src/lib/users.js";
import { makeQuestSweep, questRoutes } from "../src/routes/quests.js";
import { walletRoutes } from "../src/routes/wallet.js";

const VAULT_ATA = "3RJbGfjTaqXR7BZsZkqhobBYkVZAbxgwkFs2GNP92zKr";
const PAYER = "J3fqk2g6PY6hV2LBkBiN99pGjSdSgcZcbPYekTpNPt2e";
const OTHER = "8Mah2rGs3teiMDyKF1iiaPeTMGs86dy2hZM1gyEfr8F6";
const SIG = "4rXcSuGEWy656K3CUAmxko8uZECpToY4HD5uFzfcqsp6jBuLdeskk23hn7EjHcNGYUKdQ8hF6RpDW5Et5sCFsVP8";
const PLAIN = SIG.slice(0, -1) + "9";
const real = JSON.parse(readFileSync(new URL("./fixtures/magicblock-private-payment.json", import.meta.url), "utf8"));
const sgtMint = JSON.parse(readFileSync(new URL("./fixtures/seeker-genesis-mint.json", import.meta.url), "utf8"));
const SGT = "5mXbkqKz883aufhAsx3p5Z1NcvD2ppZbdTTznM6oUKLj";

/** Monday 30 Nov 2026, 10:00 UTC. */
const MON = Date.UTC(2026, 10, 30, 10);
const MIN = 60_000;

describe("questWeekStart", () => {
  it("is the last Friday 08:00 UTC, when MagicQuests pays out", () => {
    expect(new Date(questWeekStart(MON)).toISOString()).toBe("2026-11-27T08:00:00.000Z");
    expect(new Date(questWeekStart(Date.UTC(2026, 11, 4, 7, 59))).toISOString()).toBe("2026-11-27T08:00:00.000Z");
    expect(new Date(questWeekStart(Date.UTC(2026, 11, 4, 8))).toISOString()).toBe("2026-12-04T08:00:00.000Z");
  });
});

/** Postgres for the quest's tables, purchases and plans, on a clock the test moves. */
function memoryDb(clock: () => number) {
  const seen: { wallet: string; user_id: string; first_seen: number; last_seen: number }[] = [];
  const payments = new Map<string, { signature: string; wallet: string | null; block_time: string }>();
  const claims: { quest: string; wallet: string; user_id: string; signature: string }[] = [];
  const purchases = new Map<string, Record<string, unknown>>();
  const people = new Map<string, Record<string, unknown>>();
  const sql: SqlQuery = async (text, params = []) => {
    const t = text.replace(/\s+/g, " ").trim();
    const p = params as never[];
    if (/^(create|alter|do)\b/i.test(t)) return [];
    if (t.startsWith("insert into glyf_wallet_seen")) {
      const had = seen.find(s => s.wallet === p[0] && s.user_id === p[1]);
      if (had) had.last_seen = clock();
      else seen.push({ wallet: p[0], user_id: p[1], first_seen: clock(), last_seen: clock() });
      return [];
    }
    if (t.startsWith("select user_id from glyf_wallet_seen")) {
      return seen.filter(s => s.wallet === p[0] && s.first_seen <= Date.parse(p[1]))
        .sort((a, b) => b.last_seen - a.last_seen).map(s => ({ user_id: s.user_id }));
    }
    if (t.startsWith("select signature, wallet, block_time from glyf_quest_payments")) {
      return (p[0] as string[]).map(s => payments.get(s)).filter(Boolean) as Record<string, unknown>[];
    }
    if (t.startsWith("insert into glyf_quest_payments")) {
      if (!payments.has(p[0])) payments.set(p[0], { signature: p[0], wallet: p[1], block_time: p[2] });
      return [];
    }
    if (t.startsWith("select 1 from glyf_quest_claims")) {
      return claims.filter(c => c.quest === p[0] && c.user_id === p[1]).map(() => ({ one: 1 }));
    }
    if (t.startsWith("insert into glyf_quest_claims")) {
      const [quest, wallet, user_id, signature] = p as string[];
      if (claims.some(c => c.signature === signature
        || (c.quest === quest && (c.wallet === wallet || c.user_id === user_id)))) return [];
      claims.push({ quest, wallet, user_id, signature });
      return [{ wallet }];
    }
    if (t.startsWith("select wallet, user_id, signature from glyf_quest_claims")) {
      return claims.filter(c => c.quest === p[0] && (c.user_id === p[1] || c.wallet === p[2] || c.signature === p[3]));
    }
    if (t.startsWith("delete from glyf_quest_claims")) return [];
    if (t.startsWith("insert into glyf_purchases")) {
      purchases.set(p[0], { user_id: p[1], plan: p[3], expires_at: p[4] });
      return [{ user_id: p[1] }];
    }
    if (t.startsWith("select plan, expires_at from glyf_purchases")) {
      return [...purchases.values()]
        .filter(r => r.user_id === p[0] && typeof r.expires_at === "string" && Date.parse(r.expires_at) > Date.now())
        .slice(0, 1).map(r => ({ plan: r.plan, expires_at: r.expires_at }));
    }
    if (t.startsWith("insert into glyf_users (user_id, plan, plan_expires_at)")) {
      people.set(p[0], { plan: p[1], plan_expires_at: p[2] });
      return [];
    }
    if (t.startsWith("select plan, plan_expires_at from glyf_users")) {
      const had = people.get(p[0]);
      return had ? [had] : [];
    }
    throw new Error(`unexpected sql: ${t.slice(0, 60)}`);
  };
  return { sql, claims, purchases };
}

/** Solana with the vault's history set by the test. */
function chain(seekers: string[] = [PAYER]) {
  const history: { signature: string; blockTime: number; tx: unknown }[] = [];
  let reads = 0;
  const rpc: Rpc = async (method, params) => {
    if (method === "getTokenAccountsByOwner") {
      if ((params[1] as { programId?: string }).programId) {
        return { value: seekers.includes(params[0] as string)
          ? [{ account: { data: { parsed: { info: { mint: SGT, tokenAmount: { amount: "1" } } } } } }] : [] };
      }
      return { value: [{ pubkey: VAULT_ATA }] };
    }
    if (method === "getMultipleAccounts") return { value: (params[0] as string[]).map(() => sgtMint) };
    if (method === "getSignaturesForAddress") {
      expect(params[0]).toBe(VAULT_ATA);
      return history.map(h => ({ signature: h.signature, err: null, blockTime: h.blockTime / 1000 })).reverse();
    }
    if (method === "getTransaction") {
      reads++;
      return history.find(h => h.signature === params[0])?.tx ?? null;
    }
    throw new Error(method);
  };
  const pay = (signature: string, at: number, tx: Record<string, unknown> = real) =>
    history.push({ signature, blockTime: at, tx: { ...tx, blockTime: at / 1000 } });
  return { rpc, pay, reads: () => reads };
}

function setup(seekers?: string[]) {
  let now = MON;
  const db = memoryDb(() => now);
  const solana = chain(seekers);
  const users = new Users(db.sql);
  const sweep = makeQuestSweep({
    users, claims: new QuestClaims(db.sql), ledger: new QuestLedger(db.sql),
    rpc: () => solana.rpc, env: { GLYF_QUEST_START: "2026-11-30T00:00:00Z" }, now: () => now,
  });
  return { db, solana, users, sweep, at: (t: number) => { now = t; } };
}

describe("the MagicBlock quest on the server alone", () => {
  it("gives the month of Plus to the account whose phone looked at the wallet before paying", async () => {
    const { solana, users, sweep, at, db } = setup();
    await sweep.looked("google:seeker", PAYER); // the app's balance check before it builds the payment
    solana.pay(SIG, MON + 2 * MIN);
    at(MON + 3 * MIN);
    await sweep.looked("google:seeker", PAYER); // the balance refresh after it
    expect(await users.plan("google:seeker")).toBe("plus");
    expect(db.claims).toEqual([expect.objectContaining({ user_id: "google:seeker", wallet: PAYER, signature: SIG })]);
  });

  it("never gives it to an account that only looked at the wallet after the payment", async () => {
    const { solana, users, sweep, at } = setup();
    solana.pay(SIG, MON + 2 * MIN);
    at(MON + 10 * MIN);
    await sweep.looked("google:snoop", PAYER);
    expect(await users.plan("google:snoop")).toBe("free");
  });

  it("answers MagicQuests for the quest week, and pays out the Plus if still owed", async () => {
    const { solana, users, sweep, at } = setup();
    await sweep.looked("google:seeker", PAYER);
    solana.pay(SIG, MON + 2 * MIN);
    at(MON + 30 * MIN);
    expect(await sweep.done(PAYER)).toBe(true);
    expect(await sweep.done(OTHER)).toBe(false);
    expect(await users.plan("google:seeker")).toBe("plus");
    // Next quest week (after Friday's payout): a new payment is needed.
    at(Date.UTC(2026, 11, 4, 9));
    expect(await sweep.done(PAYER)).toBe(false);
  });

  it("doesn't count a plain transfer to the vault or a payment before the quest", async () => {
    const { solana, sweep, at } = setup();
    const plain = JSON.parse(JSON.stringify(real));
    plain.transaction.message.instructions = plain.transaction.message.instructions
      .filter((ix: { programId: string }) => !ix.programId.startsWith("SPLxh1"));
    solana.pay(PLAIN, MON + MIN, plain);
    solana.pay(SIG, Date.UTC(2026, 10, 29)); // Sunday, before the quest went up
    at(MON + 30 * MIN);
    expect(await sweep.done(PAYER)).toBe(false);
  });

  it("only counts payments from a Seeker's wallet (it holds a Seeker Genesis Token)", async () => {
    const { solana, users, sweep, at } = setup([]);
    await sweep.looked("google:pixel", PAYER);
    solana.pay(SIG, MON + 2 * MIN);
    at(MON + 30 * MIN);
    expect(await sweep.done(PAYER)).toBe(false);
    await sweep.looked("google:pixel", PAYER);
    expect(await users.plan("google:pixel")).toBe("free");
  });

  it("reads each vault transaction from Solana once", async () => {
    const { solana, sweep, at } = setup();
    solana.pay(SIG, MON + MIN);
    at(MON + 30 * MIN);
    await sweep.done(PAYER);
    at(MON + 60 * MIN);
    await sweep.done(PAYER);
    expect(solana.reads()).toBe(1);
  });
});

describe("routes", () => {
  it("GET /quests/magicblock/done/<wallet> is open and answers true or false", async () => {
    expect(isOpen(`/quests/magicblock/done/${PAYER}`)).toBe(true);
    expect(isOpen("/quests/magicblock/done/nope")).toBe(true); // answered false by the route
    expect(isOpen("/quests/magicblock/done/a/b")).toBe(false);
    expect(isOpen("/quests/magicblock")).toBe(false);
    const { solana, sweep, at, db } = setup();
    solana.pay(SIG, MON + MIN);
    at(MON + 30 * MIN);
    const app = Fastify();
    questRoutes(app, {
      sweep, users: new Users(db.sql), claims: new QuestClaims(db.sql),
      env: {}, now: () => MON + 30 * MIN, verifySessionToken: async () => null,
    });
    expect((await app.inject(`/quests/magicblock/done/${PAYER}`)).body).toBe("true");
    expect((await app.inject(`/quests/magicblock/done/${OTHER}`)).body).toBe("false");
    expect((await app.inject("/quests/magicblock/done/xyz")).body).toBe("false");
  });

  it("POST /wallet/rpc tells the quest about balance looks, and never waits long on it", async () => {
    const looks: string[] = [];
    const app = Fastify();
    app.addHook("onRequest", async req => { req.glyfUser = "google:seeker"; });
    walletRoutes(app, {
      rpcUrl: "https://rpc.test",
      fetchImpl: (async () => new Response(JSON.stringify({ result: { value: 5 } }))) as typeof fetch,
      onLook: async (user, wallet) => {
        looks.push(`${user} ${wallet}`);
        if (wallet === OTHER) await new Promise(() => {}); // stuck
        if (wallet === VAULT_ATA) throw new Error("database down");
      },
    });
    const call = (method: string, params: unknown[]) =>
      app.inject({ method: "POST", url: "/wallet/rpc", payload: { method, params } });
    expect((await call("getBalance", [PAYER])).json()).toEqual({ ok: true, result: { value: 5 } });
    await call("getLatestBlockhash", []);
    expect(looks).toEqual([`google:seeker ${PAYER}`]);
    const started = Date.now();
    expect((await call("getTokenAccountsByOwner", [OTHER, { mint: "x" }])).statusCode).toBe(200);
    expect(Date.now() - started).toBeLessThan(4000);
    expect((await call("getBalance", [VAULT_ATA])).statusCode).toBe(200);
  });
});
