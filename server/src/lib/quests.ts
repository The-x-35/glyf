/**
 * The MagicBlock quest (quests.magicblock.app/projects/glyf): make a private
 * payment from Glyf and get a month of Plus.
 *
 * A Glyf private payment is one Solana transaction that carries both
 * MagicBlock's private-payments program and Glyf's fee to the fee vault
 * (routes/wallet.ts, privateFee): the vault's cut proves it went through
 * Glyf, the program proves it was a MagicBlock private payment. The person
 * who signed it is the wallet that did the quest.
 *
 * One reward per account and one per wallet, and each transaction counts once.
 */
import { received, type Rpc } from "./cryptopay.js";
import type { SqlQuery } from "./users.js";

/** MagicBlock's private SPL payments program on Solana mainnet, as seen in
 *  Glyf's first mainnet private payment (tx 4rXcSuGE…, 2026-10-28). */
export const MAGICBLOCK_PRIVATE_PROGRAM = "SPLxh1LVZzEkX99H6rqYizhytLWPZVV296zyYDPagv2";

export const QUEST_MAGICBLOCK = "magicblock-private-payment";

/** The reward: a month of Plus (Arpit 2026-11-30: "give glyf pro 1 month"; the paid tier below Max). */
export const QUEST_REWARD = { plan: "plus" as const, days: 30 };

/** A payment of at least $1: below that the fee rounds to nothing worth
 *  checking, and a free month shouldn't cost a cent to farm. */
export const QUEST_MIN_PAYMENT_USDC_UNITS = 1_000_000n;

export type Checked =
  | { status: "ok"; wallet: string; fee: bigint }
  /** Solana doesn't have it (yet): the phone asks again in a moment. */
  | { status: "pending" }
  | { status: "invalid"; reason: "failed" | "not-private" | "not-glyf" | "too-small" };

interface ParsedKey { pubkey?: string; signer?: boolean }
interface ParsedIx { programId?: string }

/** A transaction as Solana's getTransaction (jsonParsed) returns it. */
export type ParsedTx = {
  blockTime?: number | null;
  meta?: { err?: unknown; preTokenBalances?: never[]; postTokenBalances?: never[] };
  transaction?: { message?: { accountKeys?: ParsedKey[]; instructions?: ParsedIx[] } };
} | null;

export interface FeeCheck { feeWallet: string; feeBps: number; mint: string }

/** Whether [tx] is a Glyf private payment of at least $1 in [mint], and whose. */
export function judgeTx(tx: ParsedTx, p: FeeCheck): Checked {
  if (!tx?.meta || !tx.transaction?.message) return { status: "pending" };
  if (tx.meta.err) return { status: "invalid", reason: "failed" };
  const message = tx.transaction.message;
  const payer = message.accountKeys?.[0];
  if (!payer?.pubkey || !payer.signer) return { status: "invalid", reason: "failed" };
  if (!(message.instructions ?? []).some(ix => ix.programId === MAGICBLOCK_PRIVATE_PROGRAM)) {
    return { status: "invalid", reason: "not-private" };
  }
  const fee = received(tx.meta, p.feeWallet, p.mint);
  if (fee <= 0n) return { status: "invalid", reason: "not-glyf" };
  const minFee = (QUEST_MIN_PAYMENT_USDC_UNITS * BigInt(p.feeBps)) / 10_000n;
  if (fee < minFee) return { status: "invalid", reason: "too-small" };
  return { status: "ok", wallet: payer.pubkey, fee };
}

export function getParsedTx(rpc: Rpc, signature: string): Promise<ParsedTx> {
  return rpc("getTransaction", [signature,
    { encoding: "jsonParsed", commitment: "confirmed", maxSupportedTransactionVersion: 0 }]) as Promise<ParsedTx>;
}

/** [signature] judged by [judgeTx]. */
export async function checkPrivatePayment(rpc: Rpc, p: FeeCheck & { signature: string }): Promise<Checked> {
  return judgeTx(await getParsedTx(rpc, p.signature), p);
}

// MARK: Storage

const DDL = [
  `create table if not exists glyf_quest_claims (
     quest text not null,
     wallet text not null,
     user_id text not null,
     signature text not null unique,
     claimed_at timestamptz not null default now(),
     primary key (quest, wallet),
     unique (quest, user_id)
   )`,
];

export type Claimed = "won" | "account-done" | "wallet-done" | "tx-used";

export class QuestClaims {
  private schema: Promise<void> | null = null;
  private sqlPromise: Promise<SqlQuery> | null = null;

  constructor(private readonly source: string | SqlQuery | undefined = process.env.DATABASE_URL) {}

  get enabled(): boolean {
    return Boolean(this.source);
  }

  private sql(): Promise<SqlQuery> {
    if (!this.sqlPromise) {
      const source = this.source;
      if (!source) return Promise.reject(new Error("no database"));
      this.sqlPromise = typeof source === "function"
        ? Promise.resolve(source)
        : import("@neondatabase/serverless").then(({ neon }) => {
          const client = neon(source);
          return (async (text, params) =>
            await client.query(text, params as unknown[]) as Record<string, unknown>[]) as SqlQuery;
        });
    }
    return this.sqlPromise;
  }

  private ensureSchema(): Promise<void> {
    if (!this.schema) {
      this.schema = (async () => {
        const sql = await this.sql();
        for (const statement of DDL) {
          try {
            await sql(statement);
          } catch {
            // Two cold instances creating the same table: it exists either way.
          }
        }
      })();
    }
    return this.schema;
  }

  /** Whether [userId] has done [quest] already. */
  async done(quest: string, userId: string): Promise<boolean> {
    await this.ensureSchema();
    const sql = await this.sql();
    const rows = await sql(`select 1 from glyf_quest_claims where quest = $1 and user_id = $2`, [quest, userId]);
    return rows.length > 0;
  }

  /** Records the claim. "won" for the one call that does; otherwise why not. */
  async claim(quest: string, userId: string, wallet: string, signature: string): Promise<Claimed> {
    await this.ensureSchema();
    const sql = await this.sql();
    const rows = await sql(
      `insert into glyf_quest_claims (quest, wallet, user_id, signature)
       values ($1, $2, $3, $4) on conflict do nothing returning wallet`,
      [quest, wallet, userId, signature]);
    if (rows.length > 0) return "won";
    const had = await sql(
      `select wallet, user_id, signature from glyf_quest_claims
       where quest = $1 and (user_id = $2 or wallet = $3 or signature = $4)`,
      [quest, userId, wallet, signature]);
    if (had.some(r => r.user_id === userId)) return "account-done";
    if (had.some(r => r.wallet === wallet)) return "wallet-done";
    return "tx-used";
  }

  /** Takes a claim back when the plan couldn't be recorded. */
  async release(quest: string, userId: string): Promise<void> {
    await this.ensureSchema();
    const sql = await this.sql();
    await sql(`delete from glyf_quest_claims where quest = $1 and user_id = $2`, [quest, userId]);
  }
}

// MARK: Reward

const DAY = 24 * 3600 * 1000;

/** The month of Plus for [userId], once per account and per wallet. "won"
 *  when this call gave it; otherwise why not. The month stacks on the same
 *  plan like a gift code's (a purchase named quest:magicblock:<user>). */
export async function grantQuestReward(deps: {
  users: import("./users.js").Users; claims: QuestClaims; now?: () => number;
}, userId: string, wallet: string, signature: string): Promise<Claimed> {
  const now = deps.now ?? Date.now;
  const claimed = await deps.claims.claim(QUEST_MAGICBLOCK, userId, wallet, signature);
  if (claimed !== "won") return claimed;
  try {
    const current = await deps.users.refreshPlan(userId);
    const runsTo = current.plan === QUEST_REWARD.plan ? current.expiresAt?.getTime() ?? 0 : 0;
    await deps.users.recordPurchase(userId, {
      originalTransactionId: `quest:magicblock:${userId}`,
      productId: `quest.${QUEST_REWARD.plan}.${QUEST_REWARD.days}d`,
      plan: QUEST_REWARD.plan,
      expiresAt: new Date(Math.max(now(), runsTo) + QUEST_REWARD.days * DAY),
      environment: "quest",
    });
  } catch (err) {
    await deps.claims.release(QUEST_MAGICBLOCK, userId).catch(() => {});
    throw err;
  }
  await deps.users.refreshPlan(userId);
  return "won";
}
