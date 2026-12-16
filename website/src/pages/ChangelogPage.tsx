/**
 * /changelog/: "What's new." Every published release, newest first, built from scripts/release/notes/<version>.html
 * (the same notes the update window and GitHub show) through `virtual:release-notes` (vite.config.ts). Nothing new is
 * written per release. The notes are the repo's own trusted HTML; each starts with its own <h2>, under this page's h1.
 * Dates are the day the cask first named the version; without git history they are left out, never guessed.
 */
import { RELEASES } from "virtual:release-notes";
import { NEW_TAB, RELEASES_URL, releaseTagUrl } from "../lib/links";
import { DocPage } from "./DocPage";

const MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];

/** "2026-12-15" → "15 December 2026". String maths only, so the server and every browser render the same text. */
function formatDay(iso: string): string {
  const [y, m, d] = iso.split("-").map(Number);
  return `${d} ${MONTHS[m - 1]} ${y}`;
}

export function ChangelogPage() {
  return (
    <DocPage
      label="What's new"
      title="What's new."
      lead={
        <>
          Every release of Tabbit, newest first. Tabbit looks for a new version when it starts and once a day while it runs, and installs it when you say
          yes. Every download is also on{" "}
          <a href={RELEASES_URL} {...NEW_TAB}>
            GitHub
          </a>
          .
        </>
      }
    >
      {RELEASES.map((r) => (
        <article key={r.version} id={`v${r.version}`} className="doc__release" aria-label={`Tabbit ${r.version}`}>
          <p className="label">
            Version {r.version}
            {r.date ? (
              <>
                {" · "}
                <time dateTime={r.date}>{formatDay(r.date)}</time>
              </>
            ) : null}
          </p>
          <div dangerouslySetInnerHTML={{ __html: r.html }} />
          <p>
            <a href={releaseTagUrl(r.version)} {...NEW_TAB}>
              Download and details on GitHub
            </a>
          </p>
        </article>
      ))}
    </DocPage>
  );
}
