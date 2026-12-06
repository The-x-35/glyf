import Fastify from "fastify";
import { describe, expect, it } from "vitest";
import { CoinGecko, safetyOf, SKR_MINT, type Fetch } from "../src/lib/coingecko.js";
import { isOpen } from "../src/lib/protect.js";
import { pulseRoutes } from "../src/routes/pulse.js";

const POOL = "VY1ZQXjqBwvuWgVfTfhqanJe96GGoQrX7xZZDrWPGiT";

/** CoinGecko as it answers, keyed by path (no host): enough of each payload for the card. */
const answers: Record<string, unknown> = {
  [`/networks/solana/tokens/${SKR_MINT}?include=top_pools`]: {
    data: { attributes: { name: "Seeker", symbol: "SKR", image_url: "https://img/skr.jpg", coingecko_coin_id: "seeker",
      price_usd: "0.0076", fdv_usd: "82008925.5", market_cap_usd: "56876380.1", total_reserve_in_usd: "467060.7", volume_usd: { h24: "217969.2" } } },
    included: [{ type: "pool", attributes: { address: POOL, name: "SKR / USDC", pool_created_at: "2026-01-20T19:21:08Z",
      reserve_in_usd: "447093.7", price_change_percentage: { h24: "-2.23" } }, relationships: { dex: { data: { id: "orca" } } } }],
  },
  [`/networks/solana/tokens/${SKR_MINT}/info`]: {
    data: { attributes: { gt_score: 70.49, gt_verified: true, mint_authority: "yes", freeze_authority: "no", is_honeypot: "unknown",
      holders: { count: 46244, distribution_percentage: { top_10: "61.5" } } } },
  },
  [`/networks/solana/pools/${POOL}/ohlcv/hour?aggregate=1&limit=24&currency=usd&token=base`]: {
    data: { attributes: { ohlcv_list: [[3, 1, 1, 1, "0.0076", 1], [2, 1, 1, 1, "0.0075", 1], [1, 1, 1, 1, "0.0074", 1]] } },
  },
  [`/networks/solana/pools/${POOL}/ohlcv/day?aggregate=1&limit=30&currency=usd&token=base`]: {
    data: { attributes: { ohlcv_list: [[2, 1, 1, 1, "0.008", 1], [1, 1, 1, 1, "0.007", 1]] } },
  },
  "/coins/solana/market_chart?vs_currency=usd&days=1": { prices: Array.from({ length: 288 }, (_, i) => [i, 50 + i / 100]) },
  "/search?query=bonk": { coins: [{ id: "bonk", name: "Bonk", symbol: "bonk", large: "https://img/bonk.jpg", market_cap_rank: 166 }] },
  "/coins/bonk?localization=false&tickers=false&community_data=false&developer_data=false&sparkline=true": {
    id: "bonk", name: "Bonk", symbol: "bonk", image: { large: "https://img/bonk.jpg" }, platforms: { solana: SKR_MINT },
    market_data: { current_price: { usd: 0.00002 }, price_change_percentage_24h: 4.2, market_cap: { usd: 1e9 },
      fully_diluted_valuation: { usd: 1.1e9 }, total_volume: { usd: 5e7 }, sparkline_7d: { price: [1, 2, 3] } },
  },
  [`/simple/networks/solana/token_price/${SKR_MINT}?include_24hr_price_change=true`]: {
    data: { attributes: { token_prices: { [SKR_MINT]: "0.0076" }, h24_price_change_percentage: { [SKR_MINT]: "-2.2" } } },
  },
  "/coins/markets?vs_currency=usd&category=solana-ecosystem&order=volume_desc&per_page=60&page=1&sparkline=true&price_change_percentage=24h": [
    { id: "tether", symbol: "usdt", name: "Tether", current_price: 0.999 },
    { id: "usd1-wlfi", symbol: "usd1", name: "USD1", current_price: 0.9987 },
    { id: "solana", symbol: "sol", name: "Solana", image: "https://img/sol.png", current_price: 58.5, price_change_percentage_24h: 2.8,
      total_volume: 3e9, sparkline_in_7d: { price: [1, 2, 3, 4, 5, 6, 7, 8] } },
    { id: "wrapped-solana", symbol: "wsol", name: "Wrapped SOL", current_price: 58.4 },
    { id: "bybit-staked-sol", symbol: "bbsol", name: "Bybit Staked SOL", current_price: 68.9 },
    { id: "pax-gold", symbol: "paxg", name: "PAX Gold", current_price: 3753 },
    { id: "seeker", symbol: "skr", name: "Seeker", current_price: 0.0076, total_volume: 2e5 },
  ],
  "/networks/solana/trending_pools?include=base_token&page=1": {
    data: [
      { attributes: { name: "SKR / SOL", base_token_price_usd: "0.0076", price_change_percentage: { h24: "5" }, volume_usd: { h24: "1000" } },
        relationships: { base_token: { data: { id: `solana_${SKR_MINT}` } } } },
      { attributes: { name: "SKR / USDC" }, relationships: { base_token: { data: { id: `solana_${SKR_MINT}` } } } },
    ],
    included: [{ id: `solana_${SKR_MINT}`, type: "token", attributes: { name: "Seeker", symbol: "skr", image_url: "missing.png" } }],
  },
};

function fakeFetch(calls: { url: string; headers: Record<string, string> }[] = []): Fetch {
  return (async (input: string | URL | Request, init?: RequestInit) => {
    const url = String(input);
    calls.push({ url, headers: (init?.headers ?? {}) as Record<string, string> });
    const path = url.replace(/^https:\/\/[^/]+\/api\/v[23]/, "").replace(/^\/onchain/, "");
    const body = answers[path];
    return body ? new Response(JSON.stringify(body), { status: 200 }) : new Response("{}", { status: 404 });
  }) as Fetch;
}

describe("CoinGecko client", () => {
  it("uses the paid key against pro-api, and keeps it in a header", async () => {
    const calls: { url: string; headers: Record<string, string> }[] = [];
    const cg = new CoinGecko({ env: { COINGECKO_API_KEY: "k" }, fetch: fakeFetch(calls) });
    await cg.search("$bonk");
    expect(calls[0].url).toBe("https://pro-api.coingecko.com/api/v3/search?query=bonk");
    expect(calls[0].headers["x-cg-pro-api-key"]).toBe("k");
    expect(cg.plan).toBe("pro");
  });

  it("falls back to a demo key, then to keyless GeckoTerminal for onchain data", async () => {
    const demo: { url: string; headers: Record<string, string> }[] = [];
    await new CoinGecko({ env: { COINGECKO_DEMO_API_KEY: "d" }, fetch: fakeFetch(demo) }).prices([SKR_MINT]);
    expect(demo[0].url).toContain("https://api.coingecko.com/api/v3/onchain/simple/");
    expect(demo[0].headers["x-cg-demo-api-key"]).toBe("d");

    const none: { url: string; headers: Record<string, string> }[] = [];
    await new CoinGecko({ env: {}, fetch: fakeFetch(none) }).prices([SKR_MINT]);
    expect(none[0].url).toContain("https://api.geckoterminal.com/api/v2/simple/");
  });

  it("builds a token card with price, pool, chart oldest-first and safety", async () => {
    const card = await new CoinGecko({ env: {}, fetch: fakeFetch() }).token(SKR_MINT);
    expect(card).toMatchObject({
      mint: SKR_MINT, symbol: "SKR", priceUsd: 0.0076, change24h: -2.23, liquidityUsd: 467060.7,
      topPool: { address: POOL, dex: "orca", name: "SKR / USDC" },
      chart: [0.0074, 0.0075, 0.0076],
    });
    expect(card.safety?.flags).toEqual(["The creator can still mint more", "Top 10 wallets hold 62%"]);
    expect(card.safety?.verified).toBe(true);
  });

  it("merges a listed coin with its Solana mint's onchain card", async () => {
    const card = await new CoinGecko({ env: {}, fetch: fakeFetch() }).coin("bonk");
    expect(card.priceUsd).toBe(0.00002);
    expect(card.change24h).toBe(4.2);
    expect(card.liquidityUsd).toBe(467060.7);
    expect(card.topPool?.address).toBe(POOL);
  });

  it("caches answers so many phones cost one call", async () => {
    const calls: { url: string; headers: Record<string, string> }[] = [];
    const cg = new CoinGecko({ env: {}, fetch: fakeFetch(calls) });
    await cg.search("bonk");
    await cg.search("bonk");
    expect(calls).toHaveLength(1);
  });

  it("serves the last good answer when CoinGecko rate-limits", async () => {
    let now = 0;
    let limited = false;
    const base = fakeFetch();
    const fetch = (async (input: string | URL | Request, init?: RequestInit) =>
      limited ? new Response("{}", { status: 429 }) : base(input, init)) as Fetch;
    const cg = new CoinGecko({ env: {}, fetch, now: () => now });
    expect((await cg.search("bonk"))[0].coinId).toBe("bonk");
    now = 10 * 60_000; limited = true;
    expect((await cg.search("bonk"))[0].coinId).toBe("bonk");
    await expect(cg.search("nothing-cached")).rejects.toThrow("CoinGecko is busy");
  });

  it("lists each trending token once and drops missing images", async () => {
    const tokens = await new CoinGecko({ env: {}, fetch: fakeFetch() }).trending();
    expect(tokens).toEqual([{ mint: SKR_MINT, name: "Seeker", symbol: "SKR", image: null, priceUsd: 0.0076, change24h: 5, volume24hUsd: 1000 }]);
  });

  it("lists listed Solana coins without stablecoins, gold or wrapped and staked copies", async () => {
    const coins = await new CoinGecko({ env: {}, fetch: fakeFetch() }).top();
    expect(coins.map(c => c.coinId)).toEqual(["solana", "seeker"]);
    expect(coins[0]).toMatchObject({ symbol: "SOL", priceUsd: 58.5, change24h: 2.8, chart: [1, 7, 8] });
  });

  it("charts a pool's candles for a range, oldest first", async () => {
    const cg = new CoinGecko({ env: {}, fetch: fakeFetch() });
    expect(await cg.chart("30d", { pool: POOL })).toEqual([0.007, 0.008]);
  });

  it("charts a listed coin from its market chart: the last hour, or a thinned day", async () => {
    const cg = new CoinGecko({ env: {}, fetch: fakeFetch() });
    const hour = await cg.chart("1h", { coinId: "solana" });
    expect(hour).toHaveLength(13);
    expect(hour.at(-1)).toBeCloseTo(52.87);
    const day = await cg.chart("1d", { coinId: "solana" });
    expect(day.length).toBeLessThanOrEqual(62);
    expect(day[0]).toBe(50);
    await expect(cg.chart("1d", {})).rejects.toThrow("Nothing to chart");
  });

  it("explains risk in plain words", () => {
    const s = safetyOf({ freeze_authority: "yes", mint_authority: "no", is_honeypot: "yes", holders: { count: 120 } }, 9000);
    expect(s.flags).toEqual([
      "Looks like a honeypot: you may not be able to sell",
      "The creator can freeze your tokens",
      "Thin liquidity: big buys move the price",
      "Only 120 holders",
    ]);
  });
});

describe("/pulse routes", () => {
  const build = () => {
    const app = Fastify();
    pulseRoutes(app, {
      cg: new CoinGecko({ env: {}, fetch: fakeFetch() }),
      rpc: async () => ({ value: [] }),
    });
    return app;
  };

  it("are open to the Seeker app without a Glyf account", () => {
    for (const p of ["/pulse/health", "/pulse/search?q=bonk", `/pulse/token/${SKR_MINT}`, "/pulse/coin/bonk",
      "/pulse/prices?mints=a", "/pulse/chart", "/pulse/top", "/pulse/trending", `/pulse/seeker/${SKR_MINT}`]) expect(isOpen(p)).toBe(true);
    expect(isOpen("/pulse/anything/else")).toBe(false);
  });

  it("answers search, token, prices, trending and the Seeker check", async () => {
    const app = build();
    expect((await app.inject(`/pulse/search?q=bonk`)).json().results[0].coinId).toBe("bonk");
    expect((await app.inject(`/pulse/search?q=${SKR_MINT}`)).json().mint).toBe(SKR_MINT);
    expect((await app.inject(`/pulse/token/${SKR_MINT}`)).json().token.symbol).toBe("SKR");
    expect((await app.inject(`/pulse/prices?mints=${SKR_MINT}`)).json().prices[SKR_MINT].usd).toBe(0.0076);
    expect((await app.inject(`/pulse/trending`)).json().tokens).toHaveLength(1);
    expect((await app.inject(`/pulse/seeker/${SKR_MINT}`)).json()).toEqual({ ok: true, seeker: false });
    expect((await app.inject(`/pulse/chart?range=30d&pool=${POOL}`)).json().points).toEqual([0.007, 0.008]);
    expect((await app.inject(`/pulse/chart?range=2y&coin=solana`)).statusCode).toBe(400);
    expect((await app.inject(`/pulse/health`)).json()).toEqual({ ok: true, plan: "public", source: "CoinGecko" });
  });

  it("turns bad input and unknown tokens into clear errors", async () => {
    const app = build();
    expect((await app.inject(`/pulse/token/notamint`)).statusCode).toBe(400);
    expect((await app.inject(`/pulse/token/So11111111111111111111111111111111111111112`)).statusCode).toBe(404);
    expect((await app.inject(`/pulse/coin/Bad Id`)).statusCode).toBe(404);
    expect((await app.inject(`/pulse/search`)).statusCode).toBe(400);
    expect((await app.inject(`/pulse/seeker/nope`)).statusCode).toBe(400);
  });
});
