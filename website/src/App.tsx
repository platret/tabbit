/**
 * The Tabbit homepage. Section order and grounds from research/art-direction.md:
 *   1 hero (cream) → 2 apps (white sheet over the hero) → 3 features bento (paper) → 3b the 35-second film (paper)
 *   → 4 rewrite belt (cream)
 *   → 5 privacy (warm ink, heatmap float crossing into 6) → 6 faq (cream) → 7 closing download (cream) → footer scene.
 * Flow rules live in styles/base.css: same-ground neighbours share a lighter gap, the apps sheet and the night
 * privacy sheet arrive with rounded tops, and the nav marks the section under the middle of the viewport.
 */
import { Nav } from "./components/Nav";
import { Hero } from "./sections/Hero";
import { Footer } from "./sections/Footer";
import { Faq } from "./sections/Faq";
import { Download } from "./sections/Download";
import { AppWall } from "./sections/AppWall";
import { RewriteBelt } from "./sections/RewriteBelt";
import { Privacy } from "./sections/Privacy";
import { Features } from "./sections/Features";
import { Film } from "./sections/Film";
import { useRevealOnScroll } from "./lib/motion";

export default function App() {
  useRevealOnScroll();
  return (
    <>
      <a className="skip-link" href="#main">
        Skip to content
      </a>
      <Nav />
      <main id="main">
        <Hero />
        <AppWall />
        <Features />
        <Film />
        <RewriteBelt />
        <Privacy />
        <Faq />
        <Download />
      </main>
      <Footer />
    </>
  );
}
