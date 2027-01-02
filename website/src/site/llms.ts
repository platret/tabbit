/**
 * dist/llms.txt (the llmstxt.org proposal): a plain Markdown summary of the site for language models. Built from the
 * same facts as the "At a glance" block and the same page list as the sitemap, so it never says more than the pages.
 */
import { DOWNLOAD_URL, GITHUB_URL, LICENSE_URL, RELEASES_URL } from "../lib/links";
import { GLANCE, VERSION } from "./facts";
import { PAGES, SITE, type PageId } from "./pages";

/** What each page holds, as one line. */
const PAGE_NOTES: Partial<Record<PageId, [string, string]>> = {
  home: ["Home", "what Tabbit does, at a glance, and a FAQ"],
  start: ["Getting started", "setting up Tabbit step by step: the disk image, the two permissions, getting the model, the first Tab, and what to check when no suggestions show"],
  privacy: ["Privacy", "what Tabbit reads, keeps and sends"],
  apps: ["Apps", "how suggestions behave in Mac apps, apps built on web technology, browsers and terminals, and what to do when none show"],
  models: ["Models", "every model, its download size, and setting up Ollama or LM Studio"],
  shortcuts: ["Keys and shortcuts", "keys, rewriting and translating, About me, text shortcuts, Shortcuts and Siri actions"],
  changelog: ["What's new", "release notes"],
};

export function llmsTxt(): string {
  const facts = GLANCE.filter((f) => f.term !== "Latest version").map((f) => `- ${f.term}: ${f.text}`);
  const pages = PAGES.filter((p) => !p.noindex && PAGE_NOTES[p.id]).map((p) => {
    const [name, note] = PAGE_NOTES[p.id]!;
    return `- [${name}](${SITE}${p.path}): ${note}`;
  });
  return [
    "# Tabbit",
    "",
    "> Tabbit is a free, open-source (MIT) AI autocomplete for Mac. It shows the next words in grey at your text cursor in nearly any app. The AI model runs on your Mac, so what you type never leaves it.",
    "",
    `Tabbit is a Mac app with a menu bar icon, made by Alex Platret. Latest version: ${VERSION}.`,
    "",
    ...facts,
    "- Name: not connected to other apps or services that are also called Tabbit.",
    "",
    "## Pages",
    "",
    ...pages,
    "",
    "## Source",
    "",
    `- [GitHub repository and README](${GITHUB_URL})`,
    `- [Releases](${RELEASES_URL})`,
    `- [Download Tabbit.dmg](${DOWNLOAD_URL})`,
    `- [MIT License](${LICENSE_URL})`,
    "",
  ].join("\n");
}
