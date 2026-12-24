/**
 * "Get Tabbit", for the device in the visitor's hand:
 *   Mac                  Download for Mac (then /start/)
 *   phone, tablet        Send it to my Mac (the share sheet, or an e-mail), and a small link to the file
 *   Windows, Linux       says that Tabbit is a Mac app and offers the film (GitHub sits next to it)
 * All three are in the HTML and CSS shows one, so nothing changes after the first paint and a page without JavaScript
 * keeps the download link. Any element can take part with data-for="mac", "touch", "other" or a list of them.
 */
import { APP_SIZE } from "../site/facts";
import { DOWNLOAD_URL, REQUIREMENTS } from "../lib/links";
import { MAIL_TO_SELF, downloadAndStart, shareWithMac } from "../lib/getTabbit";
import { AppleGlyph } from "./icons";
import "./GetTabbit.css";

/** An arrow leaving a tray, as on the share button of phones. */
function ShareGlyph() {
  return (
    <svg viewBox="0 0 18 18" width="18" height="18" aria-hidden="true" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round">
      <path d="M9 11V2M5.8 4.9 9 1.8l3.2 3.1M5.5 7.8H4.6a1.6 1.6 0 0 0-1.6 1.6v5a1.6 1.6 0 0 0 1.6 1.6h8.8a1.6 1.6 0 0 0 1.6-1.6v-5a1.6 1.6 0 0 0-1.6-1.6h-.9" />
    </svg>
  );
}
function PlayGlyph() {
  return (
    <svg viewBox="0 0 18 18" width="18" height="18" aria-hidden="true" fill="currentColor">
      <path d="M5 3.4v11.2a.9.9 0 0 0 1.37.77l8.9-5.6a.9.9 0 0 0 0-1.54l-8.9-5.6A.9.9 0 0 0 5 3.4Z" />
    </svg>
  );
}

/** The main button. `short` is the menu bar's. */
export function GetButton({ short = false }: { short?: boolean }) {
  const cls = `btn btn--primary${short ? " btn--sm" : ""}`;
  return (
    <>
      <a className={cls} data-for="mac" href={DOWNLOAD_URL} onClick={downloadAndStart}>
        <AppleGlyph size={short ? 15 : 18} />
        {short ? "Download" : "Download for Mac"}
      </a>
      <a className={cls} data-for="touch" href={MAIL_TO_SELF} onClick={shareWithMac}>
        <ShareGlyph />
        {short ? "Send to Mac" : "Send it to my Mac"}
      </a>
      <a className={cls} data-for="other" href="/#film">
        <PlayGlyph />
        {short ? "The film" : "Watch the film"}
      </a>
    </>
  );
}

/** The small print under it: what Tabbit runs on and, away from a Mac, the file for those who want it all the same. */
export function GetNote({ requirements = true, macOnly = true }: { requirements?: boolean; macOnly?: boolean }) {
  return (
    <div className="get-note">
      {macOnly ? <p data-for="other">Tabbit is a Mac app. It does not run on Windows or Linux.</p> : null}
      {requirements ? <p>{REQUIREMENTS}</p> : null}
      <a className="get-note__file" data-for="touch other" href={DOWNLOAD_URL}>
        Download the disk image anyway ({APP_SIZE})
      </a>
    </div>
  );
}
