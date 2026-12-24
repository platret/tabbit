/** Every outbound link on the site lives here, so sections never hard-code a URL. */
/** The newest release's DMG. GitHub redirects /latest/download/ to the current release and sends the file as an
 * attachment, so a click downloads it and the page stays put. Links to it never open a new tab. */
export const DOWNLOAD_URL = "https://github.com/platret/tabbit/releases/latest/download/Tabbit.dmg";
export const GITHUB_URL = "https://github.com/platret/tabbit";
export const ISSUES_URL = "https://github.com/platret/tabbit/issues";
export const NEW_ISSUE_URL = "https://github.com/platret/tabbit/issues/new";
export const DISCUSSIONS_URL = "https://github.com/platret/tabbit/discussions";
export const LICENSE_URL = "https://github.com/platret/tabbit/blob/main/LICENSE";
export const RELEASES_URL = "https://github.com/platret/tabbit/releases";
export const SECURITY_URL = "https://github.com/platret/tabbit/security";
/** One release on GitHub. Tags are v<version> (scripts/release/release.sh). */
export const releaseTagUrl = (version: string) => `${RELEASES_URL}/tag/v${version}`;
/** The release notes as an Atom feed, written by scripts/prerender.mjs (site/feed.ts). */
export const FEED_PATH = "/changelog/feed.xml";
/** Tabbit's Product Hunt page (structured data sameAs only). */
export const PRODUCT_HUNT_URL = "https://www.producthunt.com/products/tabbit-3";
/** Homebrew 7 loads third-party taps only after "brew trust", so the line taps, trusts and installs. */
export const BREW_CMD = "brew tap platret/tap && brew trust platret/tap && brew install --cask tabbit";
/** Shown under every download button. */
export const REQUIREMENTS = "Free · macOS 14+ · Apple silicon";
export const AUTHOR_URL = "https://alexplatret.com";
/** Alex on X. */
export const X_URL = "https://x.com/alexplatret";

/** Alex's other apps, linked in the footer (sections/Footer.tsx). They open in the same tab, like a page of this site. */
export const SIDE_EYE_URL = "https://side-eye.alexplatret.com/";
export const BACKSTAGE_URL = "https://backstage.alexplatret.com/";
export const LERNSPUR_URL = "https://lernspur.alexplatret.com/";

/** Spread on every link that leaves the site, so it opens in a new tab. In-page anchors (#features) and
 * DOWNLOAD_URL (a file, not a page) stay as they are. */
export const NEW_TAB = { target: "_blank", rel: "noopener noreferrer" } as const;
/** NEW_TAB for absolute URLs, nothing for in-page anchors. */
export const tabFor = (href: string) => (/^https?:/.test(href) && href !== DOWNLOAD_URL ? NEW_TAB : {});
/** DOWNLOAD_URL without its scheme, for components that open every http(s) link in a new tab on their own
 * (FileHatch). The browser resolves it against the page, so it is the same https link, followed in place. */
export const DOWNLOAD_HREF_IN_PLACE = DOWNLOAD_URL.replace(/^https?:/, "");
