/**
 * GhostDemo: Tabbit's ghost text, typing by itself.
 *
 * A script of beats is compiled once into a flat list of frames (each frame is the whole visible state plus
 * how long it stays), and one setTimeout walks the list. So a character every ~45 ms re-renders this box only.
 *
 * - First paint (server render, no JS, reduced motion) shows the rest frame: the suggestion marked `rest`, so a still
 *   demo shows grey words too, or without one the finished text just before the loop fades out. With motion allowed, the
 *   loop starts from there after REST_MS.
 * - The loop pauses off screen, while the tab is hidden, and while the visitor has paused the page (PauseMotion).
 *
 * Reuse it anywhere:
 *   <GhostDemo script={[{ type: "type", text: "Running about 10 min" }, { type: "ghost", text: " late, start without me." },
 *     { type: "accept", key: "tick" }, { type: "hold", ms: 1400 }, { type: "clear" }]} />
 * The hero's mail window (TryKeys.tsx) plays its script with the same pieces: useGhostLoop() and <GhostLines/>.
 *
 * Every suggestion on this site has to be one the app would really show. The rules are Tabbit's own
 * (Tabbit/Inference/SuggestionPolicy.swift, Preferences.swift, ValueFloor.swift, TypoDetector.swift):
 *   - at most 4 words (the default length allows 6), 3 at the start of a sentence, 2 with text after the caret on the same line;
 *   - no number, weekday, month or time that is not already typed or on screen ("ten" counts as a number);
 *   - never four words in a row copied from the screen;
 *   - an ending for a half-typed word brings at least 3 letters;
 *   - a typo is fixed after the word is finished (a space or a mark), and only when it is not a real word: "minuets" is.
 *
 * The small inline pieces (<Caret/>, <Ghost/>, <TabChip/>, <Fix/>) are exported for static mockups.
 */
import { useEffect, useMemo, useRef, useState, type ReactNode } from "react";
import { BunnyBadge } from "./Brand";
import { TabGlyph } from "./icons";
import { useInView, useMotionPaused, useReducedMotion } from "../lib/motion";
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
  | { type: "ghost"; text: string; hold?: number; rest?: boolean } // a grey suggestion appears after the caret; rest: the still picture
  | { type: "accept"; key: "tab" | "tick"; hold?: number } // tab: next word (or applies a fix), tick (`): all of it
  | { type: "fix"; wrong: string; right: string; hold?: number } // the last word is a typo: show the fix (with the mark that ended it)
  | { type: "newline"; ms?: number }
  | { type: "hold"; ms: number }
  | { type: "clear" }; // fade out and start again

type FixState = { pre: string; del: string; ins: string; suf: string; whole: string };
export type Frame = { lines: string[]; cur: string; ghost: string; fix: FixState | null; key: "tab" | "tick" | null; fading: boolean; ms: number };

export const diff = (wrong: string, right: string) => {
  let a = 0;
  while (a < wrong.length && a < right.length && wrong[a] === right[a]) a++;
  let b = 0;
  while (b < wrong.length - a && b < right.length - a && wrong[wrong.length - 1 - b] === right[right.length - 1 - b]) b++;
  return { pre: wrong.slice(0, a), del: wrong.slice(a, wrong.length - b), ins: right.slice(a, right.length - b), suf: wrong.slice(wrong.length - b) };
};

function compile(script: Beat[]): { frames: Frame[]; rest: number } {
  const frames: Frame[] = [];
  let s: Omit<Frame, "ms"> = { lines: [], cur: "", ghost: "", fix: null, key: null, fading: false };
  let rest = -1;
  const push = (patch: Partial<Omit<Frame, "ms">>, ms: number) => {
    s = { ...s, ...patch };
    frames.push({ ...s, ms });
  };
  for (const b of script) {
    if (b.type === "type") {
      for (let i = 0; i < b.text.length; i++) push({ cur: s.cur + b.text[i] }, (b.ms ?? 46) + ((i * 7) % 5) * 9);
    } else if (b.type === "ghost") {
      push({ ghost: b.text }, b.hold ?? 700);
      if (b.rest) rest = frames.length - 1;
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
  if (rest >= 0) return { frames, rest };
  rest = frames.length - 1;
  for (let i = frames.length - 1; i >= 0; i--) {
    if (!frames[i].fading && (frames[i].cur || frames[i].lines.length)) {
      rest = i;
      break;
    }
  }
  return { frames, rest };
}

/* ------------------------------------------------------------------ playing it */
/** How long the still picture stays before the loop begins: time to read it. */
const REST_MS = 2200;

/** Walks the script while `ref` is on screen. `stopped` holds it where it is. */
export function useGhostLoop(script: Beat[], stopped = false) {
  const { frames, rest } = useMemo(() => compile(script), [script]);
  const [i, setI] = useState(rest);
  const [ref, active] = useInView<HTMLDivElement>("0px", 0.2);
  const reduced = useReducedMotion();
  const paused = useMotionPaused();
  const iRef = useRef(i);
  iRef.current = i;
  const begun = useRef(false);

  useEffect(() => {
    if (stopped) return;
    if (reduced) {
      setI(rest);
      return;
    }
    if (!active || paused) return;
    const id = window.setTimeout(
      () => {
        begun.current = true;
        setI((n) => (n + 1) % frames.length);
      },
      begun.current ? (frames[iRef.current]?.ms ?? 400) : REST_MS,
    );
    return () => window.clearTimeout(id);
  }, [i, active, reduced, paused, stopped, frames, rest]);

  return { ref, frame: frames[i] ?? frames[rest] };
}

/** One frame of a script: the lines so far, the caret, and what is suggested after it. */
export function GhostLines({ frame: f }: { frame: Frame }) {
  const suggesting = Boolean(f.ghost || f.fix);
  return (
    <div className={`gd-field${f.fading ? " is-fading" : ""}`} aria-hidden="true">
      {f.lines.map((l, n) => (
        <p className="gd-line" key={n}>
          {l || " "}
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
}

/** A bare line that types by itself, for the small demos inside cards. */
export function GhostDemo({ script, description, className = "" }: { script: Beat[]; description: string; className?: string }) {
  const { ref, frame } = useGhostLoop(script);
  return (
    <div ref={ref} className={`gd gd--none ${className}`}>
      <p className="sr-only">{description}</p>
      <div className="gd-bare">
        <GhostLines frame={frame} />
      </div>
    </div>
  );
}

export default GhostDemo;
