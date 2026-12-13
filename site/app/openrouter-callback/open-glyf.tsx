"use client";

import { useEffect } from "react";

/** Hands the code to the app at once; the link stays for a browser that
 *  asks first or blocks the jump. */
export default function OpenGlyf({ href, auto }: { href: string; auto: boolean }) {
  useEffect(() => {
    if (auto) window.location.replace(href);
  }, [href, auto]);
  return <a href={href}>Open Glyf</a>;
}
