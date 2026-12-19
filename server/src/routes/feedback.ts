import type { FastifyInstance } from "fastify";
import { z } from "zod";
import { Feedback } from "../lib/feedback.js";
import { MAX_REQUIRED, type Guard } from "../lib/guard.js";
import { MemoryLimiter, type Limiter } from "../lib/limits.js";

/**
 * POST /feedback — Talk to us, Max's direct line to the team (Arpit, 19 Dec
 * 2026). The plan is the database's (Guard), never the phone's: anything
 * below Max hears 402 plan_required, which opens the paywall. Stored in
 * glyf_feedback (lib/feedback.ts) and logged as an event; nothing else.
 */

const FeedbackSchema = z.object({
  text: z.string().trim().min(1).max(4000),
  deviceId: z.string().max(64).optional(),
  platform: z.enum(["ios", "android"]).optional(),
  appVersion: z.string().max(32).optional(),
});

/** Plenty for someone with something to say; not enough to flood the table. */
export const FEEDBACK_PER_MINUTE = 3;
export const FEEDBACK_PER_DAY = 20;

export interface FeedbackDeps {
  guard: Pick<Guard, "plan">;
  feedback?: Feedback;
  limits?: Limiter;
  now?: () => Date;
}

export function feedbackRoutes(app: FastifyInstance, deps: FeedbackDeps): void {
  const feedback = deps.feedback ?? new Feedback();
  const limits = deps.limits ?? new MemoryLimiter();
  const now = deps.now ?? (() => new Date());

  app.post("/feedback", async (req, reply) => {
    const parsed = FeedbackSchema.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ ok: false, error: "Bad request" });
    const user = req.glyfUser;
    if (!user) return reply.code(401).send({ ok: false, error: "Sign in to Glyf" });
    const plan = await deps.guard.plan(req);
    if (plan !== "max") return reply.code(402).send(MAX_REQUIRED);

    const t = now();
    const key = `feedback:user:${user}`;
    if (await limits.spend(key, "minute", FEEDBACK_PER_MINUTE, t) < 0
      || await limits.spend(key, "day", FEEDBACK_PER_DAY, t) < 0) {
      return reply.code(429).send({ ok: false, error: "That's a lot of messages. Try again later." });
    }
    const { text, deviceId, platform, appVersion } = parsed.data;
    if (!feedback.enabled) {
      req.log.warn({ platform }, "feedback_not_stored_no_database");
      return { ok: true };
    }
    try {
      await feedback.add({ userId: user, plan, text, deviceId: deviceId ?? "",
        platform: platform ?? "", appVersion: appVersion ?? "" });
    } catch (err) {
      req.log.error({ err: err instanceof Error ? err.message : String(err) }, "feedback_failed");
      return reply.code(503).send({ ok: false, error: "Couldn't send that. Try again in a moment." });
    }
    // The event, never the words.
    req.log.info({ plan, platform, chars: text.length, priority: true }, "talk_to_us");
    return { ok: true };
  });
}
