/**
 * The site: one client bundle, one component per page. The page comes from the URL path (src/site/pages.ts), which
 * is also how scripts/prerender.mjs renders each page into its own dist/<path>/index.html. There are no client-side
 * routes: every link between pages is a normal page load, and in-page links are #anchors.
 */
import type { ComponentType } from "react";
import { Shell } from "./components/Shell";
import { useRevealOnScroll } from "./lib/motion";
import { Home } from "./pages/Home";
import { StartPage } from "./pages/StartPage";
import { PrivacyPage } from "./pages/PrivacyPage";
import { AppsPage } from "./pages/AppsPage";
import { ModelsPage } from "./pages/ModelsPage";
import { ShortcutsPage } from "./pages/ShortcutsPage";
import { ChangelogPage } from "./pages/ChangelogPage";
import { NotFoundPage } from "./pages/NotFoundPage";
import { pageForPath, type PageId } from "./site/pages";

const BODIES: Record<PageId, ComponentType> = {
  home: Home,
  start: StartPage,
  privacy: PrivacyPage,
  apps: AppsPage,
  models: ModelsPage,
  shortcuts: ShortcutsPage,
  changelog: ChangelogPage,
  notfound: NotFoundPage,
};

export default function App({ path }: { path: string }) {
  useRevealOnScroll();
  const page = pageForPath(path);
  const Body = BODIES[page.id];
  return (
    <Shell home={page.id === "home"}>
      <Body />
    </Shell>
  );
}
