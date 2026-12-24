/**
 * GhostDemo: Tabbit's ghost text, typing by itself.
 *
 * A script of beats is compiled once into a flat list of frames (each frame is the whole visible state plus
 * how long it stays), and one setTimeout walks the list. So a character every ~45 ms re-renders this box only.
 *
 * - First paint (server render, no JS, reduced motion) shows the finished state: the rest frame just before
 *   the loop fades out. With motion allowed, the loop starts from there: fade, then type from the top.
 * - The loop pauses off screen and while the tab is hidden.
 *
 * Reuse it anywhere:
 *   <GhostDemo />                                   the hero: a Mail compose window with the keys below
 *   <GhostDemo chrome="none" keys={false} script={[{ type: "type", text: "Running about 10 min" },
 *     { type: "ghost", text: " late, start without me." }, { type: "accept", key: "tick" }, { type: "hold", ms: 1400 }, { type: "clear" }]} />
 *
 * Every suggestion on this site has to be one the app would really show. The rules are Tabbit's own
 * (Tabbit/Inference/SuggestionPolicy.swift, Preferences.swift, ValueFloor.swift, TypoDetector.swift):
 *   - at most 4 words (the default length), 3 at the start of a sentence, 2 with text after the caret on the same line;
 *   - no number, weekday, month or time that is not already typed or on screen ("ten" counts as a number);
 *   - never four words in a row copied from the screen;
 *   - an ending for a half-typed word brings at least 3 letters;
 *   - a typo is fixed after the word is finished (a space or a mark), and only when it is not a real word: "minuets" is.
 *
 * The small inline pieces (<Caret/>, <Ghost/>, <TabChip/>, <Fix/>) are exported for static mockups.
 */
import { useEffect, useMemo, useRef, useState, type ReactNode } from "react";
import { BunnyBadge } from "./Brand";
import { Keycap } from "./Keycap";
import { MacWindow } from "./MacWindow";
import { TabGlyph } from "./icons";
import { useInView, useReducedMotion } from "../lib/motion";
import "./GhostDemo.css";

/* ------------------------------------------------------------------ inline primitives */
export const Caret = ({ blink = true }: { blink?: boolean }) => <i className={`gd-caret${blink ? " is-blink" : ""}`} aria-hidden="true" />;
export const Ghost = ({ children }: { children: ReactNode }) => <span className="gd-ghost">{children}</span>;
export const TabChip = () => (
  <span className="gd-chip" aria-hidden="true">
    <TabGlyph size={12} />
  </span>
);
/** A typo fix: wrong letters struck in red, right letters in green. */
export const Fix = ({ del, ins }: { del: string; ins: string }) => (
  <span className="gd-fix">
    {del ? <del className="gd-del">{del}</del> : null}
    {ins ? <ins className="gd-ins">{ins}</ins> : null}
  </span>
);

/* ------------------------------------------------------------------ script → frames */
export type Beat =
  | { type: "type"; text: string; ms?: number } // type onto the current line
  | { type: "ghost"; text: string; hold?: number } // a grey suggestion appears after the caret
  | { type: "accept"; key: "tab" | "tick"; hold?: number } // tab: next word (or applies a fix), tick (`): all of it
  | { type: "fix"; wrong: string; right: string; hold?: number } // the last word is a typo: show the fix (with the mark that ended it)
  | { type: "newline"; ms?: number }
  | { type: "hold"; ms: number }
  | { type: "clear" }; // fade out and start again

type FixState = { pre: string; del: string; ins: string; suf: string; whole: string };
type Frame = { lines: string[]; cur: string; ghost: string; fix: FixState | null; key: "tab" | "tick" | null; fading: boolean; ms: number };

const diff = (wrong: string, right: string) => {
  let a = 0;
  while (a < wrong.length && a < right.length && wrong[a] === right[a]) a++;
  let b = 0;
  while (b < wrong.length - a && b < right.length - a && wrong[wrong.length - 1 - b] === right[right.length - 1 - b]) b++;
  return { pre: wrong.slice(0, a), del: wrong.slice(a, wrong.length - b), ins: right.slice(a, right.length - b), suf: wrong.slice(wrong.length - b) };
};

function compile(script: Beat[]): { frames: Frame[]; rest: number } {
  const frames: Frame[] = [];
  let s: Omit<Frame, "ms"> = { lines: [], cur: "", ghost: "", fix: null, key: null, fading: false };
  const push = (patch: Partial<Omit<Frame, "ms">>, ms: number) => {
    s = { ...s, ...patch };
    frames.push({ ...s, ms });
  };
  for (const b of script) {
    if (b.type === "type") {
      for (let i = 0; i < b.text.length; i++) push({ cur: s.cur + b.text[i] }, (b.ms ?? 46) + ((i * 7) % 5) * 9);
    } else if (b.type === "ghost") {
      push({ ghost: b.text }, b.hold ?? 700);
    } else if (b.type === "fix") {
      const at = s.cur.lastIndexOf(b.wrong);
      const head = at >= 0 ? s.cur.slice(0, at) : s.cur;
      const d = diff(b.wrong, b.right);
      push({ cur: head, fix: { ...d, whole: b.right } }, b.hold ?? 1100);
    } else if (b.type === "accept") {
      push({ key: b.key }, 150);
      if (s.fix) push({ cur: s.cur + s.fix.whole, fix: null, key: null }, b.hold ?? 600);
      else if (b.key === "tick") push({ cur: s.cur + s.ghost, ghost: "", key: null }, b.hold ?? 600);
      else {
        const m = /^(\s*\S+)/.exec(s.ghost);
        const word = m ? m[1] : s.ghost;
        push({ cur: s.cur + word, ghost: s.ghost.slice(word.length), key: null }, b.hold ?? 520);
      }
    } else if (b.type === "newline") {
      push({ lines: [...s.lines, s.cur], cur: "", ghost: "" }, b.ms ?? 260);
    } else if (b.type === "hold") {
      if (frames.length) frames[frames.length - 1].ms += b.ms;
    } else if (b.type === "clear") {
      push({ fading: true }, 420);
      push({ lines: [], cur: "", ghost: "", fix: null, key: null, fading: false }, 520);
    }
  }
  let rest = frames.length - 1;
  for (let i = frames.length - 1; i >= 0; i--) {
    if (!frames[i].fading && (frames[i].cur || frames[i].lines.length)) {
      rest = i;
      break;
    }
  }
  return { frames, rest };
}

/* ------------------------------------------------------------------ the default hero script */
export const HERO_SCRIPT: Beat[] = [
  { type: "type", text: "Hi Pr" },
  { type: "ghost", text: "iya,", hold: 650 },
  { type: "accept", key: "tab" },
  { type: "newline" },
  { type: "newline", ms: 120 },
  { type: "type", text: "Thanks for the notes, I’ll" },
  { type: "ghost", text: " send the draft tonight.", hold: 800 },
  { type: "accept", key: "tab", hold: 520 },
  { type: "accept", key: "tick", hold: 700 },
  { type: "newline" },
  { type: "type", text: "See you at the meeitng." },
  { type: "fix", wrong: "meeitng.", right: "meeting.", hold: 1100 },
  { type: "accept", key: "tab", hold: 1900 },
  { type: "clear" },
];

const HERO_DESCRIPTION =
  "Example: writing an email in Mail. After “Hi Pr”, Tabbit suggests “iya,” in grey and Tab accepts it. After “Thanks for the notes, I’ll”, it suggests “send the draft tonight.”: Tab takes one word, the backtick key takes the rest. Then the typo “meeitng” is shown corrected to “meeting”, and Tab applies the fix.";

/* ------------------------------------------------------------------ component */
export function GhostDemo({
  script = HERO_SCRIPT,
  chrome = "mail",
  keys = true,
  description = HERO_DESCRIPTION,
  className = "",
  to = "Priya Raman",
  subject = "Notes on the launch draft",
}: {
  script?: Beat[];
  chrome?: "mail" | "none";
  keys?: boolean;
  description?: string;
  className?: string;
  to?: string;
  subject?: string;
}) {
  const { frames, rest } = useMemo(() => compile(script), [script]);
  const [i, setI] = useState(rest);
  const [ref, active] = useInView<HTMLDivElement>("0px", 0.2);
  const reduced = useReducedMotion();
  const iRef = useRef(i);
  iRef.current = i;

  useEffect(() => {
    if (reduced) {
      setI(rest);
      return;
    }
    if (!active) return;
    const id = window.setTimeout(() => setI((n) => (n + 1) % frames.length), frames[iRef.current]?.ms ?? 400);
    return () => window.clearTimeout(id);
  }, [i, active, reduced, frames, rest]);

  const f = frames[i] ?? frames[rest];
  const suggesting = Boolean(f.ghost || f.fix);

  const field = (
    <div className={`gd-field${f.fading ? " is-fading" : ""}`} aria-hidden="true">
      {f.lines.map((l, n) => (
        <p className="gd-line" key={n}>
          {l || " "}
        </p>
      ))}
      <p className="gd-line gd-line--cur">
        {f.cur}
        {f.fix ? (
          <>
            {f.fix.pre}
            <Fix del={f.fix.del} ins={f.fix.ins} />
            {f.fix.suf}
          </>
        ) : null}
        <Caret blink={!suggesting} />
        {suggesting ? <BunnyBadge size={16} className="gd-badge" /> : null}
        {f.ghost ? <Ghost>{f.ghost}</Ghost> : null}
        {suggesting ? <TabChip /> : null}
      </p>
    </div>
  );

  const keyRow = keys ? (
    <div className="gd-keys" aria-hidden="true">
      <span className="gd-key">
        <Keycap label="tab" size="lg" wide pressed={f.key === "tab"} />
        <span className="gd-key__cap">
          <b>Tab</b> takes the next word
        </span>
      </span>
      <span className="gd-key">
        <Keycap label="`" size="lg" pressed={f.key === "tick"} />
        <span className="gd-key__cap">
          <b>Backtick</b> takes all of it
        </span>
      </span>
    </div>
  ) : null;

  return (
    <div ref={ref} className={`gd gd--${chrome} ${className}`}>
      <p className="sr-only">{description}</p>
      {chrome === "mail" ? (
        <div className="gd-shadow">
          <MacWindow
            title="Notes on the launch draft"
            className="gd-win"
            toolbar={
              <span className="gd-send" aria-hidden="true">
                <svg viewBox="0 0 16 16" width="15" height="15" fill="none" stroke="currentColor" strokeWidth="1.4" strokeLinejoin="round">
                  <path d="M2 8.2 14 2.5 10.6 14 8 9.3z" />
                  <path d="M8 9.3 14 2.5" />
                </svg>
              </span>
            }
          >
            <div className="gd-head" aria-hidden="true">
              <div className="gd-row">
                <span className="gd-k">To:</span>
                <span className="gd-to">{to}</span>
              </div>
              <div className="gd-row">
                <span className="gd-k">Subject:</span>
                <span>{subject}</span>
              </div>
            </div>
            <div className="gd-body">{field}</div>
          </MacWindow>
        </div>
      ) : (
        <div className="gd-bare">{field}</div>
      )}
      {keyRow}
    </div>
  );
}

export default GhostDemo;
