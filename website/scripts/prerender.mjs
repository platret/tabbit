// Prerender every page in src/site/pages.ts into dist/<path>/index.html (the 404 into dist/404.html), then write
// dist/sitemap.xml and dist/llms.txt from the same list, and dist/changelog/feed.xml from the release notes. Each page's content is in its HTML without JavaScript, and its
// head (title, description, canonical, social cards, JSON-LD on the home page) replaces the marked block in index.html.
import { readFile, writeFile, mkdir, rm } from "node:fs/promises";
import { execFileSync } from "node:child_process";
import { fileURLToPath, pathToFileURL } from "node:url";
import path from "node:path";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const repo = path.resolve(root, "..");
const ssr = await import(pathToFileURL(path.join(root, "dist-ssr/entry-server.js")).href);
const template = await readFile(path.join(root, "dist/index.html"), "utf8");
const HEAD = /<!--head:start-->[\s\S]*?<!--head:end-->/;
if (!template.includes("<!--app-->") || !HEAD.test(template)) {
  throw new Error("dist/index.html lacks the <!--app--> or <!--head:start-->…<!--head:end--> marker");
}

for (const page of ssr.PAGES) {
  // functions as replacements, so a "$" in the content is never read as a replacement pattern
  const html = template.replace(HEAD, () => ssr.headFor(page)).replace("<!--app-->", () => ssr.render(page.path));
  const out = path.join(root, "dist", page.id === "notfound" ? "404.html" : path.join(page.path, "index.html"));
  await mkdir(path.dirname(out), { recursive: true });
  await writeFile(out, html);
  console.log(`prerendered ${path.relative(root, out)}`);
}

const git = (args) => {
  try {
    return execFileSync("git", args, { cwd: repo, encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] }).trim();
  } catch {
    return "";
  }
};
// lastmod = the day of the last commit that touched the page's own sources. In a shallow clone (or without git) every
// file looks new, so lastmod is left out rather than guessed.
const fullHistory = git(["rev-parse", "--is-shallow-repository"]) === "false";
const entries = ssr.PAGES.filter((p) => !p.noindex).map((p) => ({
  path: p.path,
  lastmod: fullHistory && p.sources.length ? git(["log", "-1", "--format=%cs", "--", ...p.sources]) || null : null,
}));
await writeFile(path.join(root, "dist/sitemap.xml"), ssr.sitemapXml(entries));
await writeFile(path.join(root, "dist/llms.txt"), ssr.llmsTxt());
const feed = ssr.atomFeed();
await writeFile(path.join(root, "dist", ssr.FEED_PATH), feed);
if (!feed.includes("<updated>")) console.warn("release feed: no dates, because this clone is shallow. A feed needs them; CI has the full history.");
console.log(`wrote dist/sitemap.xml (${entries.length} pages), dist/llms.txt and dist${ssr.FEED_PATH}`);
await rm(path.join(root, "dist-ssr"), { recursive: true, force: true });
