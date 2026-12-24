/** Compile-time constants from vite.config.ts (`define`). */
declare const __SITE_ORIGIN__: string;
declare const __TABBIT_VERSION__: string;

/** scripts/release/notes/<version>.html for every published version, newest first (vite.config.ts). */
declare module "virtual:release-notes" {
  /** `date` ("2026-12-21") and `time` (ISO, with its offset) are null in a shallow clone. */
  export const RELEASES: ({ version: string; date: string | null; time: string | null } & import("../scripts/release-notes").ReleaseNote)[];
  /** The same versions, newest first. */
  export const PUBLISHED_VERSIONS: string[];
  /** Each note as it is written in the repo. For the feed only: importing it in a page puts every note into the bundle twice. */
  export const RELEASE_NOTES_HTML: Record<string, string>;
}
