/**
 * The MagicBlock quest, decided on the server alone, so the apps already on
 * phones (the Seeker's dApp Store build included) need no update.
 *
 * Which payments count: every Glyf private payment pays Glyf's fee into the
 * fee vault's USDC account, so the vault's recent transactions are the list
 * to read (judgeTx keeps the MagicBlock private payments of $1 or more), and
 * only from a Seeker: the paying wallet holds a Seeker Genesis Token
 * (lib/seeker.ts; Arpit 2026-11-30, "only on dapp store seeker devices").
 * Each transaction is read from Solana once and remembered
 * (glyf_quest_payments).
 *
 * Whose Glyf account gets the month of Plus: the app asks this server for
 * the wallet's balance just before it builds a payment (POST /wallet/rpc,
 * signed in), so the server notes which accounts look at which wallet
 * (glyf_wallet_seen). The account that looked at the paying wallet before
 * the payment is the one that made it.
 *
 * MagicQuests asks GET /quests/magicblock/done/<wallet> (routes/quests.ts):
 * true once that wallet made a Glyf private payment this quest week (since
 * the last Friday 08:00 UTC payout).
 */
import type { Rpc } from "./cryptopay.js";
import {
  QUEST_MAGICBLOCK, QuestClaims, getParsedTx, grantQuestReward, judgeTx, type FeeCheck,
} from "./quests.js";
import { seekerMints } from "./seeker.js";
import type { SqlQuery, Users } from "./users.js";

/** Payments before this don't count (the quest went up on 30 Nov 2026). */
export const QUEST_START_DEFAULT = Date.parse("2026-11-30T00:00:00Z");

const WEEK = 7 * 24 * 3600 * 1000;

/** The start of the quest week [now] is in: the last Friday 08:00 UTC, when
 *  MagicQuests pays out and opens a new attempt. */
export function questWeekStart(now: number): number {
  // 2 Jan 1970 was a Friday; 08:00 UTC that day is a payout.
  const anchor = Date.UTC(1970, 0, 2, 8);
  return anchor + Math.floor((now - anchor) / WEEK) * WEEK;
}

export interface VaultPayment {
  signature: string;
  /** The payer, when it is a Glyf private payment of $1 or more. */
  wallet: string | null;
  blockTime: number;
}

// MARK: Storage

const DDL = [
  `create table if not exists glyf_wallet_seen (
     wallet text not null,
     user_id text not null,
     first_seen timestamptz not null default now(),
     last_seen timestamptz not null default now(),
     primary key (wallet, user_id)
   )`,
  `create table if not exists glyf_quest_payments (
     signature text primary key,
     wallet text,
     block_time timestamptz not null
   )`,
];

export class QuestLedger {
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

  private async ready(): Promise<SqlQuery> {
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
    await this.schema;
    return this.sql();
  }

  async seen(wallet: string, userId: string): Promise<void> {
    const sql = await this.ready();
    await sql(
      `insert into glyf_wallet_seen (wallet, user_id) values ($1, $2)
       on conflict (wallet, user_id) do update set last_seen = now()`, [wallet, userId]);
  }

  /** Accounts that looked at [wallet] at or before [by], latest first. */
  async accountsFor(wallet: string, by: Date): Promise<string[]> {
    const sql = await this.ready();
    const rows = await sql(
      `select user_id from glyf_wallet_seen where wallet = $1 and first_seen <= $2
       order by last_seen desc limit 5`, [wallet, by.toISOString()]);
    return rows.map(r => String(r.user_id));
  }

  async known(signatures: string[]): Promise<Map<string, VaultPayment>> {
    if (signatures.length === 0) return new Map();
    const sql = await this.ready();
    const rows = await sql(
      `select signature, wallet, block_time from glyf_quest_payments where signature = any($1)`, [signatures]);
    return new Map(rows.map(r => [String(r.signature), {
      signature: String(r.signature),
      wallet: typeof r.wallet === "string" ? r.wallet : null,
      blockTime: new Date(r.block_time as string).getTime(),
    }]));
  }

  async save(p: VaultPayment): Promise<void> {
    const sql = await this.ready();
    await sql(
      `insert into glyf_quest_payments (signature, wallet, block_time) values ($1, $2, $3)
       on conflict (signature) do nothing`, [p.signature, p.wallet, new Date(p.blockTime).toISOString()]);
  }
}

// MARK: Sweep

export interface SweepDeps {
  rpc: () => Rpc;
  fee: () => FeeCheck | null;
  ledger: QuestLedger;
  claims: QuestClaims;
  users: Users;
  start?: number;
  now?: () => number;
}

/** New vault transactions read from Solana per sweep, at most: the rest wait
 *  for the next one (each is read once, ever). */
const READS_PER_SWEEP = 20;
const SWEEP_EVERY = 15_000;
/** How often an account's look at a wallet is written down, and how often
 *  it checks for its reward: balance refreshes come in bursts. */
const NOTE_EVERY = 5 * 60_000;
const CHECK_EVERY = 20_000;

export class QuestSweep {
  private ata: { owner: string; address: string } | null = null;
  private last: { at: number; list: VaultPayment[] } | null = null;
  private running: Promise<VaultPayment[]> | null = null;
  private noted = new Map<string, number>();
  private checked = new Map<string, number>();
  private rewarded = new Set<string>();

  constructor(private readonly d: SweepDeps) {}

  private now(): number {
    return (this.d.now ?? Date.now)();
  }

  get enabled(): boolean {
    return this.d.fee() !== null && this.d.ledger.enabled && this.d.claims.enabled && this.d.users.enabled;
  }

  /** The fee vault's USDC account, where every Glyf fee lands. */
  private async vault(fee: FeeCheck): Promise<string | null> {
    if (this.ata?.owner === fee.feeWallet) return this.ata.address;
    const res = await this.d.rpc()("getTokenAccountsByOwner",
      [fee.feeWallet, { mint: fee.mint }, { encoding: "jsonParsed", commitment: "confirmed" }]) as
      { value?: { pubkey?: string }[] } | null;
    const address = res?.value?.[0]?.pubkey;
    if (!address) return null;
    this.ata = { owner: fee.feeWallet, address };
    return address;
  }

  /** Glyf private payments of $1+ since the quest started, newest first. */
  async payments(): Promise<VaultPayment[]> {
    if (this.last && this.now() - this.last.at < SWEEP_EVERY) return this.last.list;
    this.running ??= this.sweep().finally(() => { this.running = null; });
    return this.running;
  }

  private async sweep(): Promise<VaultPayment[]> {
    const fee = this.d.fee();
    if (!fee) return [];
    const address = await this.vault(fee);
    if (!address) return [];
    const start = this.d.start ?? QUEST_START_DEFAULT;
    const rpc = this.d.rpc();
    const sigs = (await rpc("getSignaturesForAddress", [address, { limit: 100, commitment: "confirmed" }]) ?? []) as
      { signature?: string; err?: unknown; blockTime?: number | null }[];
    const recent = sigs.filter(s => s.signature && !s.err && (s.blockTime ?? 0) * 1000 >= start);
    const known = await this.d.ledger.known(recent.map(s => s.signature!));
    let reads = 0;
    for (const s of recent) {
      if (known.has(s.signature!) || reads >= READS_PER_SWEEP) continue;
      reads++;
      const tx = await getParsedTx(rpc, s.signature!);
      const verdict = judgeTx(tx, fee);
      if (verdict.status === "pending") continue;
      // The quest is for Seeker phones only (Arpit, 2026-11-30).
      const seeker = verdict.status === "ok" && (await seekerMints(rpc, verdict.wallet)).length > 0;
      const payment: VaultPayment = {
        signature: s.signature!,
        wallet: verdict.status === "ok" && seeker ? verdict.wallet : null,
        blockTime: (tx?.blockTime ?? s.blockTime ?? 0) * 1000,
      };
      await this.d.ledger.save(payment);
      known.set(payment.signature, payment);
    }
    const list = [...known.values()].filter(p => p.wallet).sort((a, b) => b.blockTime - a.blockTime);
    this.last = { at: this.now(), list };
    return list;
  }

  /** MagicQuests' question: did [wallet] make a Glyf private payment this
   *  quest week? Also hands out the month of Plus if it's still owed. */
  async done(wallet: string): Promise<boolean> {
    const mine = (await this.payments()).filter(p => p.wallet === wallet);
    await this.reward(wallet, mine).catch(() => {});
    const week = questWeekStart(this.now());
    return mine.some(p => p.blockTime >= week);
  }

  /** A signed-in account asked for [wallet]'s balance (POST /wallet/rpc). */
  async looked(userId: string, wallet: string): Promise<void> {
    const key = `${userId}|${wallet}`;
    const at = this.now();
    if (at - (this.noted.get(key) ?? 0) >= NOTE_EVERY) {
      this.noted.set(key, at);
      await this.d.ledger.seen(wallet, userId);
    }
    if (this.rewarded.has(userId) || at - (this.checked.get(key) ?? 0) < CHECK_EVERY) return;
    this.checked.set(key, at);
    if (await this.d.claims.done(QUEST_MAGICBLOCK, userId)) {
      this.rewarded.add(userId);
      return;
    }
    const mine = (await this.payments()).filter(p => p.wallet === wallet);
    if (await this.reward(wallet, mine, userId)) this.rewarded.add(userId);
  }

  /** The month of Plus for the account that paid from [wallet], if owed. */
  private async reward(wallet: string, mine: VaultPayment[], asker?: string): Promise<boolean> {
    const first = [...mine].sort((a, b) => a.blockTime - b.blockTime)[0];
    if (!first) return false;
    // The app looks at the balance just before it builds the payment.
    const accounts = await this.d.ledger.accountsFor(wallet, new Date(first.blockTime + 60_000));
    const target = asker ? (accounts.includes(asker) ? asker : null) : accounts[0];
    if (!target) return false;
    const got = await grantQuestReward({ users: this.d.users, claims: this.d.claims, now: this.d.now },
      target, wallet, first.signature);
    return got === "won" || got === "account-done";
  }
}
