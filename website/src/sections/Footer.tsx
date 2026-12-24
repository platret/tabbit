/**
 * Footer. A rounded sheet of live paint: Construct Design `wet-paint` (components/design/WetPaint.tsx),
 * a mesh gradient in the carrot palette (peach light top left, carrot through the middle, deep carrot low).
 * Alex chose this over the library's two footer designs. The links sit on a frosted paper card so they keep
 * full contrast whatever colour drifts behind them; the big white name below is the scene the page ends on.
 * The download button and requirements live in the closing section right above, so the card carries links only.
 */
import WetPaint from "../../components/design/WetPaint";
import { Wordmark } from "../components/Brand";
import { AUTHOR_URL, DISCUSSIONS_URL, FEED_PATH, NEW_TAB, tabFor, GITHUB_URL, LICENSE_URL, NEW_ISSUE_URL, RELEASES_URL, SECURITY_URL, X_URL } from "../lib/links";
import { VERSION } from "../site/facts";
import "./Footer.css";

/** Peach, carrot, apricot, deep carrot: the four wells of the paint, from the app icon's own oranges. */
const PAINT = ["#ffd3ad", "#ec5a12", "#ffa86b", "#c2410c"] as const;

const COLUMNS = [
  {
    title: "Product",
    // Absolute paths, so they work from every page; on the home page "/#features" is a same-page jump.
    links: [
      { label: "Features", href: "/#features" },
      { label: "Languages", href: "/#languages" },
      { label: "Getting started", href: "/start/" },
      { label: "Privacy in detail", href: "/privacy/" },
      { label: "Models", href: "/models/" },
      { label: "Keys and shortcuts", href: "/shortcuts/" },
      { label: "What's new", href: "/changelog/" },
      { label: "Release feed", href: FEED_PATH },
      { label: "Questions", href: "/#faq" },
    ],
  },
  {
    title: "Open source",
    links: [
      { label: "Source code", href: GITHUB_URL },
      { label: "Releases", href: RELEASES_URL },
      { label: "MIT license", href: LICENSE_URL },
      { label: "Discussions", href: DISCUSSIONS_URL },
    ],
  },
  {
    title: "Support",
    links: [
      { label: "Report a bug", href: NEW_ISSUE_URL },
      { label: "Ask for a feature", href: NEW_ISSUE_URL },
      { label: "Security", href: SECURITY_URL },
    ],
  },
];

export function Footer() {
  return (
    <footer className="footer">
      <div className="footer__sheet">
        <WetPaint colors={PAINT} speed={0.7} scale={0.9}>
          <div className="footer__inner">
            <div className="footer__card">
              <div className="footer__brand">
                <Wordmark size={34} />
                <p className="footer__tagline">AI autocomplete for your whole Mac. Free, open source, and nothing you type ever leaves it.</p>
              </div>

              <nav className="footer__cols" aria-label="Footer">
                {COLUMNS.map((col) => (
                  <div key={col.title} className="footer__col">
                    <p id={`footer-${col.title.replace(/\s+/g, "-").toLowerCase()}`} className="label footer__col-title">
                      {col.title}
                    </p>
                    <ul aria-labelledby={`footer-${col.title.replace(/\s+/g, "-").toLowerCase()}`}>
                      {col.links.map((l) => (
                        <li key={l.label}>
                          <a href={l.href} {...tabFor(l.href)}>{l.label}</a>
                        </li>
                      ))}
                    </ul>
                  </div>
                ))}
              </nav>

              <div className="footer__legal">
                <span>
                  © 2026 Tabbit · MIT license · <a href="/changelog/">Version {VERSION}</a>
                </span>
                <span>
                  <a href={AUTHOR_URL} {...NEW_TAB}>Made by Alex</a> · <a href={X_URL} {...NEW_TAB}>@alexplatret on X</a>
                </span>
                <p className="footer__note">This website counts visits with Cloudflare Web Analytics, without cookies. The app itself sends nothing.</p>
              </div>
            </div>

            <p className="footer__giant" aria-hidden="true">
              Tabbit
            </p>
          </div>
        </WetPaint>
      </div>
    </footer>
  );
}
