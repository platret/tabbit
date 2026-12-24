/**
 * What a click on a download button does. The device is decided once, by the small script in index.html
 * (<html data-device="mac | touch | other">); GetTabbit.css shows the button that fits.
 *
 * Mac: the click leads to /start/, and /start/ starts the download. Not the other way round: following the file link and
 * then leaving the page can cancel the file while GitHub is still answering. The hand-over is one sessionStorage entry,
 * read and removed by /start/, so a reload or the Back button never downloads a second time. Without JavaScript, without
 * sessionStorage or with a modifier key, the button is the plain file link it always was.
 */
import type { MouseEvent } from "react";
import { DOWNLOAD_URL } from "./links";
import { SITE } from "../site/pages";

export const START_PATH = "/start/";
const KEY = "tabbit-download";
/** A hand-over older than this is a leftover (the page never opened), not a click. The script in index.html
    uses the same minute. */
const FRESH_MS = 60_000;

const plainClick = (e: MouseEvent) => e.button === 0 && !e.metaKey && !e.ctrlKey && !e.shiftKey && !e.altKey;

/** onClick for every download link. `delay` leaves the closing button time for its own animation. */
export function downloadAndStart(e: MouseEvent, delay = 0) {
  if (e.defaultPrevented || !plainClick(e) || document.documentElement.dataset.device !== "mac") return;
  if (window.location.pathname.startsWith(START_PATH)) {
    // Already there: the link downloads in place, and the page says so.
    document.documentElement.dataset.arrived = "";
    return;
  }
  try {
    window.sessionStorage.setItem(KEY, String(Date.now()));
  } catch {
    return;
  }
  e.preventDefault();
  if (delay) window.setTimeout(() => window.location.assign(START_PATH), delay);
  else window.location.assign(START_PATH);
}

/** On /start/: starts the download the visitor asked for one page earlier. Once per click, after the page has loaded. */
export function startHandedOverDownload(): () => void {
  let asked = 0;
  try {
    asked = Number(window.sessionStorage.getItem(KEY));
    window.sessionStorage.removeItem(KEY);
  } catch {
    /* no storage, so nothing was handed over */
  }
  const age = Date.now() - asked;
  if (!asked || age < 0 || age > FRESH_MS) return () => {};
  // GitHub sends the file as an attachment, so this page stays where it is.
  const go = () => window.location.assign(DOWNLOAD_URL);
  if (document.readyState === "complete") go();
  else window.addEventListener("load", go, { once: true });
  return () => window.removeEventListener("load", go);
}

/** The address a phone passes on. */
export const SHARE_URL = `${SITE}/`;
/** Without a share sheet: an e-mail to write, with the address in it. Nothing passes through this site. */
export const MAIL_TO_SELF = `mailto:?subject=${encodeURIComponent("Tabbit, for my Mac")}&body=${encodeURIComponent(SHARE_URL)}`;

/** onClick for "Send it to my Mac": the system's share sheet where there is one, else the link's own mailto:. */
export function shareWithMac(e: MouseEvent) {
  if (typeof navigator.share !== "function") return;
  e.preventDefault();
  navigator.share({ title: "Tabbit", url: SHARE_URL }).catch((err: unknown) => {
    // Closing the sheet is an answer. Anything else means it never opened.
    if (!(err instanceof DOMException && err.name === "AbortError")) window.location.assign(MAIL_TO_SELF);
  });
}
