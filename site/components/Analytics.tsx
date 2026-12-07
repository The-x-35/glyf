import Script from "next/script";

/** Google Analytics 4 for the website only (never the app or keyboards).
 *  Loads only when NEXT_PUBLIC_GA_ID is set at build time; Google signals and
 *  ad personalisation are off, so it counts visits and nothing else. */
const GA_ID = process.env.NEXT_PUBLIC_GA_ID;

export function gaConfig(id: string): string {
  return [
    "window.dataLayer=window.dataLayer||[];",
    "function gtag(){dataLayer.push(arguments);}",
    "gtag('js',new Date());",
    `gtag('config',${JSON.stringify(id)},{allow_google_signals:false,allow_ad_personalization_signals:false});`,
  ].join("");
}

export default function Analytics() {
  if (!GA_ID || !/^G-[A-Z0-9]+$/.test(GA_ID)) return null;
  return (
    <>
      <Script src={`https://www.googletagmanager.com/gtag/js?id=${GA_ID}`} strategy="afterInteractive" />
      <Script id="ga-config" strategy="afterInteractive">
        {gaConfig(GA_ID)}
      </Script>
    </>
  );
}
