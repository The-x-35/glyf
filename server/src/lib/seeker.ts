/**
 * Whether a wallet belongs to a Seeker phone: it holds a Seeker Genesis
 * Token (SGT), the soulbound Token-2022 mint every Seeker gets
 * (docs.solanamobile.com/solana-mobile-stack/seeker-genesis-token). Checked
 * the way Solana Mobile's own verifier does: the mint's authority, metadata
 * pointer and token-group membership must all be the SGT's, and the wallet's
 * account must still hold it (a wallet keeps an empty account after the
 * token leaves). Plain JSON-RPC: jsonParsed gives the Token-2022 extensions.
 *
 * Who owns the wallet is proven elsewhere: the MagicBlock quest only asks
 * this about the wallet that signed the payment.
 */
import type { Rpc } from "./cryptopay.js";

export const TOKEN_2022 = "TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb";
export const SGT_AUTHORITY = "GT2zuHVaZQYZSyQMgJPLzvkmyztfyXg2NJunqFp4p3A4";
export const SGT_GROUP = "GT22s89nU4iWFkNXj1Bw6uYhJJWDRPpShHt4Bk8f99Te";

interface Extension { extension?: string; state?: Record<string, unknown> }
interface ParsedMint { owner?: string; data?: { parsed?: { info?: { mintAuthority?: string; extensions?: Extension[] } } } }

/** Whether a mint account (getMultipleAccounts, jsonParsed) is an SGT. */
export function isSgtMint(account: ParsedMint | null | undefined): boolean {
  if (account?.owner !== TOKEN_2022) return false;
  const info = account.data?.parsed?.info;
  if (info?.mintAuthority !== SGT_AUTHORITY) return false;
  const ext = (name: string) => info.extensions?.find(e => e.extension === name)?.state;
  const pointer = ext("metadataPointer");
  const member = ext("tokenGroupMember");
  return pointer?.authority === SGT_AUTHORITY && pointer?.metadataAddress === SGT_GROUP
    && member?.group === SGT_GROUP;
}

/** The Seeker Genesis Tokens [wallet] holds now (mint addresses). */
export async function seekerMints(rpc: Rpc, wallet: string): Promise<string[]> {
  const res = await rpc("getTokenAccountsByOwner",
    [wallet, { programId: TOKEN_2022 }, { encoding: "jsonParsed", commitment: "confirmed" }]) as
    { value?: { account?: { data?: { parsed?: { info?: { mint?: string; tokenAmount?: { amount?: string } } } } } }[] } | null;
  const mints = (res?.value ?? [])
    .map(a => a.account?.data?.parsed?.info)
    .filter(i => i?.mint && i.tokenAmount?.amount && i.tokenAmount.amount !== "0")
    .map(i => i!.mint!);
  const found: string[] = [];
  for (let i = 0; i < mints.length; i += 100) {
    const batch = mints.slice(i, i + 100);
    const accounts = await rpc("getMultipleAccounts", [batch, { encoding: "jsonParsed", commitment: "confirmed" }]) as
      { value?: (ParsedMint | null)[] } | null;
    (accounts?.value ?? []).forEach((a, j) => { if (isSgtMint(a)) found.push(batch[j]); });
  }
  return found;
}
