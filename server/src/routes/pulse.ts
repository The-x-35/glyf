import type { FastifyInstance, FastifyReply } from "fastify";
import { httpRpc, type Rpc } from "../lib/cryptopay.js";
import { CHART_RANGES, CoinGecko, CoinGeckoError, isMint, type ChartRange } from "../lib/coingecko.js";
import { seekerMints } from "../lib/seeker.js";

/**
 * Glyf Pulse, the Seeker app (github.com/The-x-35/glyf-pulse): CoinGecko
 * market data without a key in the APK. Open paths (lib/protect.ts), held
 * down per IP like the other open ones; everything here is public data.
 *
 *   GET /pulse/health              which CoinGecko plan this server is on
 *   GET /pulse/search?q=bonk       coins matching a name or $cashtag
 *   GET /pulse/coin/:id            a listed coin's card (CoinGecko id)
 *   GET /pulse/token/:mint         any Solana token's card, with safety
 *   GET /pulse/prices?mints=a,b    prices for a wallet's tokens (≤30)
 *   GET /pulse/chart?range=7d&pool=…|coin=…   a price line for 1h, 1d, 7d or 30d
 *   GET /pulse/top                 the Solana ecosystem's biggest listed coins
 *   GET /pulse/trending            what's moving on Solana (raw pools)
 *   GET /pulse/seeker/:wallet      whether a wallet holds a Seeker Genesis Token
 */

const PUBLIC_RPC = "https://api.mainnet-beta.solana.com";

export interface PulseDeps {
  cg?: CoinGecko;
  rpc?: Rpc;
}

export function pulseRoutes(app: FastifyInstance, deps: PulseDeps = {}): void {
  const cg = deps.cg ?? new CoinGecko();
  const rpc = (): Rpc => deps.rpc ?? httpRpc(process.env.SOLANA_RPC_URL || PUBLIC_RPC);
  const sgt = new Map<string, { at: number; holds: boolean }>();

  const fail = (reply: FastifyReply, err: unknown) => {
    if (err instanceof CoinGeckoError) return reply.code(err.status).send({ ok: false, error: err.message });
    return reply.code(502).send({ ok: false, error: "Market data unavailable right now" });
  };

  app.get("/pulse/health", async () => ({ ok: true, plan: cg.plan, source: "CoinGecko" }));

  app.get("/pulse/search", async (req, reply) => {
    const q = String((req.query as { q?: string }).q ?? "").trim().slice(0, 60);
    if (!q) return reply.code(400).send({ ok: false, error: "q?" });
    try {
      if (isMint(q)) return { ok: true, mint: q, results: [] };
      reply.header("cache-control", "public, max-age=300");
      return { ok: true, mint: null, results: await cg.search(q) };
    } catch (err) { return fail(reply, err); }
  });

  app.get<{ Params: { id: string } }>("/pulse/coin/:id", async (req, reply) => {
    try {
      reply.header("cache-control", "public, max-age=30");
      return { ok: true, token: await cg.coin(req.params.id.toLowerCase()) };
    } catch (err) { return fail(reply, err); }
  });

  app.get<{ Params: { mint: string } }>("/pulse/token/:mint", async (req, reply) => {
    try {
      reply.header("cache-control", "public, max-age=30");
      return { ok: true, token: await cg.token(req.params.mint.trim()) };
    } catch (err) { return fail(reply, err); }
  });

  app.get("/pulse/prices", async (req, reply) => {
    const mints = String((req.query as { mints?: string }).mints ?? "").split(",").map(s => s.trim()).filter(Boolean);
    if (mints.length === 0) return reply.code(400).send({ ok: false, error: "mints?" });
    try {
      reply.header("cache-control", "public, max-age=20");
      return { ok: true, prices: await cg.prices(mints) };
    } catch (err) { return fail(reply, err); }
  });

  app.get("/pulse/chart", async (req, reply) => {
    const q = req.query as { range?: string; pool?: string; coin?: string };
    const range = (CHART_RANGES as readonly string[]).includes(q.range ?? "") ? q.range as ChartRange : null;
    if (!range || (!q.pool && !q.coin)) return reply.code(400).send({ ok: false, error: "range and pool or coin?" });
    try {
      reply.header("cache-control", `public, max-age=${range === "1h" ? 30 : 120}`);
      return { ok: true, range, points: await cg.chart(range, { pool: q.pool?.trim(), coinId: q.coin?.trim().toLowerCase() }) };
    } catch (err) { return fail(reply, err); }
  });

  app.get("/pulse/top", async (_req, reply) => {
    try {
      reply.header("cache-control", "public, max-age=120");
      return { ok: true, coins: await cg.top() };
    } catch (err) { return fail(reply, err); }
  });

  app.get("/pulse/trending", async (_req, reply) => {
    try {
      reply.header("cache-control", "public, max-age=120");
      return { ok: true, tokens: await cg.trending() };
    } catch (err) { return fail(reply, err); }
  });

  app.get<{ Params: { wallet: string } }>("/pulse/seeker/:wallet", async (req, reply) => {
    const wallet = req.params.wallet.trim();
    if (!isMint(wallet)) return reply.code(400).send({ ok: false, error: "That isn't a Solana address" });
    const cached = sgt.get(wallet);
    if (cached && Date.now() - cached.at < 300_000) return { ok: true, seeker: cached.holds };
    try {
      const holds = (await seekerMints(rpc(), wallet)).length > 0;
      sgt.set(wallet, { at: Date.now(), holds });
      if (sgt.size > 5000) sgt.clear();
      return { ok: true, seeker: holds };
    } catch {
      return reply.code(502).send({ ok: false, error: "Couldn't read the wallet right now" });
    }
  });
}
