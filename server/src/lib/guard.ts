/** Who is asking, and what they are allowed to spend.
 *
 *  Signed in, the account carries the cap: the key is the user id and the
 *  plan is the one on their row, so a second phone doesn't double anyone's
 *  day. Signed out, the phone carries it. Either way the client's own claim
 *  about its plan is ignored — it is the database's word, not the app's.
 */
import type { FastifyRequest } from "fastify";
import { verifySession } from "./identity.js";
import { allow, capsFor, refusal, suggestCapsFor, translateCapsFor, type Allowance, type Caps, type Limiter, type Plan } from "./limits.js";
import { Users } from "./users.js";
import { allowBurstOnly, byokActive } from "./byok.js";

export interface GuardDeps {
  limits: Limiter;
  users?: Users;
  verify?: (token: string) => Promise<string | null>;
  freePerDay: number;
  /** The strip's suggestions a free plan gets a day (their own count; 0, so
   *  none, since 13 Dec 2026). */
  freeSuggestionsPerDay?: number;
  /** The translate bar's translations a free plan gets a day (their own
   *  count; 0 since 13 Dec 2026). */
  freeTranslationsPerDay?: number;
}

/** What a free phone hears when it asks for something only Plus and Max
 *  get (Arpit, 2026-12-13: "move all features to paid features now"). 402
 *  and its own code, so a keyboard can tell "pay to use this" from "used up
 *  for today" (429) and open the paywall (glyf://open?path=paywall) instead
 *  of just saying no. */
export const PLAN_REQUIRED = { ok: false, error: "Plus feature", code: "plan_required" } as const;

/** The same for what only Max gets (Arpit, 19 Dec 2026: the $10 plan adds
 *  your own AI, a direct line to the team, early access and more runs).
 *  Same code, so a keyboard that knows plan_required opens the paywall. */
export const MAX_REQUIRED = { ok: false, error: "Max feature", code: "plan_required", plan: "max" } as const;

/** Routes for paid tools only (shared/plans/features.json: search is
 *  Search/YouTube/Maps, the trade routes are Crypto and Pay). The server
 *  checks the account's plan itself, so a keyboard changed to skip its own
 *  check still gets nothing here. Public pages (a payment link's /pay/:id,
 *  a booking page's /scheduling) and the plan checkout stay open. */
export const PAID_ROUTES = ["/search", "/flash/", "/uniswap/", "/near/quote", "/near/submit", "/near/earn/"];

export function isPaidRoute(url: string | undefined): boolean {
  if (!url) return false;
  return PAID_ROUTES.some(p => p.endsWith("/") ? url.startsWith(p) : url === p || url.startsWith(`${p}/`));
}

export interface Verdict extends Allowance {
  plan: Plan;
  key: string;
  /** What to tell them when ok is false. */
  message: string;
}

export class Guard {
  private readonly users: Users;
  private readonly verify: (token: string) => Promise<string | null>;

  constructor(private readonly deps: GuardDeps) {
    this.users = deps.users ?? new Users();
    this.verify = deps.verify ?? (async (t: string) => verifySession(t));
  }

  private async who(req: FastifyRequest, deviceId: string): Promise<{ key: string; plan: Plan }> {
    const header = req.headers.authorization ?? "";
    const token = header.startsWith("Bearer ") ? header.slice(7).trim() : "";
    const userId = token ? await this.verify(token).catch(() => null) : null;
    if (!userId) return { key: `device:${deviceId || "unknown"}`, plan: "free" };
    let plan: Plan = "free";
    if (this.users.enabled) {
      try {
        plan = await this.users.plan(userId);
      } catch {
        // A database that isn't answering caps at free rather than opening up.
        plan = "free";
      }
    }
    return { key: `user:${userId}`, plan };
  }

  /** Spends one run if there is one to spend. */
  async spend(req: FastifyRequest, deviceId: string, now = new Date()): Promise<Verdict> {
    const { key, plan } = await this.who(req, deviceId);
    const caps = capsFor(plan, this.deps.freePerDay);
    // On the person's own OpenRouter key (lib/byok.ts) only the minute counts.
    const verdict = await (byokActive() ? allowBurstOnly : allow)(this.deps.limits, key, caps, now);
    return { ...verdict, plan, key, message: refusal(verdict.reason, plan) };
  }

  private capsApart(kind: "suggest" | "translate", plan: Plan): Caps {
    return kind === "suggest"
      ? suggestCapsFor(plan, this.deps.freeSuggestionsPerDay ?? 0)
      : translateCapsFor(plan, this.deps.freeTranslationsPerDay ?? 0);
  }

  /** True when this plan gets none of a kind at all: free, since 13 Dec
   *  2026, for the strip's AI suggestions and the translate bar. The routes
   *  ask before anything else (the rules and the cache included), so free
   *  hears PLAN_REQUIRED rather than an answer that happened to be cached. */
  async locked(req: FastifyRequest, deviceId: string, kind: "suggest" | "translate"): Promise<boolean> {
    const { plan } = await this.who(req, deviceId);
    return this.capsApart(kind, plan).runsPerDay <= 0;
  }

  /** Spends one of the strip's suggestions, never a run: they are counted
   *  under their own key, so a day of chatting can't use up the runs someone
   *  holds space for. */
  suggest(req: FastifyRequest, deviceId: string, now = new Date()): Promise<Verdict> {
    return this.spendApart(req, deviceId, "suggest",
      "No more suggestions today. They come back tomorrow", now);
  }

  /** Spends one of the translate bar's translations, never a run. */
  translate(req: FastifyRequest, deviceId: string, now = new Date()): Promise<Verdict> {
    return this.spendApart(req, deviceId, "translate",
      "No more translations today. They come back tomorrow", now);
  }

  private async spendApart(req: FastifyRequest, deviceId: string, kind: "suggest" | "translate",
    usedUp: string, now: Date): Promise<Verdict> {
    const { key, plan } = await this.who(req, deviceId);
    const caps = this.capsApart(kind, plan);
    // A plan with none of this kind is a plan question, not a used-up day.
    if (caps.runsPerDay <= 0) return { ok: false, remaining: 0, reason: "plan", plan, key, message: PLAN_REQUIRED.error };
    const verdict = await (byokActive() ? allowBurstOnly : allow)(this.deps.limits, `${kind}:${key}`, caps, now);
    const message = verdict.reason === "burst" ? refusal("burst", plan) : usedUp;
    return { ...verdict, plan, key, message };
  }

  /** Whether the account behind this request is on Plus or Max, by the
   *  database (a signed-out phone is free). Routes only paid plans reach ask
   *  this; the phone's own claim is never read. */
  async paid(req: FastifyRequest): Promise<boolean> {
    return (await this.plan(req)) !== "free";
  }

  /** The account's plan by the database; free when signed out or when the
   *  database doesn't answer. */
  async plan(req: FastifyRequest): Promise<Plan> {
    return (await this.who(req, "")).plan;
  }

  /** What is left today, spending nothing. */
  async left(req: FastifyRequest, deviceId: string, now = new Date()): Promise<number> {
    return (await this.status(req, deviceId, now)).remaining;
  }

  /** What is left today and on which plan, so the app's plan card and the
   *  keyboard's runs chip read the same numbers. */
  async status(req: FastifyRequest, deviceId: string, now = new Date()):
    Promise<{ remaining: number; plan: Plan; perDay: number; period: "day" | "week" }> {
    const { key, plan } = await this.who(req, deviceId);
    const caps = capsFor(plan, this.deps.freePerDay);
    const period = caps.window ?? "day";
    const remaining = await this.deps.limits.left(key, period, caps.runsPerDay, now);
    // perDay is the period's cap (old apps read it as a day's).
    return { remaining, plan, perDay: caps.runsPerDay, period };
  }
}
