/**
 * Every page of the site and its head tags, in one list. scripts/prerender.mjs renders each page into
 * dist/<path>/index.html (the 404 into dist/404.html), writes headFor(page) into the marked head block of the built
 * index.html, and builds dist/sitemap.xml from the same list. In the browser, App picks the page by its path.
 */
import { PUBLISHED_VERSIONS } from "virtual:release-notes";
import { FEED_PATH } from "../lib/links";
import { shareCardFor } from "./shareCards";
import { homeStructuredData } from "./structuredData";
import { FEED_TITLE, VERSION } from "./facts";

export type PageId = "home" | "start" | "privacy" | "apps" | "models" | "shortcuts" | "changelog" | "notfound";

export type Page = {
  id: PageId;
  /** With a trailing slash; Cloudflare serves /privacy/ from dist/privacy/index.html. */
  path: string;
  title: string;
  description: string;
  /** og:title and twitter:title when they differ from the title. */
  ogTitle?: string;
  /** The 404: robots noindex, no canonical, not in the sitemap. */
  noindex?: boolean;
  /** Repo-relative paths whose last commit dates the page (sitemap lastmod). */
  sources: string[];
};

/** This file holds every page's title and description, so it dates every page. */
const THIS_FILE = "website/src/site/pages.ts";
const CASK = "packaging/homebrew-tap/Casks/tabbit.rb";

/** The site's origin, without a trailing slash (SITE_URL at build time, see vite.config.ts). */
export const SITE: string = __SITE_ORIGIN__;

/**
 * The one-sentence description shared by the home page, its social cards and the manifest. The one tagline is
 * "Free AI autocomplete for your whole Mac" (og:title, site.webmanifest, footer and h1 without "Free"); the one
 * definition is "Tabbit is a free, open-source AI autocomplete for Mac" (FAQ, JSON-LD, llms.txt, README).
 */
export const HOME_DESCRIPTION =
  "Free, open-source AI autocomplete for Mac. Grey suggestions at your cursor in nearly any app. The AI runs on your Mac, so your typing never leaves it.";

export const PAGES: Page[] = [
  {
    id: "home",
    path: "/",
    title: "Tabbit: free, private AI autocomplete for your whole Mac",
    ogTitle: "Tabbit: free AI autocomplete for your whole Mac",
    description: HOME_DESCRIPTION,
    sources: ["website/src/pages/Home.tsx", "website/src/sections", "website/src/components", "website/src/site", "website/index.html", CASK],
  },
  {
    id: "start",
    path: "/start/",
    title: "Get started with Tabbit: from download to your first Tab",
    description:
      "Setting up Tabbit on a Mac, step by step with pictures: open the disk image, turn on two permissions, get the model (3.4 GB), press Tab.",
    sources: ["website/src/pages/StartPage.tsx", "website/src/assets/tour", THIS_FILE],
  },
  {
    id: "privacy",
    path: "/privacy/",
    title: "Tabbit privacy: what it reads, keeps and sends",
    description: "Tabbit's AI runs on your Mac. What it reads while you type, what it keeps on your Mac, and the only two reasons it goes online.",
    sources: ["website/src/pages/PrivacyPage.tsx", THIS_FILE],
  },
  {
    id: "apps",
    path: "/apps/",
    title: "Which Mac apps Tabbit works in, and what to expect",
    description:
      "How Tabbit's autocomplete behaves in Mac apps, Slack, Teams, VS Code, browsers and terminals, and what to do when no suggestion shows up.",
    sources: ["website/src/pages/AppsPage.tsx", THIS_FILE],
  },
  {
    id: "models",
    path: "/models/",
    title: "Tabbit models: Gemma, Apple Intelligence, Ollama, LM Studio",
    description:
      "Pick the model Tabbit runs on your Mac: Gemma 4 E2B Base (recommended, 3.4 GB), eight more through llama.cpp, Apple Intelligence, or Ollama and LM Studio.",
    sources: ["website/src/pages/ModelsPage.tsx", THIS_FILE],
  },
  {
    id: "shortcuts",
    path: "/shortcuts/",
    title: "Tabbit keys, text shortcuts and Shortcuts actions",
    description:
      "Tab takes the next word, backtick the whole suggestion, Esc undoes, Option-backtick rewrites or translates. Plus arrow keys, About me and Siri actions.",
    sources: ["website/src/pages/ShortcutsPage.tsx", THIS_FILE],
  },
  {
    id: "changelog",
    path: "/changelog/",
    title: "What's new in Tabbit: release notes",
    description: `Every Tabbit release, newest first. Tabbit is a free, open-source AI autocomplete for Mac. The latest version is ${VERSION}.`,
    // Only the notes of published versions: notes committed ahead of a release are not on the page yet.
    sources: ["website/src/pages/ChangelogPage.tsx", "website/src/pages/ReleasePictures.tsx", THIS_FILE, ...PUBLISHED_VERSIONS.map((v) => `scripts/release/notes/${v}.html`), CASK],
  },
  {
    id: "notfound",
    path: "/404.html",
    title: "Page not found · Tabbit",
    description: "This page doesn't exist. Tabbit, the free AI autocomplete for Mac, is on the home page.",
    noindex: true,
    sources: [],
  },
];

/** The page for a URL path. Unknown paths (and the 404 itself) get the 404 page, as Cloudflare serves dist/404.html for them. */
export function pageForPath(pathname: string): Page {
  const p = pathname.replace(/index\.html$/, "");
  const withSlash = p.endsWith("/") ? p : `${p}/`;
  return PAGES.find((x) => x.path === withSlash && !x.noindex) ?? PAGES.find((x) => x.id === "notfound")!;
}

/** Escapes text for an HTML attribute value or element content. */
function esc(s: string): string {
  return s.replace(/&/g, "&amp;").replace(/"/g, "&quot;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}

/** The page's head tags, written by scripts/prerender.mjs between <!--head:start--> and <!--head:end--> in index.html. */
export function headFor(p: Page): string {
  const lines = [`<title>${esc(p.title)}</title>`, `<meta name="description" content="${esc(p.description)}" />`];
  if (p.noindex) {
    lines.push(`<meta name="robots" content="noindex" />`);
    return lines.join("\n    ");
  }
  const url = `${SITE}${p.path}`;
  const card = shareCardFor(p.id);
  const image = `${SITE}${card.image}`;
  const social = p.ogTitle ?? p.title;
  lines.push(
    `<link rel="canonical" href="${esc(url)}" />`,
    `<link rel="alternate" type="application/atom+xml" title="${FEED_TITLE}" href="${esc(`${SITE}${FEED_PATH}`)}" />`,
    `<meta property="og:type" content="website" />`,
    `<meta property="og:site_name" content="Tabbit" />`,
    `<meta property="og:title" content="${esc(social)}" />`,
    `<meta property="og:description" content="${esc(p.description)}" />`,
    `<meta property="og:url" content="${esc(url)}" />`,
    `<meta property="og:image" content="${esc(image)}" />`,
    `<meta property="og:image:width" content="1200" />`,
    `<meta property="og:image:height" content="630" />`,
    `<meta property="og:image:alt" content="${esc(card.alt)}" />`,
    `<meta name="twitter:card" content="summary_large_image" />`,
    `<meta name="twitter:title" content="${esc(social)}" />`,
    `<meta name="twitter:description" content="${esc(p.description)}" />`,
    `<meta name="twitter:image" content="${esc(image)}" />`,
    `<meta name="twitter:image:alt" content="${esc(card.alt)}" />`,
  );
  if (p.id === "home") {
    // JSON in a script element: only "<" can end it early, so it is escaped as \u003c (still valid JSON).
    lines.push(`<script type="application/ld+json">${JSON.stringify(homeStructuredData()).replace(/</g, "\\u003c")}</script>`);
  }
  return lines.join("\n    ");
}

/** dist/sitemap.xml: absolute URLs, lastmod only when it is known (Google ignores priority and changefreq). */
export function sitemapXml(entries: { path: string; lastmod: string | null }[]): string {
  const urls = entries.map(
    (e) => `  <url>\n    <loc>${esc(`${SITE}${e.path}`)}</loc>${e.lastmod ? `\n    <lastmod>${esc(e.lastmod)}</lastmod>` : ""}\n  </url>`,
  );
  return `<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n${urls.join("\n")}\n</urlset>\n`;
}
