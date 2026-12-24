/**
 * Hero. Adapted from Construct Design `kiln` (section 1): its cream ground, its
 * breathing haze and passing sheen, the glinting badge pill, the centred two-line headline and grey paragraph,
 * and a product box that types by itself. Made ours: Tabbit's words, the one carrot orange, the bunny-ear caret
 * in the headline, Download + GitHub actions, the brew line, and the Mail compose window (TryKeys: it plays by itself until
 * someone uses it, then the keys are theirs) in place of Kiln's prompt box. Kiln's petal photograph is replaced by its
 * own orange haze recipe.
 * The stack above the window is kept short, and the headline also scales with the window's height, so the demo is on the
 * first screen of a laptop (1440x900, 1366x768) without scrolling.
 */
import type { CSSProperties } from "react";
import { BrewLine } from "../components/BrewLine";
import { AppleGlyph, GitHubGlyph } from "../components/icons";
import { TryKeys } from "../components/TryKeys";
import { DOWNLOAD_URL, GITHUB_URL, NEW_TAB, REQUIREMENTS } from "../lib/links";
import "./Hero.css";

export function Hero() {
  return (
    <section id="top" className="hero ground-cream" aria-labelledby="hero-title">
      <div className="hero__bg" aria-hidden="true">
        <i />
        <i />
        <i />
        <b className="hero__sheen" />
      </div>

      <div className="wrap hero__intro">
        <p className="hero__badge">
          <b>Free</b>
          <span>Open source, on your Mac, no account</span>
        </p>

        <h1 id="hero-title" className="display hero__title">
          <span className="hero__l1">
            <span className="hero__keep">AI autocomplete</span> for{" "}
          </span>
          <span className="hero__l2">
            your
            <i className="hero__caret" aria-hidden="true" />{" "}
            <span className="hero__ghost">whole Mac.</span>
          </span>
        </h1>

        <p className="lead hero__sub">
          Grey suggestions right at your cursor, in nearly every app you write in. Press Tab to take a word. The AI runs on your Mac, so what you type
          never leaves it.
        </p>

        <div className="hero__cta">
          <a className="btn btn--primary" href={DOWNLOAD_URL}>
            <AppleGlyph />
            Download for Mac
          </a>
          <a className="btn btn--secondary" href={GITHUB_URL} {...NEW_TAB}>
            <GitHubGlyph />
            View on GitHub
          </a>
        </div>
        <div className="hero__fine">
          <p className="hero__meta">{REQUIREMENTS}</p>
          <div className="hero__brew">
            <BrewLine />
          </div>
        </div>
      </div>

      <div className="wrap hero__demo" style={{ "--d": 1 } as CSSProperties}>
        <TryKeys />
      </div>
    </section>
  );
}
