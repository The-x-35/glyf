import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import type { Rpc } from "../src/lib/cryptopay.js";
import { isSgtMint, seekerMints } from "../src/lib/seeker.js";

/** A real Seeker Genesis Token mint (5mXb…), as mainnet's getMultipleAccounts returns it. */
const sgt = JSON.parse(readFileSync(new URL("./fixtures/seeker-genesis-mint.json", import.meta.url), "utf8"));
const clone = () => JSON.parse(JSON.stringify(sgt));

describe("Seeker Genesis Token", () => {
  it("recognises a real one", () => {
    expect(isSgtMint(sgt)).toBe(true);
  });

  it("turns down look-alikes", () => {
    const otherGroup = clone();
    otherGroup.data.parsed.info.extensions.find((e: { extension: string }) => e.extension === "tokenGroupMember")
      .state.group = "11111111111111111111111111111111";
    expect(isSgtMint(otherGroup)).toBe(false);
    const otherAuthority = clone();
    otherAuthority.data.parsed.info.mintAuthority = "11111111111111111111111111111111";
    expect(isSgtMint(otherAuthority)).toBe(false);
    const classicToken = { ...clone(), owner: "TokenkegQfeZyiNwAJbNbGKPFXCWuBvf9Ss623VQ5DA" };
    expect(isSgtMint(classicToken)).toBe(false);
    expect(isSgtMint(null)).toBe(false);
  });

  it("counts only tokens the wallet still holds", async () => {
    const account = (mint: string, amount: string) =>
      ({ account: { data: { parsed: { info: { mint, tokenAmount: { amount } } } } } });
    const asked: string[][] = [];
    const rpc: Rpc = async (method, params) => {
      if (method === "getTokenAccountsByOwner") {
        return { value: [account("SgtHeld", "1"), account("SgtGone", "0"), account("NotSgt", "5")] };
      }
      asked.push(params[0] as string[]);
      return { value: [sgt, { owner: "TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb", data: { parsed: { info: {} } } }] };
    };
    expect(await seekerMints(rpc, "wallet")).toEqual(["SgtHeld"]);
    expect(asked).toEqual([["SgtHeld", "NotSgt"]]);
  });
});
