/**
 * Section 3, #features: "Six small habits." A 12-column bento on paper with a hierarchy: the core habit (the next
 * word) is one full-width lead card with its demo large; four cards of live mini-demos follow; the one shortcut the hero does
 * not have closes the section as a bare row on the paper, two big keycaps with no card around them
 * (src/sections/features/Demos.tsx). Demos are decorative
 * (aria-hidden) and each card carries an sr-only description of what its demo shows.
 * Motion reference: Kiln's streaming-chat and code-window loops (calm, one change every 1–2 s).
 */
import type { CSSProperties, ReactNode } from "react";
import { SectionHead } from "../components/SectionHead";
import { LearnDemo, MidLineDemo, NextWordDemo, RewriteDemo, RoomDemo, TypoDemo } from "./features/Demos";
import "./Features.css";

type Card = { key: string; title: string; text: string; sr: string; demo: ReactNode };

const CARDS: Card[] = [
  {
    key: "next",
    title: "The next word, already there",
    text: "Grey text waits at your caret. Tab takes one word at a time, so the sentence stays yours.",
    sr: "Example: replying in a team chat. After “On it, I’ll”, Tabbit suggests “send you my notes.” in grey. Tab takes it word by word, the backtick key takes the rest.",
    demo: <NextWordDemo />,
  },
  {
    key: "typo",
    title: "Typos, caught in passing",
    text: "Wrong letters get struck out, the right ones show up in green, and Tab puts them in.",
    sr: "Example: “mintues” is shown with “tu” struck out in red and “ut” added in green. Tab applies the fix and the word becomes “minutes”.",
    demo: <TypoDemo />,
  },
  {
    key: "mid",
    title: "Fills the gap you left",
    text: "Click back into a sentence and the idea floats just under it, so nothing you wrote gets covered.",
    sr: "Example: the caret sits inside “Could we push the review to … so Sam can join?” A small bubble under the line suggests “tomorrow”, and Tab drops it in place.",
    demo: <MidLineDemo />,
  },
  {
    key: "learn",
    title: "Picks up your names",
    text: "Type a name or an acronym twice and Tabbit keeps it, spelling and capitals included.",
    sr: "Example: after “Okonkwo” and “OKR” are each typed a second time, they appear as learned words. Later, typing “Oko” brings up “Okonkwo” as a suggestion.",
    demo: <LearnDemo />,
  },
  {
    key: "room",
    title: "Reads the room",
    text: "Optional screen and page context lets replies fit what you are reading. It never leaves your Mac.",
    sr: "Example: a message on screen says “Still on for Thursday? I land at 2, so any time after 3 is good.” Tabbit picks up Thursday and after 3. After “Yes,” it suggests “Thursday after 3 works.”, and Tab takes it word by word.",
    demo: <RoomDemo />,
  },
  {
    key: "keys",
    title: "Rewrites what you select",
    text: "Select a sentence, press Option and backtick, and pick how it should sound.",
    sr: "Example: the line “Running late, please start without me.” is selected. Option and backtick rewrite it in a friendly tone: “Sorry, I’m running a little late! Please start without me.”",
    demo: <RewriteDemo />,
  },
];

export function Features() {
  return (
    <section id="features" className="section ground-paper" aria-labelledby="features-title">
      <div className="wrap">
        <SectionHead
          id="features-title"
          title={[
            "Six small habits.",
            <>
              <i className="ghost-caret" aria-hidden="true" />
              All of them quiet.
            </>,
          ]}
          lead="Tabbit sits beside your caret and speaks up only when it has something useful. Keep typing and it steps aside."
        />
        <ul className="feat-grid" role="list">
          {CARDS.map((c, n) => (
            <li key={c.key} className={`feat feat--${c.key}`} data-reveal style={{ "--d": n % 2 } as CSSProperties}>
              <div className="feat__stage" aria-hidden="true">
                {c.demo}
              </div>
              <div className="feat__copy">
                <h3 className="feat__title">{c.title}</h3>
                <p className="feat__text">{c.text}</p>
                <p className="sr-only">{c.sr}</p>
              </div>
            </li>
          ))}
        </ul>
      </div>
    </section>
  );
}

export default Features;
