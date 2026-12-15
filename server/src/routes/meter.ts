import type { FastifyInstance } from "fastify";
import type { KeyObject } from "node:crypto";
import type { Guard } from "../lib/guard.js";
import { signTicket, ticketKeyFromEnv } from "../lib/planTicket.js";

/** §6.16: the remaining-runs chip and the app's plan card read this. Signed
 *  in, it answers for the account; signed out, for the phone. The plan comes
 *  with it, so the app never claims a plan the server is not enforcing.
 *
 *  The keyboards ask it every time they open and take the plan from here,
 *  never from the phone's settings file; `ticket` is that plan signed for
 *  this phone (lib/planTicket.ts), kept for when the keyboard is offline. */
export function meterRoutes(app: FastifyInstance, guard: Guard,
  opts: { ticketKey?: KeyObject | null } = {}): void {
  const key = opts.ticketKey !== undefined ? opts.ticketKey : ticketKeyFromEnv();
  app.get<{ Params: { deviceId: string } }>("/meter/:deviceId", async req => {
    const deviceId = req.params.deviceId.slice(0, 128);
    const status = await guard.status(req, deviceId);
    return key && deviceId ? { ...status, ticket: signTicket(key, status.plan, deviceId) } : status;
  });
}
