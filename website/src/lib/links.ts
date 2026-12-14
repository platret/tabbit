/** Every outbound link on the site lives here, so sections never hard-code a URL. */
export const DOWNLOAD_URL = "https://github.com/platret/tabbit/releases";
export const GITHUB_URL = "https://github.com/platret/tabbit";
export const ISSUES_URL = "https://github.com/platret/tabbit/issues";
export const NEW_ISSUE_URL = "https://github.com/platret/tabbit/issues/new";
export const DISCUSSIONS_URL = "https://github.com/platret/tabbit/discussions";
export const LICENSE_URL = "https://github.com/platret/tabbit/blob/main/LICENSE";
export const RELEASES_URL = "https://github.com/platret/tabbit/releases";
export const SECURITY_URL = "https://github.com/platret/tabbit/security";
export const BREW_CMD = "brew install --cask tabbit";
/** Shown under every download button. */
export const REQUIREMENTS = "Free · macOS 14+ · Apple silicon";
export const AUTHOR_URL = "https://alexplatret.com";

/** Spread on every link that leaves the site, so it opens in a new tab. In-page anchors (#features) stay as they are. */
export const NEW_TAB = { target: "_blank", rel: "noopener noreferrer" } as const;
/** NEW_TAB for absolute URLs, nothing for in-page anchors. */
export const tabFor = (href: string) => (/^https?:/.test(href) ? NEW_TAB : {});
