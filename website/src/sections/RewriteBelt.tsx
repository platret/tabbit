/**
 * Section 4, "Say it another way": the ⌥` tone rewrite. Adapted from Construct `kiln` (section 4,
 * "one belt drawn twice through a mark"): one moving belt drawn twice, clipped at the centre seam,
 * plain on one side and processed on the other, with the brand mark sitting on the seam. Made ours: the belt
 * carries a sentence; left of the bunny it is the selected original, right of it the rewrite in the active tone.
 * Tone pills are real toggle buttons; the active one advances every 2.5 s until the visitor picks one.
 * The pills are the app's own, in its order (RewriteTone.swift): seven tones, then Translate (RewriteTranslate.tsx), and
 * last your own words.
 * Every rewrite is in the server render (stacked in one grid cell), so nothing waits on JavaScript.
 */
import { useEffect, useState } from "react";
import type { CSSProperties } from "react";
import { AppIcon } from "../components/Brand";
import { Keycap } from "../components/Keycap";
import { SectionHead } from "../components/SectionHead";
import { useInView, useMotionPaused, useReducedMotion } from "../lib/motion";
import { RewriteTranslate } from "./RewriteTranslate";
import "./RewriteBelt.css";

/** Also the selected text in the 0.4.0 picture on /changelog/. */
export const ORIGINAL = "hey cant make it thursday anymore, can we do friday instead? sorry";

/** `text` is missing on Translate: its sentences, one per language, are in RewriteTranslate.tsx. */
const TONES: { label: string; note?: string; text?: string }[] = [
  { label: "Professional", text: "Unfortunately I can no longer make Thursday. Would Friday work for you instead? Apologies for the change." },
  { label: "Casual", text: "Hey, Thursday's not happening for me anymore. Friday instead? Sorry!" },
  { label: "Friendly", text: "Hi! So sorry, Thursday won't work for me after all. Could we do Friday instead?" },
  { label: "Shorter", text: "Can't do Thursday anymore. Friday instead? Sorry." },
  {
    label: "Longer",
    text: "Hi, I'm sorry, but something came up and I can't make it on Thursday anymore. Would Friday work for you instead? I'm happy to fit around your day.",
  },
  { label: "Fix grammar", text: "Hey, can't make it Thursday anymore. Can we do Friday instead? Sorry." },
  { label: "Simplify", text: "I can't come on Thursday now. Can we meet on Friday?" },
  { label: "Translate" },
  { label: "Custom", note: "end on a thank-you", text: "Hey, I can't make Thursday anymore. Could we do Friday instead? Thanks for being flexible." },
];

const STEP_MS = 2500;

export function RewriteBelt() {
  const [{ tone, prev }, setState] = useState({ tone: 0, prev: -1 });
  const [language, setLanguage] = useState(0);
  const [auto, setAuto] = useState(true);
  const [hold, setHold] = useState(false);
  const [ref, inView] = useInView<HTMLDivElement>();
  const reduced = useReducedMotion();
  const paused = useMotionPaused();
  const running = auto && inView && !reduced && !paused && !hold;

  useEffect(() => {
    if (!running) return;
    const t = window.setTimeout(() => setState((s) => ({ tone: (s.tone + 1) % TONES.length, prev: s.tone })), STEP_MS);
    return () => window.clearTimeout(t);
  }, [running, tone]);

  const pick = (i: number) => {
    setAuto(false);
    setState((s) => (s.tone === i ? s : { tone: i, prev: s.tone }));
  };

  return (
    <section id="rewrite" className="section ground-cream" aria-labelledby="rewrite-title">
      <div className="wrap">
        <SectionHead
          id="rewrite-title"
          title={["Say it another way."]}
          lead={
            <>
              Select text anywhere, press{" "}
              <span className="rw__keys">
                <Keycap label="⌥" size="sm" ariaLabel="Option" />
                <Keycap label="`" size="sm" ariaLabel="backtick" />
              </span>{" "}
              and pick a tone, or translate it into English, German, French, Italian or Spanish. The same model on your Mac does it, so the draft stays
              with you.
            </>
          }
        />

        <div
          ref={ref}
          className={`rw${reduced ? " is-still" : ""}`}
          data-reveal
          style={{ "--d": 3 } as CSSProperties}
          onPointerEnter={() => setHold(true)}
          onPointerLeave={() => setHold(false)}
          onFocus={() => setHold(true)}
          onBlur={(e) => {
            if (!e.currentTarget.contains(e.relatedTarget as Node | null)) setHold(false);
          }}
        >
          <div className="rw__tones" role="group" aria-label="Tone, or Translate">
            <span className="label rw__tones-label" aria-hidden="true">
              Rewrite
            </span>
            {TONES.map((t, i) => (
              <button key={t.label} type="button" className="rw__pill" aria-pressed={tone === i} onClick={() => pick(i)}>
                {t.label}
                {tone === i && running ? <span className="rw__bar" key={tone} aria-hidden="true" /> : null}
              </button>
            ))}
          </div>

          <figure className="rw__stage">
            <figcaption className="sr-only">
              Example rewrite. The selected sentence is on the left, and the rewrite in the chosen tone, or the translation, is on the right.
            </figcaption>

            <div className="rw__belt" aria-hidden="true">
              <div className="rw__track rw__track--plain">
                <i className="rw__run" />
              </div>
              <div className="rw__track rw__track--read">
                <i className="rw__run" />
              </div>
            </div>

            <div className="rw__field rw__field--in">
              <p className="label">Selected text</p>
              <p className="rw__text">
                <mark className="rw__sel">{ORIGINAL}</mark>
              </p>
            </div>

            <div className="rw__seam" aria-hidden="true">
              <span className="rw__ring" key={tone} />
              <AppIcon size={60} />
            </div>

            <div className="rw__field rw__field--out" aria-live={auto ? "off" : "polite"}>
              <div className="rw__stack">
                {TONES.map((t, i) => (
                  <div key={t.label} className={`rw__out${i === tone ? " is-on" : i === prev ? " is-out" : ""}`} inert={i !== tone}>
                    <p className="label rw__tone">
                      {t.label}
                      {t.note ? <span className="rw__note"> · “{t.note}”</span> : null}
                    </p>
                    {t.text ? (
                      <p className="rw__text">{t.text}</p>
                    ) : (
                      <RewriteTranslate
                        language={language}
                        onPick={(l) => {
                          setAuto(false);
                          setLanguage(l);
                        }}
                      />
                    )}
                  </div>
                ))}
              </div>
            </div>
          </figure>
        </div>
      </div>
    </section>
  );
}
