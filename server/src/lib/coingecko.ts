/**
 * CoinGecko market data for Glyf Pulse (the Seeker app in ../glyf-pulse) and
 * anything else on this server that wants a token card. The app never holds
 * a key: it calls /pulse/* here and this file adds the key.
 *
 * Keys, best first:
 *   COINGECKO_API_KEY       a paid key (Analyst and up): pro-api.coingecko.com
 *   COINGECKO_DEMO_API_KEY  a free Demo key: api.coingecko.com
 *   neither                 the keyless public API, and CoinGecko's
 *                           GeckoTerminal API for onchain data (rate limited
 *                           hard: development only)
 *
 * Answers are cached in memory for a short while, so a card opened by many
 * phones at once costs CoinGecko one call.
 */

export type Fetch = typeof fetch;

export interface CoinGeckoDeps {
  env?: NodeJS.ProcessEnv;
  fetch?: Fetch;
  now?: () => number;
}

export class CoinGeckoError extends Error {
  constructor(message: string, readonly status: number) { super(message); }
}

const PRO = "https://pro-api.coingecko.com/api/v3";
const PUBLIC = "https://api.coingecko.com/api/v3";
const TERMINAL = "https://api.geckoterminal.com/api/v2";

export const SOL_MINT = "So11111111111111111111111111111111111111112";
export const SKR_MINT = "SKRbvo6Gf7GondiT3BbTfuRDPqLWei4j2Qy2NPGZhW3";

const BASE58 = /^[1-9A-HJ-NP-Za-km-z]{32,44}$/;
export const isMint = (s: string): boolean => BASE58.test(s);

const num = (v: unknown): number | null => {
  if (v === null || v === undefined || v === "") return null;
  const n = typeof v === "number" ? v : Number(v);
  return Number.isFinite(n) ? n : null;
};

/** A token as the app shows it. Every number may be missing. */
export interface TokenCard {
  mint: string | null;
  coinId: string | null;
  name: string;
  symbol: string;
  image: string | null;
  priceUsd: number | null;
  change24h: number | null;
  marketCapUsd: number | null;
  fdvUsd: number | null;
  volume24hUsd: number | null;
  liquidityUsd: number | null;
  /** Hourly closes for the last day, oldest first (or a 7-day line for coins without a pool). */
  chart: number[];
  topPool: { address: string; name: string; dex: string | null; createdAt: string | null; liquidityUsd: number | null } | null;
  safety: Safety | null;
}

export interface Safety {
  /** CoinGecko's GT Score, 0–100. */
  score: number | null;
  verified: boolean;
  mintAuthority: boolean | null;
  freezeAuthority: boolean | null;
  holders: number | null;
  top10Percent: number | null;
  honeypot: boolean | null;
  /** Plain-language flags, worst first. */
  flags: string[];
}

export interface SearchHit { coinId: string; name: string; symbol: string; image: string | null; rank: number | null }

export class CoinGecko {
  private readonly env: NodeJS.ProcessEnv;
  private readonly fetch: Fetch;
  private readonly now: () => number;
  private readonly cache = new Map<string, { at: number; value: unknown }>();

  constructor(deps: CoinGeckoDeps = {}) {
    this.env = deps.env ?? process.env;
    this.fetch = deps.fetch ?? fetch;
    this.now = deps.now ?? Date.now;
  }

  /** Which CoinGecko API this server is on, for /pulse/health. */
  get plan(): "pro" | "demo" | "public" {
    if (this.env.COINGECKO_API_KEY?.trim()) return "pro";
    if (this.env.COINGECKO_DEMO_API_KEY?.trim()) return "demo";
    return "public";
  }

  /** GET a CoinGecko path (e.g. "/search?query=bonk"). Onchain paths start
   *  with "/onchain"; without a key they go to GeckoTerminal instead. */
  async get<T = unknown>(path: string, ttlMs = 30_000): Promise<T> {
    const hit = this.cache.get(path);
    if (hit && this.now() - hit.at < ttlMs) return hit.value as T;

    const pro = this.env.COINGECKO_API_KEY?.trim();
    const demo = this.env.COINGECKO_DEMO_API_KEY?.trim();
    let url: string;
    const headers: Record<string, string> = { accept: "application/json" };
    if (pro) {
      url = PRO + path;
      headers["x-cg-pro-api-key"] = pro;
    } else if (demo) {
      url = PUBLIC + path;
      headers["x-cg-demo-api-key"] = demo;
    } else if (path.startsWith("/onchain/")) {
      url = TERMINAL + path.slice("/onchain".length);
    } else {
      url = PUBLIC + path;
    }

    let res: Response;
    try {
      res = await this.fetch(url, { headers, signal: AbortSignal.timeout(10_000) });
    } catch (err) {
      if (hit) return hit.value as T;
      throw new CoinGeckoError("CoinGecko didn't answer. Try again in a moment", 502);
    }
    if (!res.ok) {
      // Rate limited or down: an answer from a few minutes ago beats none.
      if (hit && res.status !== 404) return hit.value as T;
      throw new CoinGeckoError(res.status === 429 ? "CoinGecko is busy. Try again in a moment" : `CoinGecko answered ${res.status}`,
        res.status === 404 ? 404 : res.status === 429 ? 429 : 502);
    }
    const value = await res.json() as T;
    this.cache.set(path, { at: this.now(), value });
    if (this.cache.size > 2000) this.cache.clear();
    return value;
  }

  /** Coins matching what someone typed ("bonk", "$skr"), best first. */
  async search(query: string): Promise<SearchHit[]> {
    const q = query.replace(/^\$/, "").trim();
    if (!q) return [];
    const res = await this.get<{ coins?: { id: string; name: string; symbol: string; thumb?: string; large?: string; market_cap_rank?: number | null }[] }>(
      `/search?query=${encodeURIComponent(q)}`, 300_000);
    return (res.coins ?? []).slice(0, 10).map(c => ({
      coinId: c.id, name: c.name, symbol: c.symbol.toUpperCase(),
      image: c.large ?? c.thumb ?? null, rank: c.market_cap_rank ?? null,
    }));
  }

  /** A listed coin by its CoinGecko id, with its Solana mint's onchain card merged in when it has one. */
  async coin(id: string): Promise<TokenCard> {
    if (!/^[a-z0-9-]{1,80}$/.test(id)) throw new CoinGeckoError("Unknown coin", 404);
    const c = await this.get<CoinResponse>(
      `/coins/${id}?localization=false&tickers=false&community_data=false&developer_data=false&sparkline=true`, 60_000);
    const md = c.market_data ?? {};
    const mint = c.platforms?.solana || (id === "solana" ? SOL_MINT : null);
    const base: TokenCard = {
      mint: mint || null,
      coinId: c.id,
      name: c.name,
      symbol: (c.symbol ?? "").toUpperCase(),
      image: c.image?.large ?? c.image?.small ?? null,
      priceUsd: num(md.current_price?.usd),
      change24h: num(md.price_change_percentage_24h),
      marketCapUsd: num(md.market_cap?.usd),
      fdvUsd: num(md.fully_diluted_valuation?.usd),
      volume24hUsd: num(md.total_volume?.usd),
      liquidityUsd: null,
      chart: (md.sparkline_7d?.price ?? []).filter((p): p is number => typeof p === "number"),
      topPool: null,
      safety: null,
    };
    if (!mint || mint === SOL_MINT) return base;
    try {
      const onchain = await this.token(mint);
      return {
        ...base,
        liquidityUsd: onchain.liquidityUsd,
        topPool: onchain.topPool,
        safety: onchain.safety,
        chart: onchain.chart.length >= 6 ? onchain.chart : base.chart,
        priceUsd: base.priceUsd ?? onchain.priceUsd,
      };
    } catch {
      return base;
    }
  }

  /** Any Solana token by mint address: price, liquidity, its biggest pool,
   *  the last day's hourly chart and what CoinGecko knows about its safety. */
  async token(mint: string): Promise<TokenCard> {
    if (!isMint(mint)) throw new CoinGeckoError("That isn't a Solana token address", 400);
    const token = await this.get<TokenResponse>(`/onchain/networks/solana/tokens/${mint}?include=top_pools`, 30_000);
    const a = token.data?.attributes;
    if (!a) throw new CoinGeckoError("CoinGecko doesn't know that token", 404);

    const pools = (token.included ?? []).filter(p => p.type === "pool");
    const pool = pools[0];
    const pa = pool?.attributes;
    const [info, chart] = await Promise.all([
      this.get<InfoResponse>(`/onchain/networks/solana/tokens/${mint}/info`, 600_000).catch(() => null),
      pa?.address
        ? this.get<OhlcvResponse>(`/onchain/networks/solana/pools/${pa.address}/ohlcv/hour?aggregate=1&limit=24&currency=usd&token=base`, 120_000)
          .then(o => (o.data?.attributes?.ohlcv_list ?? []).map(row => num(row[4])).filter((n): n is number => n !== null).reverse())
          .catch(() => [] as number[])
        : Promise.resolve([] as number[]),
    ]);

    return {
      mint,
      coinId: a.coingecko_coin_id ?? null,
      name: a.name ?? "Unknown token",
      symbol: (a.symbol ?? "").toUpperCase(),
      image: a.image_url && a.image_url !== "missing.png" ? a.image_url : null,
      priceUsd: num(a.price_usd),
      change24h: num(pa?.price_change_percentage?.h24),
      marketCapUsd: num(a.market_cap_usd),
      fdvUsd: num(a.fdv_usd),
      volume24hUsd: num(a.volume_usd?.h24),
      liquidityUsd: num(a.total_reserve_in_usd),
      chart,
      topPool: pa?.address ? {
        address: pa.address,
        name: pa.name ?? "",
        dex: pool?.relationships?.dex?.data?.id ?? null,
        createdAt: pa.pool_created_at ?? null,
        liquidityUsd: num(pa.reserve_in_usd),
      } : null,
      safety: info?.data?.attributes ? safetyOf(info.data.attributes, num(a.total_reserve_in_usd)) : null,
    };
  }

  /**
   * A price line for the card's range chips: closes oldest first. A pool's
   * onchain candles when the token has one, else the listed coin's market chart.
   */
  async chart(range: ChartRange, by: { pool?: string; coinId?: string }): Promise<number[]> {
    if (by.pool && isMint(by.pool)) {
      const [frame, aggregate, limit] = POOL_FRAMES[range];
      const o = await this.get<OhlcvResponse>(
        `/onchain/networks/solana/pools/${by.pool}/ohlcv/${frame}?aggregate=${aggregate}&limit=${limit}&currency=usd&token=base`,
        range === "1h" ? 30_000 : 120_000);
      return (o.data?.attributes?.ohlcv_list ?? []).map(row => num(row[4])).filter((n): n is number => n !== null).reverse();
    }
    if (by.coinId && /^[a-z0-9-]{1,80}$/.test(by.coinId)) {
      const days = range === "30d" ? 30 : range === "7d" ? 7 : 1;
      const o = await this.get<{ prices?: [number, number][] }>(
        `/coins/${by.coinId}/market_chart?vs_currency=usd&days=${days}`, range === "1h" ? 30_000 : 120_000);
      let pts = (o.prices ?? []).map(p => num(p[1])).filter((n): n is number => n !== null);
      if (range === "1h") pts = pts.slice(-13);
      // Thin long series to ~60 points: enough for a phone-width line.
      const step = Math.max(1, Math.ceil(pts.length / 60));
      return pts.filter((_, i) => i % step === 0 || i === pts.length - 1);
    }
    throw new CoinGeckoError("Nothing to chart", 400);
  }

  /** Prices for up to 30 mints at once: { mint: { usd, change24h } }. */
  async prices(mints: string[]): Promise<Record<string, { usd: number; change24h: number | null }>> {
    const list = [...new Set(mints.filter(isMint))].slice(0, 30);
    if (list.length === 0) return {};
    const res = await this.get<PriceResponse>(
      `/onchain/simple/networks/solana/token_price/${list.join(",")}?include_24hr_price_change=true`, 20_000);
    const attrs = res.data?.attributes;
    const out: Record<string, { usd: number; change24h: number | null }> = {};
    for (const mint of list) {
      const usd = num(attrs?.token_prices?.[mint]);
      if (usd !== null) out[mint] = { usd, change24h: num(attrs?.h24_price_change_percentage?.[mint]) };
    }
    return out;
  }

  /** The Solana ecosystem's biggest listed coins by 24h volume, with a 7-day
   *  line each. Listed coins only (no raw pools), minus stablecoins and
   *  wrapped or staked copies, so the list is safe to show anyone. */
  async top(): Promise<TopCoin[]> {
    const res = await this.get<MarketRow[]>(
      `/coins/markets?vs_currency=usd&category=solana-ecosystem&order=volume_desc&per_page=60&page=1&sparkline=true&price_change_percentage=24h`, 120_000);
    const copy = /wrapped|bridged|staked|liquid-staking|-sol$|^b?bsol|msol|jitosol|bnsol/i;
    return (res ?? [])
      .filter(c => {
        const price = num(c.current_price);
        if (price === null) return false;
        if (/usd|eur|gold|paxg|xaut/i.test(c.symbol) && price > 0.9) return false;
        if (Math.abs(price - 1) < 0.03) return false;
        return !copy.test(c.id) && !copy.test(c.name);
      })
      .slice(0, 15)
      .map(c => {
        const line = (c.sparkline_in_7d?.price ?? []).filter((p): p is number => typeof p === "number");
        return {
          coinId: c.id, name: c.name, symbol: c.symbol.toUpperCase(), image: c.image ?? null,
          priceUsd: num(c.current_price), change24h: num(c.price_change_percentage_24h),
          volume24hUsd: num(c.total_volume),
          // Every 6th hourly point: enough for a row's sparkline, a fraction of the bytes.
          chart: line.filter((_, i) => i % 6 === 0 || i === line.length - 1),
        };
      });
  }

  /** What's moving on Solana right now: the base tokens of the trending pools. */
  async trending(): Promise<TrendingToken[]> {
    const res = await this.get<TrendingResponse>(`/onchain/networks/solana/trending_pools?include=base_token&page=1`, 120_000);
    const tokens = new Map((res.included ?? []).filter(t => t.type === "token").map(t => [t.id, t.attributes ?? {}]));
    const seen = new Set<string>();
    const out: TrendingToken[] = [];
    for (const p of res.data ?? []) {
      const ref = p.relationships?.base_token?.data?.id;
      const mint = ref?.replace(/^solana_/, "");
      if (!mint || seen.has(mint) || mint === SOL_MINT) continue;
      seen.add(mint);
      const t = tokens.get(ref!) ?? {};
      out.push({
        mint,
        name: t.name ?? p.attributes?.name?.split(" / ")[0] ?? "Token",
        symbol: (t.symbol ?? p.attributes?.name?.split(" / ")[0] ?? "").toUpperCase(),
        image: t.image_url && t.image_url !== "missing.png" ? t.image_url : null,
        priceUsd: num(p.attributes?.base_token_price_usd),
        change24h: num(p.attributes?.price_change_percentage?.h24),
        volume24hUsd: num(p.attributes?.volume_usd?.h24),
      });
      if (out.length >= 15) break;
    }
    return out;
  }
}

export type ChartRange = "1h" | "1d" | "7d" | "30d";
export const CHART_RANGES: readonly ChartRange[] = ["1h", "1d", "7d", "30d"];
/** GeckoTerminal candle frame, aggregate and count for each range. */
const POOL_FRAMES: Record<ChartRange, [string, number, number]> = {
  "1h": ["minute", 1, 60],
  "1d": ["hour", 1, 24],
  "7d": ["hour", 4, 42],
  "30d": ["day", 1, 30],
};

export interface TopCoin {
  coinId: string; name: string; symbol: string; image: string | null;
  priceUsd: number | null; change24h: number | null; volume24hUsd: number | null; chart: number[];
}

interface MarketRow {
  id: string; symbol: string; name: string; image?: string; current_price?: number | null;
  price_change_percentage_24h?: number | null; total_volume?: number | null; sparkline_in_7d?: { price?: (number | null)[] };
}

export interface TrendingToken {
  mint: string; name: string; symbol: string; image: string | null;
  priceUsd: number | null; change24h: number | null; volume24hUsd: number | null;
}

/** CoinGecko's token info turned into the few things a buyer should know. */
export function safetyOf(info: InfoAttributes, liquidityUsd: number | null): Safety {
  const yes = (v: unknown): boolean | null => v === "yes" || v === true ? true : v === "no" || v === false ? false : null;
  const mintAuthority = yes(info.mint_authority);
  const freezeAuthority = yes(info.freeze_authority);
  const honeypot = yes(info.is_honeypot);
  const top10 = num(info.holders?.distribution_percentage?.top_10);
  const holders = num(info.holders?.count);
  const flags: string[] = [];
  if (honeypot) flags.push("Looks like a honeypot: you may not be able to sell");
  if (freezeAuthority) flags.push("The creator can freeze your tokens");
  if (mintAuthority) flags.push("The creator can still mint more");
  if (top10 !== null && top10 >= 50) flags.push(`Top 10 wallets hold ${Math.round(top10)}%`);
  if (liquidityUsd !== null && liquidityUsd < 25_000) flags.push("Thin liquidity: big buys move the price");
  if (holders !== null && holders < 500) flags.push(`Only ${holders.toLocaleString("en-US")} holders`);
  return {
    score: num(info.gt_score),
    verified: info.gt_verified === true,
    mintAuthority, freezeAuthority, holders, top10Percent: top10, honeypot, flags,
  };
}

interface CoinResponse {
  id: string; name: string; symbol?: string;
  image?: { large?: string; small?: string };
  platforms?: Record<string, string>;
  market_data?: {
    current_price?: { usd?: number }; price_change_percentage_24h?: number;
    market_cap?: { usd?: number }; fully_diluted_valuation?: { usd?: number };
    total_volume?: { usd?: number }; sparkline_7d?: { price?: (number | null)[] };
  };
}

interface TokenResponse {
  data?: { attributes?: {
    name?: string; symbol?: string; image_url?: string; coingecko_coin_id?: string | null;
    price_usd?: string; fdv_usd?: string; market_cap_usd?: string | null;
    total_reserve_in_usd?: string; volume_usd?: { h24?: string };
  } };
  included?: { type: string; attributes?: {
    address?: string; name?: string; pool_created_at?: string; reserve_in_usd?: string;
    price_change_percentage?: { h24?: string };
  }; relationships?: { dex?: { data?: { id?: string } } } }[];
}

export interface InfoAttributes {
  gt_score?: number | null; gt_verified?: boolean;
  mint_authority?: string | null; freeze_authority?: string | null; is_honeypot?: string | null;
  holders?: { count?: number | null; distribution_percentage?: { top_10?: string | null } } | null;
}
interface InfoResponse { data?: { attributes?: InfoAttributes } }
interface OhlcvResponse { data?: { attributes?: { ohlcv_list?: (number | string)[][] } } }
interface PriceResponse { data?: { attributes?: { token_prices?: Record<string, string | null>; h24_price_change_percentage?: Record<string, string | null> } } }
interface TrendingResponse {
  data?: { attributes?: { name?: string; base_token_price_usd?: string; price_change_percentage?: { h24?: string }; volume_usd?: { h24?: string } };
    relationships?: { base_token?: { data?: { id?: string } } } }[];
  included?: { id: string; type: string; attributes?: { name?: string; symbol?: string; image_url?: string } }[];
}
