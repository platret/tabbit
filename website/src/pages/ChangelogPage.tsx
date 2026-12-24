/**
 * /changelog/: "What's new." Every published release, newest first, built from scripts/release/notes/<version>.html
 * (the same notes the update window and GitHub show) through `virtual:release-notes` (vite.config.ts). Nothing new is
 * written per release: each change is a row with its short name, and a click opens the sentences under it; a change that
 * is one plain sentence stands under the rows as text. The newest
 * release starts open. The rows are native <details>, so they work without JavaScript and the browser's search finds
 * the text inside them.
 * Dates are the day the cask first named the version; without git history they are left out, never guessed.
 */
import { RELEASES } from "virtual:release-notes";
import { useEffect, useRef, useState } from "react";
import { FeedGlyph } from "../components/icons";
import { FEED_PATH, NEW_TAB, RELEASES_URL, releaseTagUrl } from "../lib/links";
import { VERSION } from "../site/facts";
import { ReleasePicture } from "./ReleasePictures";
import "./DocPage.css";
import "./ChangelogPage.css";

const MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];

/** "2026-12-15" → "15 December 2026". String maths only, so the server and every browser render the same text. */
function formatDay(iso: string): string {
  const [y, m, d] = iso.split("-").map(Number);
  return `${d} ${MONTHS[m - 1]} ${y}`;
}

type Release = (typeof RELEASES)[number];

/** The notes are the repo's own trusted HTML. */
const html = (__html: string) => ({ dangerouslySetInnerHTML: { __html } });

function Changes({ release: r, open }: { release: Release; open: boolean }) {
  if (r.whole) return <div className="log__whole" {...html(r.whole)} />;
  const rows = r.changes.filter((c) => c.text);
  const lines = r.changes.filter((c) => !c.text);
  return (
    <>
      {rows.length ? (
        <ul className="log__changes">
          {rows.map((c) => (
            <li key={c.name}>
              <details open={open}>
                <summary className="log__name">
                  <span {...html(c.name)} />
                  <i className="log__plus" aria-hidden="true" />
                </summary>
                <p className="log__text" {...html(c.text!)} />
              </details>
            </li>
          ))}
        </ul>
      ) : null}
      {lines.length ? (
        <ul className="log__lines">
          {lines.map((c) => (
            <li key={c.name} {...html(c.name)} />
          ))}
        </ul>
      ) : null}
    </>
  );
}

/** Opens or closes every row at once. Hidden until JavaScript runs, but its place is kept, so nothing below moves. */
function OpenAll({ list }: { list: React.RefObject<HTMLDivElement | null> }) {
  const [ready, setReady] = useState(false);
  const [allOpen, setAllOpen] = useState(false);
  useEffect(() => {
    const el = list.current;
    if (!el) return;
    const rows = () => Array.from(el.querySelectorAll("details"));
    const update = () => setAllOpen(rows().every((d) => d.open));
    setReady(true);
    update();
    el.addEventListener("toggle", update, true); // toggle does not bubble
    return () => el.removeEventListener("toggle", update, true);
  }, [list]);
  return (
    <button
      type="button"
      className="log__all"
      style={ready ? undefined : { visibility: "hidden" }}
      onClick={() => list.current?.querySelectorAll("details").forEach((d) => (d.open = !allOpen))}
    >
      {allOpen ? "Close all details" : "Open all details"}
    </button>
  );
}

export function ChangelogPage() {
  const list = useRef<HTMLDivElement>(null);
  return (
    <article className="section ground-cream doc" aria-labelledby="doc-title">
      <div className="wrap log">
        <header className="doc__head">
          <p className="label">Latest version: {VERSION}</p>
          <h1 id="doc-title" className="h2 doc__title">
            What's new.
          </h1>
          <p className="lead">
            Every release of Tabbit, newest first. Tabbit looks for a new version when it starts and once a day while it runs, and installs it when you say
            yes. Every download is also on{" "}
            <a href={RELEASES_URL} {...NEW_TAB}>
              GitHub
            </a>
            .
          </p>
          <div className="log__bar">
            <a className="log__feed" href={FEED_PATH} type="application/atom+xml">
              <FeedGlyph />
              Follow in a feed reader
            </a>
            <OpenAll list={list} />
          </div>
        </header>

        <div ref={list}>
          {RELEASES.map((r, i) => (
            <article key={r.version} id={`v${r.version}`} className="log__release" aria-labelledby={`t${r.version}`}>
              <div className="log__side">
                <p className="log__version">
                  <a href={`#v${r.version}`} aria-label={`Link to version ${r.version}`}>
                    {r.version}
                  </a>
                </p>
                {r.date ? (
                  <p className="log__date">
                    <time dateTime={r.date}>{formatDay(r.date)}</time>
                  </p>
                ) : null}
              </div>
              <div className="log__main">
                <h2 id={`t${r.version}`} className="log__title">
                  {r.title.includes(r.version) ? null : <span className="sr-only">Tabbit {r.version}: </span>}
                  {r.title}
                </h2>
                {r.opening ? <p className="log__opening" {...html(r.opening)} /> : null}
                <ReleasePicture version={r.version} />
                <Changes release={r} open={i === 0} />
                <div className="log__foot">
                  {r.closing ? <p {...html(r.closing)} /> : null}
                  <a href={releaseTagUrl(r.version)} {...NEW_TAB}>
                    See {r.version} on GitHub
                  </a>
                </div>
              </div>
            </article>
          ))}
        </div>
      </div>
    </article>
  );
}
