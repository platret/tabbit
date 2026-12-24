/**
 * #download: the close. "Free. No word limits. No catch." (one tone: the grey half is kept for ghost text) The app icon, one line, and Construct Design
 * `file-hatch` (components/design/FileHatch.tsx) as the Download pill: a real link to the latest Tabbit.dmg, so a
 * plain click downloads it in place (no new tab); the hatch folds into a progress disc and opens into the Tabbit.dmg card
 * (the familiar drag-to-Applications window) beside it, as a flourish, and /start/ takes over from there (downloadAndStart
 * waits for the card to open). No self-play: a CTA never presses itself. Phones, tablets and PCs get their own button.
 * The cream ground runs on without a border into the footer's paint sheet, so the page ends on the orange scene.
 */
import type { CSSProperties } from "react";
import FileHatch from "../../components/design/FileHatch";
import { AppIcon } from "../components/Brand";
import { BrewLine } from "../components/BrewLine";
import { GetButton, GetNote } from "../components/GetTabbit";
import { AppleGlyph, ArrowGlyph, GitHubGlyph } from "../components/icons";
import { AUTHOR_URL, DOWNLOAD_HREF_IN_PLACE, GITHUB_URL, NEW_TAB, REQUIREMENTS } from "../lib/links";
import { downloadAndStart } from "../lib/getTabbit";
import { VERSION } from "../site/facts";
import { DownloadFacts } from "./DownloadFacts";
import "./Download.css";

/** macOS's Applications folder, drawn in the site's own colours (also on /start/). */
export function ApplicationsFolder() {
  return (
    <svg className="dmg__folder" viewBox="0 0 46 46" width="46" height="46" aria-hidden="true">
      <path className="dmg__folder-back" d="M5 12a4 4 0 0 1 4-4h9.5l4 4.5H37a4 4 0 0 1 4 4V36a4 4 0 0 1-4 4H9a4 4 0 0 1-4-4Z" />
      <path className="dmg__folder-front" d="M5 18.5a3 3 0 0 1 3-3h30a3 3 0 0 1 3 3V36a4 4 0 0 1-4 4H9a4 4 0 0 1-4-4Z" />
      <path className="dmg__folder-mark" d="M18.5 33.5 23 23l4.5 10.5M20.3 29.5h5.4" />
    </svg>
  );
}

/** The card's picture: Tabbit's icon, an arrow, the Applications folder. Drawn in tokens. */
function DmgWindow() {
  return (
    <span className="dmg">
      <span className="dmg__slot dmg__slot--app">
        <AppIcon size={46} />
        <span className="dmg__name">Tabbit</span>
      </span>
      <svg className="dmg__arrow" viewBox="0 0 40 12" width="40" height="12">
        <path d="M2 6h33M30 1.5 35 6l-5 4.5" />
      </svg>
      <span className="dmg__slot dmg__slot--folder">
        <ApplicationsFolder />
        <span className="dmg__name">Applications</span>
      </span>
    </span>
  );
}

/** How long the hatch takes to open, in ms. The card then shows for 0.8 s before /start/ opens. */
const HATCH_MS = 900;

export function Download() {
  return (
    <section id="download" className="section ground-cream download" aria-labelledby="download-title">
      <div className="wrap download__inner">
        <div className="download__icon" data-reveal>
          <AppIcon size={120} />
        </div>

        <h2 id="download-title" className="display download__title" data-reveal style={{ "--d": 1 } as CSSProperties}>
          Free. No word limits. No catch.
        </h2>

        <p className="lead download__line" data-reveal style={{ "--d": 2 } as CSSProperties}>
          Open source under MIT, made by <a href={AUTHOR_URL} {...NEW_TAB}>Alex</a>. Every line of it is on GitHub.
        </p>

        <div
          className="download__hatch"
          data-for="mac"
          data-reveal
          style={{ "--d": 3 } as CSSProperties}
          onClickCapture={(e) => downloadAndStart(e, window.matchMedia("(prefers-reduced-motion: reduce)").matches ? 0 : HATCH_MS + 800)}
        >
          <FileHatch
            href={DOWNLOAD_HREF_IN_PLACE}
            label="Download for Mac"
            size=""
            icon={<AppleGlyph size={18} />}
            tag="DMG"
            badge="Ready"
            file="Tabbit.dmg"
            meta="Drag Tabbit to Applications"
            duration={HATCH_MS}
            art={<DmgWindow />}
            accent="var(--orange)"
            autoplay={false}
            sound={false}
          />
        </div>

        <div className="download__alt" data-for="touch other" data-reveal style={{ "--d": 3 } as CSSProperties}>
          <GetButton />
          <GetNote requirements={false} />
        </div>

        <div className="download__more" data-reveal style={{ "--d": 4 } as CSSProperties}>
          <p className="label download__req">
            <span>Notarised by Apple · Updates itself</span>
            <span aria-hidden="true" className="download__sep">
              {" · "}
            </span>
            <span>{REQUIREMENTS}</span>
            <span aria-hidden="true" className="download__sep">
              {" · "}
            </span>
            <span>
              <a href="/changelog/">Version {VERSION}</a>
            </span>
          </p>
          <a className="download__gh" href={GITHUB_URL} {...NEW_TAB}>
            <GitHubGlyph size={18} />
            View on GitHub
            <ArrowGlyph size={16} className="download__gh-arrow" />
          </a>
          <div className="download__brew" data-for="mac">
            <BrewLine />
          </div>
        </div>

        <DownloadFacts />
      </div>
    </section>
  );
}
