import type { Metadata } from "next";
import Wordmark from "../../components/Wordmark";
import OpenGlyf from "./open-glyf";

export const metadata: Metadata = {
  title: "Back to Glyf · Glyf",
  robots: { index: false, follow: false },
};

// OpenRouter sends the person here after they allow Glyf (OAuth PKCE): the
// one-time code goes straight on to the app, which swaps it for a key with
// the verifier only it holds. Nothing is kept or logged here.
export const dynamic = "force-dynamic";

/** OpenRouter's codes are URL-safe; anything else is not passed on. */
function cleanCode(value: string | string[] | undefined): string | null {
  const v = Array.isArray(value) ? value[0] : value;
  return v && /^[A-Za-z0-9._~-]{1,512}$/.test(v) ? v : null;
}

export default async function OpenRouterCallback({
  searchParams,
}: {
  searchParams: Promise<Record<string, string | string[] | undefined>>;
}) {
  const code = cleanCode((await searchParams).code);
  const href = code ? `glyf://openrouter?code=${encodeURIComponent(code)}` : "glyf://openrouter";

  return (
    <>
      <header className="nav">
        <div className="wrap nav-inner">
          <Wordmark href="/" label="Glyf home" />
        </div>
      </header>
      <main className="legal">
        <div className="legal-inner">
          <h1>{code ? "Back to Glyf" : "Something went wrong"}</h1>
          <p>
            <OpenGlyf href={href} auto={code !== null} />
          </p>
        </div>
      </main>
    </>
  );
}
