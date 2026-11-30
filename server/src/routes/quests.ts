import type { FastifyInstance, FastifyRequest } from "fastify";
import { z } from "zod";
import { USDC_MAINNET, base58Decode, httpRpc, type Rpc } from "../lib/cryptopay.js";
import { verifySession } from "../lib/identity.js";
import {
  QUEST_MAGICBLOCK, QUEST_REWARD, QuestClaims, checkPrivatePayment, grantQuestReward,
} from "../lib/quests.js";
import { QuestLedger, QuestSweep } from "../lib/questsweep.js";
import { seekerMints } from "../lib/seeker.js";
import { Users } from "../lib/users.js";
import { privateFee } from "./wallet.js";

/**
 * POST /quests/magicblock/claim {signature} — the phone sends this right
 * after a private payment lands (wallet_flow.dart). The server reads that
 * transaction on Solana (lib/quests.ts) and, the first time for this account
 * and this wallet, adds a month of Plus, kept as a purchase named
 * "quest:magicblock:<user>" so it stacks and runs out like a gift code's.
 *
 * GET /quests/magicblock — whether the quest is on and this account has
 * done it.
 *
 * GET /quests/magicblock/done/<wallet> — MagicQuests' Pull check, open to
 * anyone (the answer is public on Solana anyway): `true` once that wallet
 * made a Glyf private payment of $1+ this quest week (lib/questsweep.ts).
 * It also hands out the month of Plus to the account that paid, if owed.
 */

const ClaimSchema = z.object({ signature: z.string().min(80).max(90) });
const PUBLIC_RPC = "https://api.mainnet-beta.solana.com";

export interface QuestDeps {
  sweep?: QuestSweep;
  users?: Users;
  claims?: QuestClaims;
  rpc?: Rpc;
  verifySessionToken?: (token: string) => Promise<string | null>;
  env?: NodeJS.ProcessEnv;
  now?: () => number;
}

export function questRoutes(app: FastifyInstance, deps: QuestDeps = {}): void {
  const users = deps.users ?? new Users();
  const claims = deps.claims ?? new QuestClaims();
  const session = deps.verifySessionToken ?? (async (t: string) => verifySession(t));
  const env = deps.env ?? process.env;
  const now = deps.now ?? Date.now;
  const rpc = (): Rpc => deps.rpc ?? httpRpc(env.SOLANA_RPC_URL || PUBLIC_RPC);
  const fee = () => privateFee(env);
  const live = () => env.GLYF_QUEST_MAGICBLOCK !== "off" && fee().bps > 0 && users.enabled && claims.enabled;
  const sweep = deps.sweep ?? makeQuestSweep({ users, claims, rpc, env, now });
  const answers = new Map<string, { at: number; done: boolean }>();

  app.get<{ Params: { wallet: string } }>("/quests/magicblock/done/:wallet", async (req, reply) => {
    const wallet = req.params.wallet.trim();
    if (!live() || !sweep.enabled || base58Decode(wallet)?.length !== 32) return reply.send(false);
    const cached = answers.get(wallet);
    if (cached && now() - cached.at < 20_000) return reply.send(cached.done);
    try {
      const done = await sweep.done(wallet);
      answers.set(wallet, { at: now(), done });
      if (answers.size > 5000) answers.clear();
      req.log.info({ done }, "quest_magicblock_pull");
      return reply.send(done);
    } catch (err) {
      req.log.warn({ err: err instanceof Error ? err.message : String(err) }, "quest_pull_failed");
      return reply.send(false);
    }
  });

  async function who(req: FastifyRequest): Promise<string | null> {
    const header = req.headers.authorization ?? "";
    const token = header.startsWith("Bearer ") ? header.slice(7).trim() : "";
    return token ? await session(token).catch(() => null) : null;
  }

  app.get("/quests/magicblock", async (req, reply) => {
    const id = await who(req);
    if (!id) return reply.code(401).send({ ok: false, error: "Sign in again" });
    if (!live()) return { ok: true, live: false, done: false, reward: QUEST_REWARD };
    try {
      return { ok: true, live: true, done: await claims.done(QUEST_MAGICBLOCK, id), reward: QUEST_REWARD };
    } catch {
      return reply.code(503).send({ ok: false, error: "Try again in a moment" });
    }
  });

  app.post("/quests/magicblock/claim", async (req, reply) => {
    const id = await who(req);
    if (!id) return reply.code(401).send({ ok: false, error: "Sign in again" });
    if (!live()) return reply.code(503).send({ ok: false, error: "The quest isn't on right now" });
    const parsed = ClaimSchema.safeParse(req.body);
    const signature = parsed.success ? parsed.data.signature.trim() : "";
    if (base58Decode(signature)?.length !== 64) {
      return reply.code(400).send({ ok: false, error: "That isn't a Solana transaction" });
    }

    try {
      if (await claims.done(QUEST_MAGICBLOCK, id)) {
        return reply.code(409).send({ ok: false, error: "This account already got its month of Plus" });
      }
      const { wallet: feeWallet, bps } = fee();
      const checked = await checkPrivatePayment(rpc(), {
        signature, feeWallet: feeWallet!, feeBps: bps, mint: env.GLYF_USDC_MINT?.trim() || USDC_MAINNET,
      });
      if (checked.status === "pending") return reply.code(202).send({ ok: false, pending: true });
      if (checked.status === "invalid") {
        return reply.code(422).send({
          ok: false,
          error: checked.reason === "too-small"
            ? "Send at least $1 privately to finish the quest"
            : "That isn't a private payment made in Glyf",
        });
      }

      if ((await seekerMints(rpc(), checked.wallet)).length === 0) {
        return reply.code(422).send({ ok: false, error: "The quest is for payments from a Seeker's wallet" });
      }
      const claimed = await grantQuestReward({ users, claims, now }, id, checked.wallet, signature);
      if (claimed !== "won") {
        return reply.code(409).send({
          ok: false,
          error: claimed === "account-done"
            ? "This account already got its month of Plus"
            : "This wallet already finished the quest",
        });
      }
      const { plan, expiresAt } = await users.refreshPlan(id);
      req.log.info({ plan }, "quest_magicblock_claimed");
      return { ok: true, plan, days: QUEST_REWARD.days, expiresAt: expiresAt?.toISOString() ?? null };
    } catch (err) {
      req.log.error({ err: err instanceof Error ? err.message : String(err) }, "quest_claim_failed");
      return reply.code(503).send({ ok: false, error: "Couldn't check the payment right now. Try again in a moment" });
    }
  });
}

/** The quest's sweep with this server's own settings, shared by the Pull
 *  check and POST /wallet/rpc (index.ts). Off with GLYF_QUEST_MAGICBLOCK=off. */
export function makeQuestSweep(deps: {
  users?: Users; claims?: QuestClaims; ledger?: QuestLedger; rpc?: () => Rpc;
  env?: NodeJS.ProcessEnv; now?: () => number;
} = {}): QuestSweep {
  const env = deps.env ?? process.env;
  const start = Date.parse(env.GLYF_QUEST_START ?? "");
  return new QuestSweep({
    users: deps.users ?? new Users(),
    claims: deps.claims ?? new QuestClaims(),
    ledger: deps.ledger ?? new QuestLedger(),
    rpc: deps.rpc ?? (() => httpRpc(env.SOLANA_RPC_URL || PUBLIC_RPC)),
    fee: () => {
      const { wallet, bps } = privateFee(env);
      if (env.GLYF_QUEST_MAGICBLOCK === "off" || !wallet || bps <= 0) return null;
      return { feeWallet: wallet, feeBps: bps, mint: env.GLYF_USDC_MINT?.trim() || USDC_MAINNET };
    },
    ...(Number.isFinite(start) ? { start } : {}),
    now: deps.now,
  });
}
