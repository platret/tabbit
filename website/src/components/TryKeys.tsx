/**
 * TryKeys: the hero's mail window, and the keys under it.
 *
 * Until someone touches it, it plays HERO_SCRIPT by itself (GhostDemo's loop). A click, a tap, a key cap or keyboard focus
 * stops the loop for good and hands the mail over: a real text field with the app's own keys. What is suggested is
 * scripted in lib/trykeys.ts; nothing leaves the page.
 *
 * How the field is drawn: a <textarea> with see-through letters lies over .tk-ink, which draws the same text together with
 * the caret, the bunny and the grey words. Both use one font and one width, so clicks and selections land where they look.
 *
 * The Tab key is only caught while something is suggested. With nothing suggested it moves on as always, Shift-Tab always
 * leaves, and Esc puts the suggestion away, so there is always a way out. Someone tabbing through the page is let go too:
 * a second Tab right after the field got the focus moves on (the app does the same in forms: `focusTabGrace`, 0.35 s).
 *
 * Touch: the field takes the focus without calling up the on-screen keyboard (inputmode="none"; a hardware keyboard still
 * works), and the key caps do the work.
 */
import { useEffect, useId, useLayoutEffect, useRef, useState, type KeyboardEvent, type PointerEvent } from "react";
import { BunnyBadge } from "./Brand";
import { PauseMotion } from "./PauseMotion";
import { Caret, diff, Fix, Ghost, GhostLines, TabChip, useGhostLoop, type Beat } from "./GhostDemo";
import { Keycap } from "./Keycap";
import { MacWindow } from "./MacWindow";
import { canUndo, EXAMPLES, isOffering, press, start, type, type TryKey, type TryState } from "../lib/trykeys";
import "./TryKeys.css";

const HERO_SCRIPT: Beat[] = [
  { type: "type", text: "Hi Pr" },
  { type: "ghost", text: "iya,", hold: 650 },
  { type: "accept", key: "tab" },
  { type: "newline" },
  { type: "newline", ms: 120 },
  { type: "type", text: "Thanks for the notes, I’ll" },
  { type: "ghost", text: " send the draft tonight.", hold: 800, rest: true },
  { type: "accept", key: "tab", hold: 520 },
  { type: "accept", key: "tick", hold: 700 },
  { type: "newline" },
  { type: "type", text: "See you at the meeitng." },
  { type: "fix", wrong: "meeitng.", right: "meeting.", hold: 1100 },
  { type: "accept", key: "tab", hold: 1900 },
  { type: "clear" },
];

const DESCRIPTION =
  "Example: writing an email in Mail. After “Hi Pr”, Tabbit suggests “iya,” in grey and Tab accepts it. After “Thanks for the notes, I’ll”, it suggests “send the draft tonight.”: Tab takes one word, the backtick key takes the rest. Then the typo “meeitng” is shown corrected to “meeting”, and Tab applies the fix.";

const FOCUS_GRACE_MS = 350;
/** How long a key cap stays down when it was clicked or tapped. */
const PRESS_MS = 160;
/** The longest mail that can be written here. */
const MAX_CHARS = 320;
const MAX_LINES = 9;

/** Option-arrow works in the field too, but it does what Tab does; the keys page has it. */
const CAPS: { key: TryKey; face: string; name: string; does: string }[] = [
  { key: "tab", face: "tab", name: "Tab", does: "takes the next word" },
  { key: "tick", face: "`", name: "Backtick", does: "takes all of it" },
  { key: "right", face: "→", name: "Right arrow", does: "takes the rest of the sentence" },
  { key: "esc", face: "esc", name: "Esc", does: "takes it back, or hides it" },
];

/** The line under the text: what just happened, or what to try next. */
function hint(s: TryState, used: ReadonlySet<TryKey | "type">, touch: boolean, caretAtEnd: boolean): string {
  if (!caretAtEnd) return "Put the cursor at the end of the text to see the grey words.";
  const Press = touch ? "Tap" : "Press";
  if (s.fix) return `A typo. ${Press} Tab to put it right.`;
  if (s.ghost) {
    if (!used.has("tab")) return `${Press} Tab to take the next word.`;
    if (!used.has("tick")) return `Now ${touch ? "tap" : "press"} backtick (\`) to take all the grey words.`;
    if (!used.has("esc") && s.undo.length) return `${Press} Esc to take back what you just took.`;
    if (!touch && !used.has("type")) return "Or type the grey letters yourself. The suggestion stays.";
    return touch ? "Tap any key below." : "Any of the keys below works. Or type something else.";
  }
  if (s.last === "undone") return touch ? "Taken back. Try the next example." : "Taken back. Type on, or press Tab to leave the field.";
  if (s.last === "hidden") return touch ? "Hidden. Try the next example." : "Hidden. Type on, or press Tab to leave the field.";
  if (!s.text.trim()) return touch ? "Empty. Try the next example." : "Empty. Type Thanks and a space, or press Next example.";
  if (s.last === "typed") return "Nothing is prepared for these words. The real app asks its model.";
  return touch ? "That was all of it. Try the next example." : "That was all of it. Type on, or press Tab to leave the field.";
}

export function TryKeys() {
  /** Someone has started: from here on the loop never comes back. */
  const [on, setOn] = useState(false);
  const { ref: root, frame } = useGhostLoop(HERO_SCRIPT, on);
  const [state, setState] = useState(() => start(0));
  const [example, setExample] = useState(0);
  const [used, setUsed] = useState<ReadonlySet<TryKey | "type">>(() => new Set());
  const [down, setDown] = useState<TryKey | null>(null);
  /** Text that is still being composed (an accent waiting for its letter). It counts once it is done. */
  const [draft, setDraft] = useState<string | null>(null);
  const [caretAtEnd, setCaretAtEnd] = useState(true);
  const [focused, setFocused] = useState(false);
  /** The field, and every word that says "try it", are there once the page runs. Until then the window is a picture. */
  const [ready, setReady] = useState(false);
  const [touch, setTouch] = useState(false);
  /** The last letters did not fit any more. */
  const [full, setFull] = useState(false);
  const [capStop, setCapStop] = useState(0);

  const field = useRef<HTMLTextAreaElement>(null);
  const caps = useRef<HTMLDivElement>(null);
  const lift = useRef(0);
  /** Tab is held down since it took a word: its repeats must not run on through the page. */
  const held = useRef(false);
  const byPointer = useRef(false);
  const focusedAt = useRef(0);
  /** A dead-key backtick is being turned into a key press: the browser's own events about it do not count. */
  const swallowing = useRef(false);
  const id = useId();

  useEffect(() => {
    setReady(true);
    const mq = window.matchMedia("(hover: none) and (pointer: coarse)");
    const read = () => setTouch(mq.matches);
    read();
    mq.addEventListener("change", read);
    return () => {
      mq.removeEventListener("change", read);
      window.clearTimeout(lift.current);
    };
  }, []);

  // Words that were not typed leave the browser's caret behind; it belongs after them.
  useLayoutEffect(() => {
    const el = field.current;
    if (!el || document.activeElement !== el || state.last === "typed" || state.last === "through") return;
    el.setSelectionRange(el.value.length, el.value.length);
    setCaretAtEnd(true);
  }, [state]);

  const text = draft ?? state.text;
  const composing = draft !== null;
  /** Grey words are only offered at the end of the text; anywhere else the keys do what they always do. */
  const offering = on && caretAtEnd && !composing && isOffering(state);

  /** Hands the mail over, and brings the window and its keys on screen together. */
  function begin(scroll = true) {
    setOn(true);
    if (!scroll) return;
    const calm = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    root.current?.scrollIntoView({ block: "nearest", behavior: calm ? "auto" : "smooth" });
  }

  function mark(what: TryKey | "type") {
    setUsed((had) => (had.has(what) ? had : new Set(had).add(what)));
  }

  function hit(key: TryKey) {
    setFull(false);
    setState((s) => press(s, key, Date.now()));
    mark(key);
  }

  function light(key: TryKey, ms?: number) {
    window.clearTimeout(lift.current);
    setDown(key);
    if (ms) lift.current = window.setTimeout(() => setDown(null), ms);
  }

  function release() {
    held.current = false;
    window.clearTimeout(lift.current);
    // A quick press is still seen.
    lift.current = window.setTimeout(() => setDown(null), PRESS_MS / 2);
  }

  function next() {
    const to = (example + 1) % EXAMPLES.length;
    setExample(to);
    setState(start(to));
    setFull(false);
    setDraft(null);
    setCaretAtEnd(true);
    enter();
  }

  /** Puts the visitor in the field, after a click elsewhere. */
  function enter() {
    field.current?.focus({ preventScroll: true });
    focusedAt.current = 0;
  }

  function onKeyDown(event: KeyboardEvent<HTMLTextAreaElement>) {
    if (event.nativeEvent.isComposing || composing) return;
    if (event.metaKey || event.ctrlKey) return;
    const { key, altKey, shiftKey, repeat } = event;
    let is: TryKey | null = null;
    if (key === "Tab" && !shiftKey && !altKey) is = "tab";
    // "<": on ISO keyboards, such as Swiss German, the app's key is the one next to the left Shift.
    else if (key === "`" || (key === "<" && !shiftKey && !altKey)) is = "tick";
    else if (key === "ArrowRight" && !shiftKey) is = altKey ? "optright" : "right";
    else if (key === "Escape") is = "esc";
    if (!is) return;

    if (is === "tab") {
      // Held down since before the field had the focus, or a second Tab right after it: on its way through the page.
      if (repeat && !held.current) return;
      if (Date.now() - focusedAt.current < FOCUS_GRACE_MS) return;
      if (repeat && !offering) return event.preventDefault();
    }
    if (is === "esc" ? !offering && !(caretAtEnd && canUndo(state, Date.now())) : !offering) return;
    event.preventDefault();
    if (repeat && is !== "tab" && is !== "optright") return;
    if (is === "tab") held.current = true;
    light(is);
    hit(is);
  }

  function onType(value: string) {
    if (swallowing.current) return;
    // A long paste is cut to what the window holds, and the line of help says so.
    const kept = value.split("\n").slice(0, MAX_LINES).join("\n").slice(0, MAX_CHARS);
    setFull(kept !== value);
    // Already full: what is there stays as it is.
    if (kept !== value && (state.text.length >= MAX_CHARS || state.text.split("\n").length >= MAX_LINES)) return;
    const after = type(state, kept, Date.now());
    if (after.last === "through") mark("type");
    if (after.last === "took" || after.last === "fixed") {
      light("tick", PRESS_MS);
      mark("tick");
    }
    setState(after);
  }

  /**
   * On a Swiss or German keyboard the backtick is a dead key: the browser shows it as text being composed and waits for a
   * second key. One press has to do here, so the composing is ended at once (leaving the field and coming back does it).
   */
  function onCompose(data: string) {
    if (data !== "`" || !on || !caretAtEnd || !isOffering(state) || swallowing.current) return;
    swallowing.current = true;
    window.setTimeout(() => {
      const el = field.current;
      el?.blur();
      el?.focus({ preventScroll: true });
      swallowing.current = false;
      setDraft(null);
      light("tick", PRESS_MS);
      hit("tick");
    }, 0);
  }

  function onCap(key: TryKey) {
    light(key, PRESS_MS);
    // A key that was tapped stays under the finger.
    if (!on) begin(!touch);
    if (key === "esc" ? on && (offering || canUndo(state, Date.now())) : !on || offering) hit(key);
    // With a mouse there is a keyboard too: from here on the real keys work.
    if (byPointer.current && !touch) enter();
    byPointer.current = false;
  }

  /** The caps are one stop for the Tab key; the arrow keys move between them. */
  function onCapsKey(event: KeyboardEvent<HTMLDivElement>) {
    const step = { ArrowRight: 1, ArrowDown: 1, ArrowLeft: -1, ArrowUp: -1 }[event.key];
    if (!step) return;
    event.preventDefault();
    const all = Array.from(caps.current?.querySelectorAll("button") ?? []).filter((b) => b.offsetParent);
    const to = all[(all.indexOf(document.activeElement as HTMLButtonElement) + step + all.length) % all.length];
    setCapStop(CAPS.findIndex((c) => c.key === to?.dataset.key));
    to?.focus();
  }

  const fixed = state.fix && offering ? { head: text.slice(0, text.length - state.fix.wrong.length), ...diff(state.fix.wrong, state.fix.right) } : null;
  const cut = state.taken !== null && !composing && !fixed ? state.taken : text.length;
  const lit = on ? down : frame.key;

  return (
    <div ref={root} className={`gd tk${on ? " is-on" : ""}`} role="group" aria-label="Try Tabbit’s keys">
      <p className="sr-only">
        {DESCRIPTION}
        {ready ? " You can try the keys yourself in the message field below." : null}
      </p>
      <div className="gd-shadow">
        <MacWindow
          title="Notes on the launch draft"
          className="gd-win"
          toolbar={
            on ? (
              <span className="gd-send" aria-hidden="true">
                <svg viewBox="0 0 16 16" width="15" height="15" fill="none" stroke="currentColor" strokeWidth="1.4" strokeLinejoin="round">
                  <path d="M2 8.2 14 2.5 10.6 14 8 9.3z" />
                  <path d="M8 9.3 14 2.5" />
                </svg>
              </span>
            ) : (
              <button type="button" className="tk-try" style={ready ? undefined : { visibility: "hidden" }} onClick={enter}>
                Try it<span className="tk-try__more"> yourself</span>
              </button>
            )
          }
        >
          <div className="gd-head" aria-hidden="true">
            <div className="gd-row">
              <span className="gd-k">To:</span>
              <span className="gd-to">Priya Raman</span>
            </div>
          </div>
          <div className="gd-body tk-body">
            {on ? (
              <div className="gd-field tk-ink" aria-hidden="true" key={example}>
                {fixed ? (
                  <>
                    {fixed.head + fixed.pre}
                    <Fix del={fixed.del} ins={fixed.ins} />
                    {fixed.suf}
                  </>
                ) : (
                  <>
                    {text.slice(0, cut)}
                    {cut < text.length ? (
                      <span key={cut} className="tk-taken">
                        {text.slice(cut)}
                      </span>
                    ) : null}
                  </>
                )}
                <span className={`tk-caret${caretAtEnd && !composing ? "" : " is-away"}`}>
                  <Caret blink={focused && !offering} />
                </span>
                {offering ? <BunnyBadge size={16} className="gd-badge" /> : null}
                {offering && state.ghost ? <Ghost key={state.session}>{state.ghost}</Ghost> : null}
                {offering ? <TabChip /> : null}
              </div>
            ) : (
              <GhostLines frame={frame} />
            )}
            {ready ? (
              <textarea
                ref={field}
                className="gd-field tk-field"
                data-end={on && caretAtEnd && !composing ? "" : undefined}
                aria-label="Message to try Tabbit in"
                aria-describedby={`${id}how`}
                inputMode={touch ? "none" : undefined}
                spellCheck={false}
                autoComplete="off"
                autoCorrect="off"
                autoCapitalize="off"
                data-gramm="false"
                data-lpignore="true"
                value={text}
                onPointerDown={() => {
                  byPointer.current = true;
                }}
                onFocus={(event) => {
                  if (swallowing.current) return;
                  setFocused(true);
                  focusedAt.current = byPointer.current ? 0 : Date.now();
                  // A click first finishes where it was made; then the page may move (onClick).
                  if (on || byPointer.current) return;
                  const el = event.currentTarget;
                  el.setSelectionRange(el.value.length, el.value.length);
                  begin();
                }}
                onClick={(event) => {
                  byPointer.current = false;
                  if (on) return;
                  // The first click takes the field over: the caret goes to the end, where the grey words are.
                  const el = event.currentTarget;
                  el.setSelectionRange(el.value.length, el.value.length);
                  setCaretAtEnd(true);
                  begin();
                }}
                onBlur={() => {
                  if (swallowing.current) return;
                  setFocused(false);
                  release();
                }}
                onKeyDown={onKeyDown}
                onKeyUp={release}
                onChange={(event) => {
                  const native = event.nativeEvent as InputEvent;
                  if (native.isComposing) setDraft(event.currentTarget.value);
                  else onType(event.currentTarget.value);
                }}
                onCompositionStart={() => setDraft(state.text)}
                onCompositionUpdate={(event) => onCompose(event.data)}
                onCompositionEnd={(event) => {
                  setDraft(null);
                  onType(event.currentTarget.value);
                }}
                onSelect={(event) => {
                  const { selectionStart, selectionEnd, value } = event.currentTarget;
                  setCaretAtEnd(selectionStart === value.length && selectionEnd === value.length);
                }}
              />
            ) : null}
          </div>
          <div className="tk-foot">
            {on ? (
              <>
                <p className="tk-hint">{full ? "That is all this window holds." : hint(state, used, touch, caretAtEnd)}</p>
                <button type="button" className="tk-next" onClick={next}>
                  Next example
                </button>
              </>
            ) : !ready ? (
              <noscript>
                <p className="tk-hint">Tab takes one word, backtick takes all of it.</p>
              </noscript>
            ) : (
              <p className="tk-hint">
                <span className="tk-if-mouse">Your turn: click the text and press Tab.</span>
                <span className="tk-if-touch">Your turn: tap a key below.</span>
              </p>
            )}
            {ready ? <PauseMotion /> : null}
          </div>
        </MacWindow>
      </div>

      <div ref={caps} className="gd-keys tk-caps" role="toolbar" aria-label="Tabbit’s keys" onKeyDown={onCapsKey}>
        {CAPS.map((c, n) => (
          <button
            key={c.key}
            type="button"
            data-key={c.key}
            className={`tk-cap tk-cap--${c.key}${on && used.has(c.key) ? " is-used" : ""}`}
            tabIndex={n === capStop ? 0 : -1}
            disabled={!ready}
            aria-disabled={on && c.key !== "esc" && !offering ? true : undefined}
            onPointerDown={(event: PointerEvent) => {
              byPointer.current = event.pointerType === "mouse";
            }}
            onMouseDown={(event) => event.preventDefault()}
            onClick={() => onCap(c.key)}
          >
            <span className="tk-cap__keys" aria-hidden="true">
              <Keycap label={c.face} size="lg" wide={c.key === "tab"} pressed={lit === c.key || (c.key === "tab" && lit === "optright")} />
            </span>
            <span className="gd-key__cap">
              <b>{c.name}</b> {c.does}
            </span>
          </button>
        ))}
      </div>
      <p className="tk-note">Scripted for this page. The real app runs a model on your Mac.</p>

      <p id={`${id}how`} className="sr-only">
        {isOffering(state) ? `Suggestion: ${(state.fix ? state.fix.right : state.ghost).trim()} ` : "No suggestion. "}
        Tab takes one word, backtick takes all of it. Press Escape to put the suggestion away; then Tab leaves the field. Shift-Tab always leaves it.
      </p>
      <p role="status" className="sr-only">
        {on ? state.said : ""}
      </p>
    </div>
  );
}
