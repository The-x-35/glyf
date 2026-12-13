/** Hard limits on what one account (or one phone, signed out) may spend.
 *
 *  The old meter counted in memory, which on serverless means every cold
 *  instance starts the day again — a cap that isn't one. Counting lives in
 *  Postgres now, incremented and checked in a single statement so two
 *  requests at once can't both squeeze through the last unit.
 *
 *  Two windows guard every model call: a day's worth of runs by plan, and a
 *  burst-per-minute so nothing can drain a day in seconds. The plan comes
 *  from the database, never from the client — a phone can claim what it
 *  likes; the cap it gets is the one on its row.
 */
import type { SqlQuery } from "./users.js";

/** The shape of a query function, so tests can stand in for Postgres. */
export type SqlLike = SqlQuery;

export type Plan = "free" | "plus" | "max";

/** Nobody gets "unlimited": the top plan is a big number, not infinity. */
export interface Caps {
  /** Runs per window: a day's on a paid plan, a week's on free. */
  runsPerDay: number;
  burstPerMinute: number;
  /** The window the runs count over; a day unless said. */
  window?: "day" | "week";
}

/** Free's runs count over a week (env.freeRunsPerDay), used whenever
 *  (Arpit, 2026-10-14: "free to 50 runs per week"; 10 a week since
 *  2026-12-13, when everything but typing, the Calculator and the Vault went
 *  paid); paid plans keep their day. The week starts Monday, 00:00 UTC. */

/** A paid plan's day, per kind. Sized so that a month of every cap spent,
 *  every day, still costs under half of what the cheapest way to buy the
 *  plan brings in after the store's cut and tax (docs/BACKEND.md, "What a
 *  plan costs"). Free comes from the environment; a paid plan never gets
 *  less than free. */
export const PAID_PER_DAY = {
  runs: { plus: 150, max: 400 },
  suggestions: { plus: 300, max: 600 },
  translations: { plus: 400, max: 1000 },
} as const;

function perDay(kind: keyof typeof PAID_PER_DAY, plan: Plan, freePerDay: number): number {
  return plan === "free" ? freePerDay : Math.max(freePerDay, PAID_PER_DAY[kind][plan]);
}

export function capsFor(plan: Plan, freePerDay: number): Caps {
  // A person types; they don't fire. Even the top plan gets a minute's worth
  // that a human could plausibly use, so a stolen session can't drain a day.
  const burstPerMinute = plan === "max" ? 15 : plan === "plus" ? 12 : 8;
  // freePerDay is free's allowance for its window, which is a week.
  if (plan === "free") return { runsPerDay: freePerDay, burstPerMinute, window: "week" };
  return { runsPerDay: perDay("runs", plan, freePerDay), burstPerMinute };
}

/** The strip's suggestions are asked for by a pause in typing, not by the
 *  person, so they never spend a run. Only a read by the model counts (the
 *  rules and the cache cost nothing), and it still has a ceiling, so a
 *  stolen session can't run up a bill. */
export function suggestCapsFor(plan: Plan, freePerDay: number): Caps {
  return { runsPerDay: perDay("suggestions", plan, freePerDay), burstPerMinute: plan === "free" ? 20 : 30 };
}

/** The translate bar asks on every pause while it is open, so a message
 *  can take a dozen translations: they are counted apart from runs. */
export function translateCapsFor(plan: Plan, freePerDay: number): Caps {
  return { runsPerDay: perDay("translations", plan, freePerDay), burstPerMinute: 40 };
}

export type Window = "day" | "minute" | "week";

export function windowStart(kind: Window, now: Date): string {
  if (kind === "week") {
    // Monday 00:00 UTC of this week.
    const d = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate()));
    d.setUTCDate(d.getUTCDate() - ((d.getUTCDay() + 6) % 7));
    return d.toISOString();
  }
  const iso = now.toISOString();
  // A day bucket to the date, a minute bucket to the minute.
  return kind === "day" ? `${iso.slice(0, 10)}T00:00:00.000Z` : `${iso.slice(0, 16)}:00.000Z`;
}

export interface Limiter {
  /** Spends one unit. Returns what is left after it, or -1 when the cap is
   *  already spent (nothing is spent in that case). */
  spend(key: string, kind: Window, cap: number, now?: Date): Promise<number>;
  /** What is left without spending anything. */
  left(key: string, kind: Window, cap: number, now?: Date): Promise<number>;
}

/** For tests and for running without a database. */
export class MemoryLimiter implements Limiter {
  private used = new Map<string, number>();

  private slot(key: string, kind: Window, now: Date): string {
    return `${key}|${kind}|${windowStart(kind, now)}`;
  }

  async spend(key: string, kind: Window, cap: number, now = new Date()): Promise<number> {
    const slot = this.slot(key, kind, now);
    const used = this.used.get(slot) ?? 0;
    if (used >= cap) return -1;
    this.used.set(slot, used + 1);
    return cap - used - 1;
  }

  async left(key: string, kind: Window, cap: number, now = new Date()): Promise<number> {
    return Math.max(0, cap - (this.used.get(this.slot(key, kind, now)) ?? 0));
  }
}

export const USAGE_DDL = [
  `create table if not exists glyf_usage (
     key text not null,
     kind text not null,
     window_start timestamptz not null,
     used int not null default 0,
     primary key (key, kind, window_start)
   )`,
  `create index if not exists glyf_usage_window on glyf_usage (window_start)`,
];

/** Counting that survives a cold start, and that two requests can't race:
 *  the increment only happens while the row is still under the cap, so the
 *  statement itself is the check. */
export class PostgresLimiter implements Limiter {
  private ready: Promise<void> | null = null;

  constructor(private readonly sql: SqlQuery) {}

  private ensure(): Promise<void> {
    if (!this.ready) {
      this.ready = (async () => {
        for (const statement of USAGE_DDL) await this.sql(statement);
      })();
      this.ready = this.ready.catch(err => {
        this.ready = null;
        throw err;
      });
    }
    return this.ready;
  }

  async spend(key: string, kind: Window, cap: number, now = new Date()): Promise<number> {
    await this.ensure();
    const rows = await this.sql(
      `insert into glyf_usage (key, kind, window_start, used) values ($1, $2, $3, 1)
       on conflict (key, kind, window_start)
       do update set used = glyf_usage.used + 1 where glyf_usage.used < $4
       returning used`,
      [key, kind, windowStart(kind, now), cap]);
    const used = rows[0]?.used;
    if (typeof used !== "number") return -1;
    if (kind === "day" && Math.random() < 0.02) await this.sweep();
    return Math.max(0, cap - used);
  }

  async left(key: string, kind: Window, cap: number, now = new Date()): Promise<number> {
    await this.ensure();
    const rows = await this.sql(
      `select used from glyf_usage where key = $1 and kind = $2 and window_start = $3`,
      [key, kind, windowStart(kind, now)]);
    const used = typeof rows[0]?.used === "number" ? rows[0].used as number : 0;
    return Math.max(0, cap - used);
  }

  /** Yesterday's rows are of no use to anyone. */
  private async sweep(): Promise<void> {
    try {
      // A week's count lives a week; everything else two days.
      await this.sql(`delete from glyf_usage where window_start < now() - interval '2 days'
                      and (kind <> 'week' or window_start < now() - interval '8 days')`);
    } catch {
      // Sweeping is housekeeping; never fail a request over it.
    }
  }
}

export interface Allowance {
  ok: boolean;
  /** Runs left today after this one. */
  remaining: number;
  /** "plan": the plan gets none of this at all (free, for a paid feature). */
  reason?: "day" | "burst" | "plan";
}

/** One model call's worth of permission: the minute first (cheap to refuse),
 *  then the day. A refused minute never spends a day's run. */
export async function allow(
  limits: Limiter, key: string, caps: Caps, now = new Date(),
): Promise<Allowance> {
  const burst = await limits.spend(key, "minute", caps.burstPerMinute, now);
  const window = caps.window ?? "day";
  if (burst < 0) {
    return { ok: false, remaining: await limits.left(key, window, caps.runsPerDay, now), reason: "burst" };
  }
  const day = await limits.spend(key, window, caps.runsPerDay, now);
  if (day < 0) return { ok: false, remaining: 0, reason: "day" };
  return { ok: true, remaining: day };
}

export function refusal(reason: Allowance["reason"], plan: Plan): string {
  if (reason === "burst") return "Too fast. Wait a moment and try again";
  if (reason === "plan") return "Plus feature";
  return plan === "free"
    ? "This week's free runs are used up. They come back Monday"
    : "Daily runs used up. They come back tomorrow";
}
