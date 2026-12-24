// oxlint-disable react/only-export-components -- the build-time server entry (scripts/prerender.mjs), never hot-reloaded
import { StrictMode } from "react";
import { renderToString } from "react-dom/server";
import App from "./App";

/** Used only at build time by scripts/prerender.mjs: the page list, each page's head tags, the sitemap, the release feed and llms.txt. */
export { PAGES, headFor, sitemapXml } from "./site/pages";
export { llmsTxt } from "./site/llms";
export { atomFeed } from "./site/feed";
export { FEED_PATH } from "./lib/links";

/** One page as HTML, so it is visible before (and without) JavaScript. */
export function render(path: string): string {
  return renderToString(
    <StrictMode>
      <App path={path} />
    </StrictMode>,
  );
}
