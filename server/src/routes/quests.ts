import type { FastifyInstance, FastifyRequest } from "fastify";
import { z } from "zod";
import { USDC_MAINNET, base58Decode, httpRpc, type Rpc } from "../lib/cryptopay.js";
import { verifySession } from "../lib/identity.js";
import {
  QUEST_MAGICBLOCK, QUEST_REWARD, QuestClaims, checkPrivatePayment,
} from "../lib/quests.js";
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
 */

const ClaimSchema = z.object({ signature: z.string().min(80).max(90) });
const DAY = 24 * 3600 * 1000;
const PUBLIC_RPC = "https://api.mainnet-beta.solana.com";

export interface QuestDeps {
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

      const claimed = await claims.claim(QUEST_MAGICBLOCK, id, checked.wallet, signature);
      if (claimed !== "won") {
        return reply.code(409).send({
          ok: false,
          error: claimed === "account-done"
            ? "This account already got its month of Plus"
            : "This wallet already finished the quest",
        });
      }
      try {
        const current = await users.refreshPlan(id);
        const runsTo = current.plan === QUEST_REWARD.plan ? current.expiresAt?.getTime() ?? 0 : 0;
        await users.recordPurchase(id, {
          originalTransactionId: `quest:magicblock:${id}`,
          productId: `quest.${QUEST_REWARD.plan}.${QUEST_REWARD.days}d`,
          plan: QUEST_REWARD.plan,
          expiresAt: new Date(Math.max(now(), runsTo) + QUEST_REWARD.days * DAY),
          environment: "quest",
        });
      } catch (err) {
        await claims.release(QUEST_MAGICBLOCK, id).catch(() => {});
        throw err;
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
