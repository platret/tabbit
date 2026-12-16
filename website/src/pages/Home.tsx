/**
 * The home page. Section order and grounds from research/art-direction.md:
 *   1 hero (cream) → 2 apps (white sheet over the hero) → 3 features bento (paper) → 3b the 35-second film (paper)
 *   → 4 rewrite belt (cream) → 4b languages (paper)
 *   → 5 privacy (warm ink, heatmap float crossing into 6) → 6 faq (cream) → 6b at a glance (cream)
 *   → 7 closing download (cream) → footer scene.
 * Flow rules live in styles/base.css: same-ground neighbours share a lighter gap, the apps sheet and the night
 * privacy sheet arrive with rounded tops, and the nav marks the section under the middle of the viewport.
 */
import { Hero } from "../sections/Hero";
import { Faq } from "../sections/Faq";
import { Download } from "../sections/Download";
import { AppWall } from "../sections/AppWall";
import { RewriteBelt } from "../sections/RewriteBelt";
import { Privacy } from "../sections/Privacy";
import { Features } from "../sections/Features";
import { Film } from "../sections/Film";
import { Languages } from "../sections/Languages";
import { Glance } from "../sections/Glance";

export function Home() {
  return (
    <>
      <Hero />
      <AppWall />
      <Features />
      <Film />
      <RewriteBelt />
      <Languages />
      <Privacy />
      <Faq />
      <Glance />
      <Download />
    </>
  );
}
