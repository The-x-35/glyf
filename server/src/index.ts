import Fastify from "fastify";
import { env, assertServerSecrets } from "./env.js";
import { Guard, PLAN_REQUIRED, isPaidRoute } from "./lib/guard.js";
import type { Users } from "./lib/users.js";
import { protectRoutes } from "./lib/protect.js";
import { buildLimiter } from "./lib/limiter-factory.js";
import { defaultKV, type KV } from "./lib/store.js";
import { GlyfLibrary } from "./lib/userglyfs.js";
import { glyfRoutes } from "./routes/glyf.js";
import { meterRoutes } from "./routes/meter.js";
import { healthRoutes } from "./routes/health.js";
import { builderRoutes } from "./routes/builder.js";
import { hubRoutes } from "./routes/hub.js";
import { connectorRoutes } from "./routes/connector.js";
import { telemetryRoutes } from "./routes/telemetry.js";
import { mediaRoutes } from "./routes/media.js";
import { schedulingRoutes } from "./routes/scheduling.js";
import { toolsRoutes } from "./routes/tools.js";
import { searchRoutes } from "./routes/search.js";
import { ratesRoutes } from "./routes/rates.js";
import { waitlistRoutes } from "./routes/waitlist.js";
import { actRoutes } from "./routes/act.js";
import { walletRoutes } from "./routes/wallet.js";
import { suggestRoutes } from "./routes/suggest.js";
import { translateRoutes } from "./routes/translate.js";
import { vocabRoutes } from "./routes/vocab.js";
import { authRoutes } from "./routes/auth.js";
import { meRoutes } from "./routes/me.js";
import { billingRoutes } from "./routes/billing.js";
import { codeRoutes } from "./routes/codes.js";
import { makeQuestSweep, questRoutes } from "./routes/quests.js";
import { marketRoutes } from "./routes/market.js";
import { cryptoPayRoutes } from "./routes/cryptopay.js";
import { reportRoutes } from "./routes/report.js";
import { evmRoutes } from "./routes/evm.js";
import { flashRoutes } from "./routes/flash.js";
import { uniswapRoutes } from "./routes/uniswap.js";
import { namesRoutes } from "./routes/names.js";
import { nearRoutes } from "./routes/near.js";
import { payRoutes } from "./routes/pay.js";
import { privateAIHooks, privateAIRoutes } from "./lib/privateai.js";
import { byokActive, byokHooks, dropByokUnlessMax } from "./lib/byok.js";
import { feedbackRoutes } from "./routes/feedback.js";

declare module "fastify" {
  interface FastifyInstance {
    /** The store this instance was built with, so a serverless entry point can
     *  flush queued writes once the response is done. */
    glyfKV: KV;
  }
}

/** `kv` is a parameter only so tests can watch the serverless lifecycle hooks;
 *  every caller leaves it alone and gets the store `defaultKV()` picks.
 *  `opts.users` lets a test stand in for the accounts table (a plan). */
export function buildApp(kv: KV = defaultKV(), opts: { users?: Users } = {}) {
  const app = Fastify({
    logger: { level: "info" },
    disableRequestLogging: true,
    // Nothing anyone types needs a megabyte; oversized bodies are refused
    // before a handler ever sees them.
    bodyLimit: 512 * 1024,
  });
  // A crash's own words (a database error, a stack-shaped message) are for
  // the log; the phone gets the same "Internal Server Error" without them.
  // Client mistakes (bad JSON, a body too big) keep Fastify's answer.
  app.setErrorHandler((err: { statusCode?: number; message?: string }, req, reply) => {
    const status = err.statusCode && err.statusCode >= 400 ? err.statusCode : 500;
    if (status < 500) return reply.code(status).send(err);
    req.log.error({ err: err.message ?? String(err) }, "unhandled_error");
    return reply.code(status).send({ ok: false, statusCode: status, error: "Internal Server Error" });
  });
  const limits = buildLimiter();
  const guard = new Guard({ limits, users: opts.users, freePerDay: env.freeRunsPerDay,
    freeSuggestionsPerDay: env.freeSuggestionsPerDay,
    freeTranslationsPerDay: env.freeTranslationsPerDay });
  // The lock goes on before any route is registered, so nothing added later
  // is open by accident.
  protectRoutes(app, { limits });
  // Paid tools' routes ask the database for the plan before anything runs.
  app.addHook("preHandler", async (req, reply) => {
    if (!env.lockPaidRoutes || !isPaidRoute(req.routeOptions.url)) return;
    if (!(await guard.paid(req))) return reply.code(402).send(PLAN_REQUIRED);
  });
  privateAIHooks(app, kv);
  byokHooks(app);
  // Your own AI is Max's (19 Dec 2026): below Max the key is dropped and
  // Glyf's AI answers, counted as usual. Only requests that carry one ask.
  app.addHook("preHandler", async req => {
    if (byokActive()) dropByokUnlessMax(await guard.plan(req));
  });
  const library = new GlyfLibrary(kv);
  app.decorate("glyfKV", kv);

  // A store that lives somewhere else (Postgres on serverless) keeps the
  // synchronous KV calls honest with two hooks: read in what other instances
  // wrote before a handler looks, and get this handler's writes durable before
  // the client can act on the response (a /p/<id> link, an OAuth redirect).
  // FileKV and MemoryKV define neither, so local runs add nothing.
  if (kv.refresh) {
    app.addHook("onRequest", async () => {
      try {
        await kv.refresh!();
      } catch (err) {
        // Serve what the mirror already holds rather than failing the request.
        app.log.error({ err: err instanceof Error ? err.message : String(err) }, "kv_refresh_failed");
      }
    });
  }
  if (kv.flush) {
    app.addHook("onSend", async (_req, _reply, payload) => {
      await kv.flush!();
      return payload;
    });
  }

  healthRoutes(app, kv);
  glyfRoutes(app, guard, library, kv);
  meterRoutes(app, guard);
  builderRoutes(app, library, guard);
  hubRoutes(app, library, kv);
  connectorRoutes(app, kv);
  telemetryRoutes(app, kv);
  mediaRoutes(app);
  schedulingRoutes(app);
  toolsRoutes(app);
  searchRoutes(app, kv, guard);
  ratesRoutes(app);
  waitlistRoutes(app, kv);
  actRoutes(app, guard, kv);
  const questSweep = makeQuestSweep();
  walletRoutes(app, { onLook: (user, wallet) => questSweep.enabled ? questSweep.looked(user, wallet) : Promise.resolve() });
  suggestRoutes(app, guard);
  translateRoutes(app, guard);
  vocabRoutes(app, guard);
  authRoutes(app);
  meRoutes(app, { kv });
  billingRoutes(app);
  codeRoutes(app);
  questRoutes(app, { sweep: questSweep });
  marketRoutes(app);
  cryptoPayRoutes(app);
  reportRoutes(app);
  feedbackRoutes(app, { guard, limits });
  evmRoutes(app);
  flashRoutes(app);
  uniswapRoutes(app);
  namesRoutes(app);
  nearRoutes(app);
  payRoutes(app, { kv, limits });
  privateAIRoutes(app, kv);
  return app;
}

const isMain = process.argv[1]?.endsWith("index.ts") || process.argv[1]?.endsWith("index.js");
if (isMain) {
  assertServerSecrets();
  const app = buildApp();
  app.listen({ port: env.port, host: "0.0.0.0" }).then(() => {
    app.log.info(`glyf server on :${env.port} mockAI=${env.mockAI}`);
  }).catch(err => {
    console.error(err);
    process.exit(1);
  });
}
