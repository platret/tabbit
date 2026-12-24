/**
 * The pictures on /changelog/, for releases whose notes describe something you can see. Nothing here is made up for the
 * page: each one is a piece the site or the app already has, held still.
 *   0.4.2  the menu bar icon awake and asleep. Awake is Design/logo/final/menubar.svg; asleep is the outline the app draws,
 *          printed from Tabbit/UI/Mascot/BunnyRenderer.swift and LopEars.swift (droop 1, eyes closed).
 *   0.4.0  the Translate result from the rewrite section on the home page (sections/RewriteTranslate.tsx).
 *   0.3.0  three of the sentences from the languages section on the home page (sections/languageExamples.ts).
 *   0.1.0  the line from the demo window at the top of the home page, with its two keys.
 * A release without an entry here simply has no picture. When you add one, take it from the app, not from imagination.
 */
import { useState, type ReactNode } from "react";
import { BunnyBadge } from "../components/Brand";
import { Caret, Ghost, TabChip } from "../components/GhostDemo";
import { Keycap } from "../components/Keycap";
import { LANGUAGE_EXAMPLES } from "../sections/languageExamples";
import { ORIGINAL } from "../sections/RewriteBelt";
import { RewriteTranslate } from "../sections/RewriteTranslate";
import "./ReleasePictures.css";

const MENU_BAR_AWAKE =
  "M211.65 145.08 A86.75 86.75 0 1 1 48 185.25 L48 53.38 A28 28 0 0 1 104 53.38 L104 82.01 A17.35 17.35 0 0 0 123.58 99.21 A86.75 86.75 0 0 1 138.46 98.57 A22.56 22.56 0 0 0 158.96 87.31 L192.05 30 A28 28 0 0 1 240.55 58 L212.46 106.65 A39.91 39.91 0 0 0 211.65 145.08 Z M120 172 A12 12 0 0 1 144 172 L144 196 A12 12 0 0 1 120 196 Z M168 172 A12 12 0 0 1 192 172 L192 196 A12 12 0 0 1 168 196 Z";
const MENU_BAR_ASLEEP =
  "M119.53 123.39C127.19 120.73 135.43 119.32 144 119.32C152.57 119.32 160.81 120.73 168.47 123.39C197.14 112.84 222.26 113.47 242.26 127.01C261.68 140.17 273.48 163.70 278.99 196.50C280.85 207.52 273.42 217.95 262.40 219.81C251.38 221.66 240.95 214.23 239.09 203.21C235.24 180.28 228.29 166.42 219.57 160.51C216.80 158.64 213.53 157.39 209.67 156.86C216.47 168.20 220.34 181.47 220.34 195.66C220.34 237.82 186.16 272 144 272C101.84 272 67.66 237.82 67.66 195.66C67.66 181.47 71.53 168.20 78.33 156.86C74.47 157.39 71.20 158.64 68.43 160.51C59.71 166.42 52.76 180.28 48.91 203.21C47.05 214.23 36.62 221.66 25.60 219.81C14.58 217.95 7.15 207.52 9.01 196.50C14.52 163.70 26.32 140.17 45.74 127.01C65.74 113.47 90.86 112.84 119.53 123.39ZM155.83 198.78L155.83 198.78C155.83 203.16 152.29 206.70 147.91 206.70L135.24 206.70C130.87 206.70 127.32 203.16 127.32 198.78L127.32 198.78C127.32 194.41 130.87 190.86 135.24 190.86L147.91 190.86C152.29 190.86 155.83 194.41 155.83 198.78ZM198.07 198.78L198.07 198.78C198.07 203.16 194.53 206.70 190.15 206.70L177.48 206.70C173.11 206.70 169.56 203.16 169.56 198.78L169.56 198.78C169.56 194.41 173.11 190.86 177.48 190.86L190.15 190.86C194.53 190.86 198.07 194.41 198.07 198.78Z";

const MenuBarIcon = ({ d }: { d: string }) => (
  <svg viewBox="0 0 288 288" width="88" height="88" aria-hidden="true">
    <path fill="currentColor" fillRule="evenodd" d={d} />
  </svg>
);

function Naps() {
  return (
    <ul className="pic-naps">
      <li>
        <MenuBarIcon d={MENU_BAR_AWAKE} />
        <span>Awake</span>
      </li>
      <li>
        <MenuBarIcon d={MENU_BAR_ASLEEP} />
        <span>Asleep</span>
      </li>
    </ul>
  );
}

function Translate() {
  const [language, setLanguage] = useState(0);
  return (
    <div className="pic-translate">
      <div className="pic-panel">
        <p className="label">Selected text</p>
        <p className="rw__text">
          <mark className="rw__sel">{ORIGINAL}</mark>
        </p>
      </div>
      <div className="pic-panel" aria-live="polite">
        <p className="label pic-translate__label">Translate</p>
        <RewriteTranslate language={language} onPick={setLanguage} />
      </div>
    </div>
  );
}

const SHOWN_LANGUAGES = ["de", "fr", "de-CH"];
function Languages() {
  return (
    <ul className="pic-panel pic-languages">
      {LANGUAGE_EXAMPLES.filter((e) => SHOWN_LANGUAGES.includes(e.lang)).map((e) => (
        <li key={e.lang}>
          <span className="label">{e.name}</span>
          <span className="pic-line" lang={e.lang}>
            {e.typed}
            <Caret blink={false} />
            <span className="sr-only"> Suggestion:</span>
            <Ghost>{e.ghost}</Ghost>
          </span>
        </li>
      ))}
    </ul>
  );
}

function FirstVersion() {
  return (
    <div className="pic-first">
      <p className="pic-panel pic-line">
        Thanks for the notes, I’ll
        <Caret blink={false} />
        <BunnyBadge size={16} className="pic-badge" />
        <span className="sr-only"> Suggestion:</span>
        <Ghost> send the draft tonight.</Ghost>
        <TabChip />
      </p>
      <ul className="pic-keys">
        <li>
          <span aria-hidden="true">
            <Keycap label="tab" wide />
          </span>
          <span>
            <b>Tab</b> takes the next word
          </span>
        </li>
        <li>
          <span aria-hidden="true">
            <Keycap label="`" />
          </span>
          <span>
            <b>Backtick</b> takes all of it
          </span>
        </li>
      </ul>
    </div>
  );
}

const PICTURES: Record<string, { picture: ReactNode; caption: string }> = {
  "0.4.2": { picture: <Naps />, caption: "The bunny in your menu bar." },
  "0.4.0": { picture: <Translate />, caption: "Pick a language to see the same sentence in it." },
  "0.3.0": { picture: <Languages />, caption: "Suggestions in the language you are writing, and Swiss spelling with ss." },
  "0.1.0": { picture: <FirstVersion />, caption: "Grey text at your cursor, and the two keys that take it." },
};

export function ReleasePicture({ version }: { version: string }) {
  const entry = PICTURES[version];
  if (!entry) return null;
  return (
    <figure className="pic">
      <div className="pic__stage">{entry.picture}</div>
      <figcaption className="pic__caption">{entry.caption}</figcaption>
    </figure>
  );
}
