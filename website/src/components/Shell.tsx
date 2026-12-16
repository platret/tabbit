import type { ReactNode } from "react";
import { Nav } from "./Nav";
import { Footer } from "../sections/Footer";

/** The frame every page shares: skip link, fixed nav, the page's own <main>, and the paint footer. */
export function Shell({ home, children }: { home: boolean; children: ReactNode }) {
  return (
    <>
      <a className="skip-link" href="#main">
        Skip to content
      </a>
      <Nav home={home} />
      <main id="main">{children}</main>
      <Footer />
    </>
  );
}
