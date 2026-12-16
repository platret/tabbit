import { useEffect, useRef, useState } from "react";
import { DOWNLOAD_URL, GITHUB_URL, NEW_TAB } from "../lib/links";
import { Wordmark } from "./Brand";
import { AppleGlyph, GitHubGlyph } from "./icons";
import "./Nav.css";

/** Sections of the home page. On the home page they are #anchors; on every other page, links back to them. */
const LINKS = [
  { label: "Features", id: "features" },
  { label: "Privacy", id: "privacy" },
  { label: "FAQ", id: "faq" },
];

/**
 * Fixed top bar: brand left, section links centred, GitHub + Download right. Gains a cream pill once you scroll,
 * and marks the link of the section that sits under the middle of the viewport (aria-current="location").
 * Below 820px the section links move into a small disclosure menu (a button with aria-expanded).
 * `home` is false on the other pages (privacy, models, …): the links then lead to /#section and nothing is marked.
 */
export function Nav({ home }: { home: boolean }) {
  const [scrolled, setScrolled] = useState(false);
  const [active, setActive] = useState<string | null>(null);
  const [open, setOpen] = useState(false);
  const bar = useRef<HTMLDivElement>(null);
  const toggle = useRef<HTMLButtonElement>(null);

  // the menu closes on Escape (focus returns to its button), on a click outside, and when the page grows wide
  useEffect(() => {
    if (!open) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") {
        setOpen(false);
        toggle.current?.focus();
      }
    };
    const onDown = (e: PointerEvent) => {
      if (!bar.current?.contains(e.target as Node)) setOpen(false);
    };
    const mq = window.matchMedia("(min-width: 821px)");
    const onWide = () => mq.matches && setOpen(false);
    document.addEventListener("keydown", onKey);
    document.addEventListener("pointerdown", onDown);
    mq.addEventListener("change", onWide);
    return () => {
      document.removeEventListener("keydown", onKey);
      document.removeEventListener("pointerdown", onDown);
      mq.removeEventListener("change", onWide);
    };
  }, [open]);
  useEffect(() => {
    // by id, not by href: on other pages the hrefs are "/#…", which is not a selector (and those sections are not there)
    const targets = LINKS.map((l) => document.getElementById(l.id)).filter((el): el is HTMLElement => !!el);
    let frame = 0;
    const measure = () => {
      frame = 0;
      setScrolled(window.scrollY > 24);
      const mid = window.innerHeight * 0.45;
      const hit = targets.find((el) => {
        const r = el.getBoundingClientRect();
        return r.top <= mid && r.bottom > mid;
      });
      setActive(hit ? hit.id : null);
    };
    const on = () => {
      if (!frame) frame = requestAnimationFrame(measure);
    };
    measure();
    window.addEventListener("scroll", on, { passive: true });
    window.addEventListener("resize", on);
    return () => {
      cancelAnimationFrame(frame);
      window.removeEventListener("scroll", on);
      window.removeEventListener("resize", on);
    };
  }, []);
  return (
    <header className={`nav${scrolled || open ? " is-scrolled" : ""}`}>
      <div className="nav__bar" ref={bar}>
        <a className="nav__brand" href={home ? "#top" : "/"} aria-label={home ? "Tabbit, back to top" : "Tabbit home"}>
          <Wordmark size={30} />
        </a>
        <nav className="nav__links" aria-label="Sections">
          {LINKS.map((l) => (
            <a key={l.id} href={home ? `#${l.id}` : `/#${l.id}`} aria-current={active === l.id ? "location" : undefined}>
              {l.label}
            </a>
          ))}
        </nav>
        <div className="nav__actions">
          <a className="nav__gh" href={GITHUB_URL} {...NEW_TAB} aria-label="Tabbit on GitHub">
            <GitHubGlyph size={18} />
            <span>GitHub</span>
          </a>
          <a className="btn btn--primary btn--sm" href={DOWNLOAD_URL}>
            <AppleGlyph size={15} />
            Download
          </a>
          <button
            ref={toggle}
            type="button"
            className="nav__menu"
            aria-expanded={open}
            aria-controls="nav-menu"
            aria-label="Sections"
            onClick={() => setOpen((o) => !o)}
          >
            <i aria-hidden="true" />
          </button>
        </div>
        <nav id="nav-menu" className="nav__sheet" aria-label="Sections" hidden={!open}>
          {LINKS.map((l) => (
            <a
              key={l.id}
              href={home ? `#${l.id}` : `/#${l.id}`}
              aria-current={active === l.id ? "location" : undefined}
              onClick={() => setOpen(false)}
            >
              {l.label}
            </a>
          ))}
        </nav>
      </div>
    </header>
  );
}
