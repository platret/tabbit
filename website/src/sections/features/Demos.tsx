/**
 * The six live mini-demos of the features bento. Each is a different motion:
 *   NextWordDemo   a chat composer typing with GhostDemo (a word at a time, then the rest)
 *   TypoDemo       a note: wrong letters struck red, right letters green, the Tab key applies it
 *   MidLineDemo    a caret inside a sentence, the suggestion floating in a bubble under the line
 *   LearnDemo      a name and an acronym become chips the second time they are typed, then get suggested
 *   RoomDemo       a message on screen is read and shapes the grey reply beside it
 *   KeysDemo       Tab, backtick and Option-backtick pressing in turn on one line
 * The suggestions follow the app's own rules; they are listed at the top of components/GhostDemo.tsx.
 * All are decorative (the card wrapper is aria-hidden and carries an sr-only description).
 * Kiln's streaming-chat and code-window loops were the motion reference: one visible change every 1–2 s,
 * a calm hold on the finished state, a short fade, again.
 */
import { Fragment, type ReactNode } from "react";
import { BunnyBadge } from "../../components/Brand";
import { Caret, Fix, Ghost, GhostDemo, TabChip, type Beat } from "../../components/GhostDemo";
import { Keycap } from "../../components/Keycap";
import { script, useSteps } from "./steps";

const cx = (...c: (string | false | null | undefined)[]) => c.filter(Boolean).join(" ");

/* ------------------------------------------------------------------ 1. next word */
const NEXT_SCRIPT: Beat[] = [
  { type: "type", text: "On it, I’ll" },
  { type: "ghost", text: " send you my notes.", hold: 900 },
  { type: "accept", key: "tab", hold: 480 },
  { type: "accept", key: "tab", hold: 520 },
  { type: "accept", key: "tick", hold: 2200 },
  { type: "clear" },
];

export function NextWordDemo() {
  return (
    <div className="fx-panel fx-chat">
      <div className="fx-chat__head">
        <span className="fx-chat__hash">#</span>
        <b>launch-week</b>
      </div>
      <div className="fx-chat__msg">
        <span className="fx-ava">P</span>
        <div>
          <p className="fx-chat__who">
            <b>Priya</b> <span>10:42</span>
          </p>
          <p>Could someone read the release notes before 4?</p>
        </div>
      </div>
      <div className="fx-chat__compose">
        <GhostDemo chrome="none" keys={false} script={NEXT_SCRIPT} description="" className="fx-ghost" />
      </div>
    </div>
  );
}

/* ------------------------------------------------------------------ 2. typo fix */
const TYPO = script({ cur: "", fix: false, ok: "", key: false, fading: false })
  .to({}, 500)
  .type("cur", "Running a bit late, there in ten mintues.")
  .to({ cur: "Running a bit late, there in ten ", fix: true }, 1500)
  .rest()
  .to({ key: true }, 170)
  .to({ key: false, fix: false, ok: "minutes." }, 2100)
  .to({ fading: true }, 420)
  .to({ cur: "", ok: "", fading: false }, 420)
  .end();

export function TypoDemo() {
  const [ref, f] = useSteps(TYPO);
  return (
    <div ref={ref} className="fx-typo">
      <div className="fx-panel fx-note">
        <p className="fx-note__title">Friday</p>
        <p className={cx("fx-line fx-fade", f.fading && "is-fading")}>
          {f.cur}
          {f.fix ? (
            <>
              min
              <Fix del="tu" ins="ut" />
              es.
            </>
          ) : null}
          {f.ok ? <span className="fx-ok">{f.ok}</span> : null}
          <Caret blink={!f.fix} />
          {f.fix ? <TabChip /> : null}
        </p>
      </div>
      <p className="fx-keyhint">
        <Keycap label="tab" size="sm" wide pressed={f.key} />
        <span>applies the fix</span>
      </p>
    </div>
  );
}

/* ------------------------------------------------------------------ 3. mid-line */
const MID = script({ ins: false, bubble: false, key: false, fading: false })
  .to({}, 1100)
  .to({ bubble: true }, 1700)
  .rest()
  .to({ key: true }, 170)
  .to({ key: false, bubble: false, ins: true }, 2100)
  .to({ fading: true }, 420)
  .to({ ins: false, fading: false }, 500)
  .end();

export function MidLineDemo() {
  const [ref, f] = useSteps(MID);
  return (
    <div ref={ref} className="fx-panel fx-doc">
      <p className="fx-doc__muted">Hi all,</p>
      <p className="fx-line fx-mid">
        Could we push the review
        <br />
        to{" "}
        {f.ins ? <span className={cx("fx-ins fx-fade", f.fading && "is-fading")}>tomorrow </span> : null}
        <span className="fx-caretwrap">
          <Caret blink={!f.bubble} />
          <span className={cx("fx-bubble", f.bubble && "is-on", f.key && "is-press")}>
            <BunnyBadge size={15} />
            <span>tomorrow</span>
            <TabChip />
          </span>
        </span>
        so Sam can join?
      </p>
      <p className="fx-doc__muted">Thanks!</p>
    </div>
  );
}

/* ------------------------------------------------------------------ 4. learns your words */
const LEARN = script({ l1: "", l2: "", l3: "", learned: 0, ghost: "", key: false, fading: false })
  .to({}, 500)
  .type("l1", "Okonkwo owns the OKR doc.")
  .hold(450)
  .type("l2", "Pinged Okonkwo")
  .to({ learned: 1 }, 900)
  .type("l2", " about the OKR")
  .to({ learned: 2 }, 900)
  .type("l2", " dates.")
  .hold(350)
  .type("l3", "Thanks, Oko")
  .to({ ghost: "nkwo" }, 1000)
  .to({ key: true }, 170)
  .to({ key: false, l3: "Thanks, Okonkwo", ghost: "" }, 200)
  .type("l3", "!")
  .hold(2200)
  .rest()
  .to({ fading: true }, 420)
  .to({ l1: "", l2: "", l3: "", learned: 0, fading: false }, 500)
  .end();

const WORDS = ["Okonkwo", "OKR"];
function marked(text: string, learned: number): ReactNode {
  return text.split(/(Okonkwo|OKR)/).map((part, n) => {
    const at = WORDS.indexOf(part);
    return at >= 0 && at < learned ? (
      <span key={n} className="fx-known">
        {part}
      </span>
    ) : (
      <Fragment key={n}>{part}</Fragment>
    );
  });
}

export function LearnDemo() {
  const [ref, f] = useSteps(LEARN);
  const at = f.l3 ? 3 : f.l2 ? 2 : 1;
  const line = (n: 1 | 2 | 3, text: string) => (
    <p className="fx-line">
      {marked(text, f.learned)}
      {at === n ? (
        <>
          <Caret blink={!f.ghost} />
          {f.ghost ? (
            <>
              <BunnyBadge size={15} className="fx-badge" />
              <Ghost>{f.ghost}</Ghost>
              <TabChip />
            </>
          ) : null}
        </>
      ) : null}
    </p>
  );
  return (
    <div ref={ref} className="fx-learn">
      <div className="fx-panel fx-learn__field">
        <div className={cx("fx-fade", f.fading && "is-fading")}>
          {line(1, f.l1)}
          {line(2, f.l2)}
          {line(3, f.l3)}
        </div>
      </div>
      <div className="fx-tray">
        <span className="fx-tray__label">Learned</span>
        {WORDS.map((w, n) => (
          <span key={w} className={cx("fx-chip", f.learned > n && "is-on")}>
            {w}
            <small>{n === 0 ? "name" : "acronym"}</small>
          </span>
        ))}
      </div>
    </div>
  );
}

/* ------------------------------------------------------------------ 5. reads the room */
/** Every word but "works" is in the message, so the day and the time are not made up. Tab takes it word by word. */
const ROOM = script({ scan: false, marks: false, reply: "", ghost: "", fading: false })
  .to({}, 700)
  .to({ scan: true }, 1000)
  .to({ scan: false, marks: true }, 500)
  .type("reply", "Yes, ")
  .to({ ghost: "Thursday after 3 works." }, 1700)
  .rest()
  .to({ reply: "Yes, Thursday", ghost: " after 3 works." }, 480)
  .to({ reply: "Yes, Thursday after", ghost: " 3 works." }, 480)
  .to({ reply: "Yes, Thursday after 3", ghost: " works." }, 480)
  .to({ reply: "Yes, Thursday after 3 works.", ghost: "" }, 2100)
  .to({ fading: true }, 420)
  .to({ marks: false, reply: "", fading: false }, 600)
  .end();

export function RoomDemo() {
  const [ref, f] = useSteps(ROOM);
  return (
    <div ref={ref} className="fx-room">
      <div className="fx-panel fx-room__screen">
        <p className="fx-room__label">On screen</p>
        <div className="fx-room__msg">
          <span className="fx-ava fx-ava--b">S</span>
          <p className="fx-bubble-msg">
            Still on for <span className={cx("fx-mark", f.marks && "is-on")}>Thursday</span>? I land at 2, so any time{" "}
            <span className={cx("fx-mark", f.marks && "is-on")}>after 3</span> is good.
          </p>
        </div>
        <span className={cx("fx-scan", f.scan && "is-on")} />
      </div>
      <span className="fx-room__arrow" aria-hidden="true">
        <svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round">
          <path d="M5 12h13M13 6.5 18.5 12 13 17.5" />
        </svg>
      </span>
      <div className="fx-panel fx-room__reply">
        <p className="fx-room__label">Your reply</p>
        <p className={cx("fx-line fx-fade", f.fading && "is-fading")}>
          {f.reply}
          <Caret blink={!f.ghost} />
          {f.ghost ? (
            <>
              <BunnyBadge size={15} className="fx-badge" />
              <Ghost>{f.ghost}</Ghost>
              <TabChip />
            </>
          ) : null}
        </p>
      </div>
    </div>
  );
}

/* ------------------------------------------------------------------ 6. three keys */
const START = { typed: "Running late, please", ghost: " start without me." };
const KEYS = script({ ...START, sel: false, tone: false, key: "" as "" | "tab" | "tick" | "opt", row: -1, fading: false })
  .to({}, 1200)
  .to({ key: "tab", row: 0 }, 170)
  .to({ key: "", typed: "Running late, please start", ghost: " without me." }, 1100)
  .to({ key: "tick", row: 1 }, 170)
  .to({ key: "", typed: "Running late, please start without me.", ghost: "" }, 1100)
  .to({ sel: true }, 650)
  .to({ key: "opt", row: 2 }, 200)
  .to({ key: "", sel: false, tone: true, typed: "Sorry, I’m running a little late! Please start without me." }, 2400)
  .rest()
  .to({ fading: true }, 420)
  .to({ ...START, tone: false, row: -1, fading: false }, 500)
  .end();

export function KeysDemo() {
  const [ref, f] = useSteps(KEYS);
  const rows: { keys: ReactNode; label: string }[] = [
    { keys: <Keycap label="tab" size="lg" wide pressed={f.key === "tab"} />, label: "One word" },
    { keys: <Keycap label="`" size="lg" pressed={f.key === "tick"} />, label: "The rest" },
    {
      keys: (
        <>
          <Keycap label="⌥" size="lg" pressed={f.key === "opt"} />
          <Keycap label="`" size="lg" pressed={f.key === "opt"} />
        </>
      ),
      label: "Rewrite",
    },
  ];
  return (
    <div ref={ref} className="fx-keys">
      <div className="fx-panel fx-keys__field">
        <p className={cx("fx-line fx-fade", f.fading && "is-fading")}>
          <span className={cx("fx-sel", f.sel && "is-on")}>{f.typed}</span>
          {f.ghost ? (
            <>
              <Caret blink={false} />
              <Ghost>{f.ghost}</Ghost>
            </>
          ) : (
            <Caret blink={!f.tone} />
          )}
        </p>
        <span className={cx("fx-tone", f.tone && !f.fading && "is-on")}>Friendly</span>
      </div>
      <ul className="fx-keys__rows">
        {rows.map((r, n) => (
          <li key={r.label} className={cx("fx-keyrow", f.row === n && "is-on")}>
            <span className="fx-keyrow__keys">{r.keys}</span>
            <span className="fx-keyrow__label">{r.label}</span>
          </li>
        ))}
      </ul>
    </div>
  );
}
