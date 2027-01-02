/**
 * Footer. A rounded sheet of live paint: Construct Design `wet-paint` (components/design/WetPaint.tsx),
 * a mesh gradient in the carrot palette (peach light top left, carrot through the middle, deep carrot low).
 * Alex chose this over the library's two footer designs. The links sit on a frosted paper card so they keep
 * full contrast whatever colour drifts behind them; the big white name below is the scene the page ends on.
 * The download button and requirements live in the closing section right above, so the card carries links only.
 */
import backstageIcon from "../assets/more/backstage.webp?no-inline";
import lernspurIcon from "../assets/more/lernspur.webp?no-inline";
import sideEyeIcon from "../assets/more/side-eye.webp?no-inline";
import WetPaint from "../../components/design/WetPaint";
import { Wordmark } from "../components/Brand";
import { AUTHOR_URL, BACKSTAGE_URL, DISCUSSIONS_URL, FEED_PATH, NEW_TAB, tabFor, GITHUB_URL, KOFI_URL, LERNSPUR_URL, LICENSE_URL, NEW_ISSUE_URL, RELEASES_URL, SECURITY_URL, SIDE_EYE_URL, X_URL } from "../lib/links";
import { useMotionPaused } from "../lib/motion";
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
      { label: "Apps", href: "/apps/" },
      { label: "Models", href: "/models/" },
      { label: "Keys and shortcuts", href: "/shortcuts/" },
      { label: "Questions", href: "/#faq" },
    ],
  },
  {
    title: "Open source",
    links: [
      { label: "Source code", href: GITHUB_URL },
      { label: "What's new", href: "/changelog/" },
      { label: "Release feed", href: FEED_PATH },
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
      { label: "Buy me a coffee", href: KOFI_URL },
    ],
  },
];

interface OtherApp {
  name: string;
  href: string;
  icon: string;
  line: string;
  /** the language of the app's site, when it is not English */
  lang?: string;
}

/** Alex's other apps. The order, the lines and the icon files (96 px, round corners in the file) are the same on all of
 * his app sites, so change them there too. */
const MORE: OtherApp[] = [
  { name: "Side Eye", href: SIDE_EYE_URL, icon: sideEyeIcon, line: "Thirteen tools in the edge of your Mac." },
  { name: "Backstage", href: BACKSTAGE_URL, icon: backstageIcon, line: "A hidden second user on your Mac, for AI." },
  { name: "Lernspur", href: LERNSPUR_URL, icon: lernspurIcon, lang: "de", line: "A learning journal for iPhone, in German. Not in the App Store yet." },
];

export function Footer() {
  const paused = useMotionPaused();
  return (
    <footer className="footer">
      <div className="footer__sheet">
        <WetPaint colors={PAINT} speed={paused ? 0 : 0.7} scale={0.9}>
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

              <section className="footer__more" aria-labelledby="footer-more">
                <p id="footer-more" className="label footer__col-title footer__more-title">
                  More by Alex
                </p>
                <ul className="footer__apps" role="list">
                  {MORE.map((app) => (
                    <li key={app.name}>
                      <img src={app.icon} alt="" width={40} height={40} loading="lazy" decoding="async" />
                      <div>
                        <a href={app.href} hrefLang={app.lang}>{app.name}</a>
                        <p>{app.line}</p>
                      </div>
                    </li>
                  ))}
                </ul>
              </section>

              <div className="footer__legal">
                <span>
                  © Tabbit · MIT license · <a href="/changelog/">Version {VERSION}</a>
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
