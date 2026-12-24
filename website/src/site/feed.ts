/**
 * dist/changelog/feed.xml: every published release as an Atom feed (RFC 4287), written by scripts/prerender.mjs from the
 * same notes as /changelog/, so it never names a version you cannot download yet. Each entry holds the note word for word.
 * Entry ids are the addresses on the changelog page; never change their form, or feed readers show every release again.
 */
import { RELEASES, RELEASE_NOTES_HTML } from "virtual:release-notes";
import { AUTHOR_URL, FEED_PATH } from "../lib/links";
import { FEED_TITLE } from "./facts";

const SITE: string = __SITE_ORIGIN__;
const PAGE = `${SITE}/changelog/`;

const xml = (s: string) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");

export function atomFeed(): string {
  const entries = RELEASES.map((r) => {
    const note = RELEASE_NOTES_HTML[r.version];
    const heading = /<h2>([^<]*)<\/h2>/.exec(note)?.[1] ?? `Tabbit ${r.version}`;
    const link = `${PAGE}#v${r.version}`;
    return [
      "  <entry>",
      `    <id>${xml(link)}</id>`,
      `    <title>${xml(heading)}</title>`,
      `    <link rel="alternate" type="text/html" href="${xml(link)}" />`,
      ...(r.time ? [`    <published>${r.time}</published>`, `    <updated>${r.time}</updated>`] : []),
      `    <content type="html">${xml(note.replace(/<h2>[\s\S]*?<\/h2>\s*/, "").trim())}</content>`,
      "  </entry>",
    ].join("\n");
  });
  const newest = RELEASES[0]?.time;
  return [
    '<?xml version="1.0" encoding="UTF-8"?>',
    '<feed xmlns="http://www.w3.org/2005/Atom" xml:lang="en">',
    `  <id>${xml(PAGE)}</id>`,
    `  <title>${xml(FEED_TITLE)}</title>`,
    "  <subtitle>Release notes of Tabbit, the free, open-source AI autocomplete for Mac.</subtitle>",
    `  <link rel="self" type="application/atom+xml" href="${xml(SITE + FEED_PATH)}" />`,
    `  <link rel="alternate" type="text/html" href="${xml(PAGE)}" />`,
    ...(newest ? [`  <updated>${newest}</updated>`] : []),
    "  <author>",
    "    <name>Alex Platret</name>",
    `    <uri>${xml(AUTHOR_URL)}</uri>`,
    "  </author>",
    `  <icon>${xml(`${SITE}/favicon.ico`)}</icon>`,
    ...entries,
    "</feed>",
    "",
  ].join("\n");
}
