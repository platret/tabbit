/**
 * "Send it to my Mac", for phones and tablets. The device is decided once, by the small script in index.html
 * (<html data-device="mac | touch | other">); GetTabbit.css shows the button that fits.
 */
import type { MouseEvent } from "react";
import { SITE } from "../site/pages";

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
