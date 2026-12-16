/** Compile-time constants from vite.config.ts (`define`). */
declare const __SITE_ORIGIN__: string;
declare const __TABBIT_VERSION__: string;

/** scripts/release/notes/<version>.html for every published version, newest first (vite.config.ts). */
declare module "virtual:release-notes" {
  export const RELEASES: { version: string; date: string | null; html: string }[];
  /** The same versions, newest first. */
  export const PUBLISHED_VERSIONS: string[];
}
