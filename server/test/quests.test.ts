import { readFileSync } from "node:fs";
import Fastify from "fastify";
import { describe, expect, it } from "vitest";
import { QUEST_MAGICBLOCK, QuestClaims, checkPrivatePayment } from "../src/lib/quests.js";
import { questRoutes } from "../src/routes/quests.js";
import { Users, type SqlQuery } from "../src/lib/users.js";
import type { Rpc } from "../src/lib/cryptopay.js";

const DAY = 24 * 3600 * 1000;
const USDC = "EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v";
const VAULT = "4j8FqYuNix7RfFgKmiRZnCE1acNnTarqm1SbZYdQZmFA";
const PAYER = "J3fqk2g6PY6hV2LBkBiN99pGjSdSgcZcbPYekTpNPt2e";
/** Glyf's first mainnet private payment: 2 USDC, 0.002 USDC to the vault. */
const SIG = "4rXcSuGEWy656K3CUAmxko8uZECpToY4HD5uFzfcqsp6jBuLdeskk23hn7EjHcNGYUKdQ8hF6RpDW5Et5sCFsVP8";
const SIG2 = SIG.slice(0, -1) + "9";
const SIG3 = SIG.slice(0, -1) + "A";
const real = JSON.parse(readFileSync(new URL("./fixtures/magicblock-private-payment.json", import.meta.url), "utf8"));

type Tx = typeof real;
const clone = (): Tx => JSON.parse(JSON.stringify(real));

const sgtMint = JSON.parse(readFileSync(new URL("./fixtures/seeker-genesis-mint.json", import.meta.url), "utf8"));
/** Wallets that hold a Seeker Genesis Token. */
const SEEKERS = new Set([PAYER, "8Mah2rGs3teiMDyKF1iiaPeTMGs86dy2hZM1gyEfr8F6"]);

function rpcOf(txs: Record<string, Tx | null>): Rpc {
  return async (method, params) => {
    if (method === "getTokenAccountsByOwner") {
      return { value: SEEKERS.has(params[0] as string)
        ? [{ account: { data: { parsed: { info: { mint: "5mXbkqKz883aufhAsx3p5Z1NcvD2ppZbdTTznM6oUKLj", tokenAmount: { amount: "1" } } } } } }]
        : [] };
    }
    if (method === "getMultipleAccounts") return { value: [sgtMint] };
    expect(method).toBe("getTransaction");
    return txs[params[0] as string] ?? null;
  };
}

describe("checkPrivatePayment", () => {
  const args = { signature: SIG, feeWallet: VAULT, feeBps: 10, mint: USDC };

  it("finds the payer of a real Glyf private payment", async () => {
    const got = await checkPrivatePayment(rpcOf({ [SIG]: real }), args);
    expect(got).toEqual({ status: "ok", wallet: PAYER, fee: 2000n });
  });

  it("waits for a transaction Solana doesn't have yet", async () => {
    expect(await checkPrivatePayment(rpcOf({}), args)).toEqual({ status: "pending" });
  });

  it("turns down a failed transaction", async () => {
    const tx = clone();
    tx.meta.err = { InstructionError: [0, "Custom"] };
    expect(await checkPrivatePayment(rpcOf({ [SIG]: tx }), args)).toMatchObject({ reason: "failed" });
  });

  it("turns down a plain transfer to the vault (no MagicBlock)", async () => {
    const tx = clone();
    tx.transaction.message.instructions = tx.transaction.message.instructions
      .filter((ix: { programId: string }) => !ix.programId.startsWith("SPLxh1"));
    expect(await checkPrivatePayment(rpcOf({ [SIG]: tx }), args)).toMatchObject({ reason: "not-private" });
  });

  it("turns down a MagicBlock payment made outside Glyf (no fee to the vault)", async () => {
    const got = await checkPrivatePayment(rpcOf({ [SIG]: real }), { ...args, feeWallet: PAYER.replace("J", "K") });
    expect(got).toMatchObject({ reason: "not-glyf" });
  });

  it("asks for at least $1", async () => {
    const tx = clone();
    const post = tx.meta.postTokenBalances.find((b: { owner: string }) => b.owner === VAULT);
    post.uiTokenAmount.amount = "500999"; // the vault got 0.000999
    expect(await checkPrivatePayment(rpcOf({ [SIG]: tx }), args)).toMatchObject({ reason: "too-small" });
  });
});

/** Just enough Postgres for quest claims, purchases and plans. */
function memoryDb() {
  const claims: { quest: string; wallet: string; user_id: string; signature: string }[] = [];
  const purchases = new Map<string, Record<string, unknown>>();
  const people = new Map<string, Record<string, unknown>>();
  let failPurchases = false;
  const sql: SqlQuery = async (text, params = []) => {
    const t = text.replace(/\s+/g, " ").trim();
    const p = params as string[];
    if (/^(create|alter|do)\b/i.test(t)) return [];
    if (t.startsWith("select 1 from glyf_quest_claims")) {
      return claims.filter(c => c.quest === p[0] && c.user_id === p[1]).map(() => ({ "?column?": 1 }));
    }
    if (t.startsWith("insert into glyf_quest_claims")) {
      const [quest, wallet, user_id, signature] = p;
      if (claims.some(c => c.signature === signature
        || (c.quest === quest && (c.wallet === wallet || c.user_id === user_id)))) return [];
      claims.push({ quest, wallet, user_id, signature });
      return [{ wallet }];
    }
    if (t.startsWith("select wallet, user_id, signature from glyf_quest_claims")) {
      return claims.filter(c => c.quest === p[0]
        && (c.user_id === p[1] || c.wallet === p[2] || c.signature === p[3]));
    }
    if (t.startsWith("delete from glyf_quest_claims")) {
      const i = claims.findIndex(c => c.quest === p[0] && c.user_id === p[1]);
      if (i >= 0) claims.splice(i, 1);
      return [];
    }
    if (t.startsWith("insert into glyf_purchases")) {
      if (failPurchases) throw new Error("database went away");
      purchases.set(p[0], { user_id: p[1], plan: p[3], expires_at: p[4] });
      return [{ user_id: p[1] }];
    }
    if (t.startsWith("select plan, expires_at from glyf_purchases")) {
      return [...purchases.values()]
        .filter(r => r.user_id === p[0] && typeof r.expires_at === "string" && Date.parse(r.expires_at) > Date.now())
        .sort((a, b) => Number(b.plan === "max") - Number(a.plan === "max")
          || Date.parse(b.expires_at as string) - Date.parse(a.expires_at as string))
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
  return { sql, claims, breakPurchases: () => { failPurchases = true; } };
}

describe("POST /quests/magicblock/claim", () => {
  function setup(env: NodeJS.ProcessEnv = {}) {
    const db = memoryDb();
    const users = new Users(db.sql);
    // SIG2 is the same payer again; SIG3 a different wallet.
    const other = clone();
    other.transaction.message.accountKeys[0].pubkey = "8Mah2rGs3teiMDyKF1iiaPeTMGs86dy2hZM1gyEfr8F6";
    const app = Fastify();
    questRoutes(app, {
      users,
      claims: new QuestClaims(db.sql),
      rpc: rpcOf({ [SIG]: real, [SIG2]: real, [SIG3]: other }),
      env,
      verifySessionToken: async t => (t.startsWith("user:") ? t.slice(5) : null),
    });
    const claim = (who: string, signature: string) => app.inject({
      method: "POST", url: "/quests/magicblock/claim", headers: { authorization: `Bearer user:${who}` },
      payload: { signature },
    });
    const status = (who: string) => app.inject({
      method: "GET", url: "/quests/magicblock", headers: { authorization: `Bearer user:${who}` },
    });
    return { app, db, users, claim, status };
  }

  it("gives a month of Plus for a Glyf private payment", async () => {
    const { users, claim, status, db } = setup();
    expect((await status("google:1")).json()).toMatchObject({ live: true, done: false, reward: { plan: "plus", days: 30 } });
    const res = await claim("google:1", SIG);
    expect(res.statusCode).toBe(200);
    const days = (Date.parse(res.json().expiresAt) - Date.now()) / DAY;
    expect(days).toBeGreaterThan(29.9);
    expect(days).toBeLessThan(30.1);
    expect(await users.plan("google:1")).toBe("plus");
    expect(db.claims).toEqual([{ quest: QUEST_MAGICBLOCK, wallet: PAYER, user_id: "google:1", signature: SIG }]);
    expect((await status("google:1")).json()).toMatchObject({ done: true });
  });

  it("once per account, once per wallet", async () => {
    const { claim } = setup();
    expect((await claim("google:1", SIG)).statusCode).toBe(200);
    // Same account, another payment from another wallet.
    const again = await claim("google:1", SIG3);
    expect(again.statusCode).toBe(409);
    expect(again.json().error).toBe("This account already got its month of Plus");
    // Another account, a new payment from the same wallet.
    const sameWallet = await claim("apple:2", SIG2);
    expect(sameWallet.statusCode).toBe(409);
    expect(sameWallet.json().error).toBe("This wallet already finished the quest");
    // Another account, another wallet: fine.
    expect((await claim("apple:3", SIG3)).statusCode).toBe(200);
  });

  it("asks again later for a payment Solana hasn't confirmed", async () => {
    const { claim } = setup();
    const res = await claim("google:1", SIG.slice(0, -1) + "B");
    expect(res.statusCode).toBe(202);
    expect(res.json()).toEqual({ ok: false, pending: true });
  });

  it("needs a signed-in account and a real signature", async () => {
    const { app, claim } = setup();
    const anon = await app.inject({ method: "POST", url: "/quests/magicblock/claim", payload: { signature: SIG } });
    expect(anon.statusCode).toBe(401);
    expect((await claim("google:1", "not-a-signature-".repeat(6))).statusCode).toBe(400);
  });

  it("gives the claim back when the plan can't be saved", async () => {
    const { claim, db } = setup();
    db.breakPurchases();
    expect((await claim("google:1", SIG)).statusCode).toBe(503);
    expect(db.claims).toEqual([]);
  });

  it("is off when switched off or with no fee", async () => {
    expect((await setup({ GLYF_QUEST_MAGICBLOCK: "off" }).claim("google:1", SIG)).statusCode).toBe(503);
    expect((await setup({ GLYF_PRIVATE_FEE_BPS: "0" }).claim("google:1", SIG)).statusCode).toBe(503);
  });
});
