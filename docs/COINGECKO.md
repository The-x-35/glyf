# Glyf × CoinGecko: a token's market card inside the keyboard

**Track:** Long Tail, Seeker Mobile Apps with CoinGecko Data (CoinGecko API × Superteam).

Glyf is an AI keyboard for Android and iPhone. This entry adds one feature,
built from 6 Dec 2026: type a cashtag in any chat (`$bonk`, `$wif`, `$sol`,
`$skr`) and the keyboard's price chip gets a **Chart** button. Tap it and
CoinGecko's market card opens over the keys, in the app you are typing in:
price, a 1H / 24H / 7D / 30D line you can drag along, market cap, volume,
liquidity, the token's worst safety flag, and **Buy** and **Sell**. Buy and Sell
build a Jupiter swap on the phone and sign it through **Mobile Wallet Adapter**
(the Seeker's wallet, or Fake Wallet on an emulator). You never leave the chat.

Why it only makes sense on a phone: people talk about tokens in Telegram,
WhatsApp and X on their phones. Today that means leaving the chat, opening a
tracker, then a wallet. Glyf puts the price, the chart and the trade where the
cashtag was typed.

| Cashtag → price chip | CoinGecko card | Buy | Wallet signs (MWA) | Done |
|---|---|---|---|---|
| ![](coingecko-shots/1-chip.png) | ![](coingecko-shots/2-card.png) | ![](coingecko-shots/3-buy.png) | ![](coingecko-shots/4-sign.png) | ![](coingecko-shots/5-signed.png) |

**Demo (57 s):** DEMO_LINK

## Install

- APK: **[glyf-coingecko.apk](https://github.com/The-x-35/glyf/releases/download/coingecko-seeker-1/glyf-coingecko.apk)** (Android 9+, Seeker or any phone or emulator; the Solana dApp Store build).
- Settings → System → Keyboard → On-screen keyboard → turn on **Glyf**, then
  switch to it in any text field.
- A wallet that speaks Mobile Wallet Adapter: the Seeker's own wallet, or
  [Fake Wallet](https://github.com/solana-mobile/mobile-wallet-adapter/tree/main/android/fakewallet)
  on an emulator.

### Signing in as a judge

Open Glyf. Either sign in with Google, or use the **review account**, which
holds **demo funds** so Buy reaches your wallet's signature without real SOL:

1. On the sign-in screen, **tap the orb three times**.
2. Enter the reviewer password from the submission notes.
3. Profile → **Wallet** → turn on **Crypto in the keyboard**, then **Connect**
   your wallet (Fake Wallet: Authorize). Tapping Buy with it off brings you
   to this page too.

On the review account the Buy panel shows **◎ 1 demo**, the wallet signs the
order, and nothing is sent: the result says *"Review account: demo funds,
nothing was sent"*. On any other account Buy and Sell are real swaps.

## Try it (do X, see Y)

1. In any chat, type `buying $bonk`. The strip shows `1 BONK = $0.00000…`
   with **Chart** beside Insert. (Free on every plan.)
2. Tap **Chart**. The card opens over the keys: price, the 24H line and change,
   MCap / Vol / Liq, a safety flag, and the CoinGecko credit.
3. Tap 1H, 7D or 30D; drag along the line to read any point.
4. Tap **Buy** → tap the amount → `0.001` → Done → **Buy BONK**. Your MWA wallet
   opens and asks to sign; approve it. **Sell** works the same way, paid in the
   token, into USDC.

## How the CoinGecko API is used

CoinGecko data is the card: every number and the line come from it. The key
never ships in the APK: the phone calls Glyf's API (`/market/card`,
`/market/chart`, session-gated) and the server calls CoinGecko with the key
(`server/src/lib/coingecko.ts`, `server/src/routes/market.ts`).

| What the card shows | CoinGecko endpoint |
|---|---|
| Price, FDV / market cap, volume, liquidity, top pool | `/onchain/networks/solana/tokens/{mint}?include=top_pools` |
| Safety flag (honeypot, freeze or mint authority, top-10 holders' share) | `/onchain/networks/solana/tokens/{mint}/info` |
| The 1H / 24H / 7D / 30D line for long-tail tokens | `/onchain/networks/solana/pools/{pool}/ohlcv/{minute,hour,day}` |
| The line for listed coins (SOL, JUP…) | `/coins/{id}/market_chart` |
| Many cashtags priced at once (the strip) | `/onchain/simple/networks/solana/token_price/{mints}` |
| Coin details | `/coins/{id}` |

Answers are cached for 20 s to 10 min per kind, and when CoinGecko rate-limits
or doesn't answer the server serves the last good answer instead of an error.
CoinGecko is credited on the card wherever its data shows.

## How Solana Mobile is used

- **Mobile Wallet Adapter** (`app/lib/wallet/mwa.dart`, `solana_mobile_client`):
  Connect authorizes the wallet; Buy and Sell hand the swap transaction, built on
  the phone from Jupiter's order, to the wallet to sign. Glyf never holds a key.
- The keyboard and the app name the wallet that will sign: the phone's MWA
  wallet first, Phantom only where no MWA wallet exists.
- Seeker: `$skr` prices like any other cashtag and opens its card; the app ships
  a dApp Store build (flavor `dappStore`, its own signing key), and Glyf is
  live on the Solana dApp Store.

## Built for this track (from 1 Dec 2026)

- `ec9f530` API: `/market/card` and `/market/chart` (CoinGecko, session-gated,
  last-good-answer fallback).
- `e409593` Both keyboards: **Chart** on a token's price chip, the market card
  over the keys (price, draggable range line, MCap/Vol/Liq, safety flag,
  credit), Buy and Sell.
- `e3cd765` Buy/Sell with the wallet off open the wallet switch.
- `60c400f` The screen between the keyboard and the wallet names the MWA wallet.
- `7ad191f` Cashtag prices and the chart are free on every plan; the review
  account's demo funds (sign, never send).
- `42296f4` The demo balance is labelled on the Buy panel.
- `363d970` The plan is the server's word: the keyboard asks the server each
  time it opens (a plan ticket the server signs, ECDSA P-256), and the
  server refuses paid routes to free accounts.
- `2b2ef37` The wallet's switch lives on Profile › Wallet; Buy or Sell with it
  off opens that page, and once on they open the Buy panel in the keyboard.
- Tests: `app/android/app/src/test/.../MarketPanelTest.kt`, `DemoFundsTest.kt`,
  `EntitlementsTest.kt`; `app/test/wallet/review_funds_test.dart`,
  `wallet_name_test.dart`, `wallet_switch_test.dart`; `ServerPlanTest.kt`, `ServerPlanTests.swift`, `server/test/planticket.test.ts`; `app/ios/RunnerTests/MarketMathTests.swift`.

Everything else in this repo (the keyboard, AI, vault, calendar…) predates
1 Dec and is not part of the entry.

## Run it yourself

```bash
cd server && cp .env.example .env   # add COINGECKO_API_KEY (or COINGECKO_DEMO_API_KEY)
npm install && npm run dev          # API on :8787
curl "localhost:8787/market/health"
```

Android: `cd app && flutter build apk --flavor play --debug`; a debug build
talks to `http://10.0.2.2:8787`.
