import type { FastifyInstance, FastifyReply } from "fastify";
import { CHART_RANGES, CoinGecko, CoinGeckoError, SOL_MINT, isMint, type ChartRange } from "../lib/coingecko.js";

/**
 * The keyboard's market card: type "$bonk" or "$apple", and the strip's
 * price opens a chart with Buy and Sell under it. CoinGecko is the only
 * source; the key stays here (COINGECKO_API_KEY). Behind the session gate
 * like /rates, no meter.
 *
 *   GET /market/card?mint=…&range=1d   the token (price, 24h change, market
 *                                      cap, volume, liquidity, safety) and its
 *                                      line for the range
 *   GET /market/chart?mint=…&range=7d  just the line, for the range chips
 *   GET /market/health                 which CoinGecko plan this server is on
 */

export interface MarketDeps {
  cg?: CoinGecko;
}

const rangeOf = (v: unknown): ChartRange | null =>
  (CHART_RANGES as readonly string[]).includes(String(v ?? "")) ? (v as ChartRange) : null;

export function marketRoutes(app: FastifyInstance, deps: MarketDeps = {}): void {
  const cg = deps.cg ?? new CoinGecko();

  const fail = (reply: FastifyReply, err: unknown) => {
    if (err instanceof CoinGeckoError) return reply.code(err.status).send({ ok: false, error: err.message });
    return reply.code(502).send({ ok: false, error: "Market data unavailable right now" });
  };

  /** SOL has no pool of its own on CoinGecko's onchain side: its listed coin. */
  const cardOf = (mint: string) => (mint === SOL_MINT ? cg.coin("solana") : cg.token(mint));

  /** The deepest pool's candles when there is one, else the listed coin's chart. */
  const lineOf = async (range: ChartRange, card: { topPool: { address: string } | null; coinId: string | null }) => {
    if (card.topPool) return cg.chart(range, { pool: card.topPool.address });
    if (card.coinId) return cg.chart(range, { coinId: card.coinId });
    return [];
  };

  app.get("/market/health", async () => ({ ok: true, plan: cg.plan, source: "CoinGecko" }));

  app.get("/market/card", async (req, reply) => {
    const q = req.query as { mint?: string; range?: string };
    const mint = String(q.mint ?? "").trim();
    const range = rangeOf(q.range ?? "1d");
    if (!isMint(mint) || !range) return reply.code(400).send({ ok: false, error: "mint and range?" });
    try {
      const token = await cardOf(mint);
      // A chart that can't be had still leaves the price worth showing.
      const points = await lineOf(range, token).catch(() => token.chart);
      reply.header("cache-control", "private, max-age=30");
      return { ok: true, range, token: { ...token, mint: token.mint ?? mint, chart: undefined }, points };
    } catch (err) { return fail(reply, err); }
  });

  app.get("/market/chart", async (req, reply) => {
    const q = req.query as { mint?: string; range?: string };
    const mint = String(q.mint ?? "").trim();
    const range = rangeOf(q.range);
    if (!isMint(mint) || !range) return reply.code(400).send({ ok: false, error: "mint and range?" });
    try {
      const points = await lineOf(range, await cardOf(mint));
      reply.header("cache-control", `private, max-age=${range === "1h" ? 30 : 120}`);
      return { ok: true, range, points };
    } catch (err) { return fail(reply, err); }
  });
}
