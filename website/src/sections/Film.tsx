/**
 * #film: the 35-second launch film, after the features bento on the same paper ground. Nothing loads until the
 * visitor asks: the section shows a still (public/video/tabbit-35s-still.jpg, ~50 KB) with a play button, and only
 * a click swaps in the <video> (public/video/tabbit-35s.mp4, H.264 + AAC, ~3.7 MB, faststart). It starts muted with
 * the native controls showing, so sound is always the visitor's choice. The film has no spoken words: every line
 * it says is on screen, so it needs no captions; those lines are also under "What the film says", as text.
 * The film is from before 0.3.1, when a suggestion could be longer: it starts with five grey words, and the default is
 * now four for what the model suggests (Preferences.swift); a phrase the app has learned can run to six
 * (CompletionEngine.swift). The still is the film's own frame at 16.7 s, after the first Tab, with four words left.
 * It has a name of its own, as /video/ is cached for a day: a new still under an old name would show up late.
 */
import { useState } from "react";
import type { CSSProperties } from "react";
import { SectionHead } from "../components/SectionHead";
import "./Film.css";

const SRC = "/video/tabbit-35s.mp4";
const POSTER = "/video/tabbit-35s-still.jpg";

export function Film() {
  const [playing, setPlaying] = useState(false);

  return (
    <section id="film" className="section ground-paper film" aria-labelledby="film-title">
      <div className="wrap">
        <SectionHead
          id="film-title"
          align="center"
          eyebrow="Watch"
          title={["Tabbit in 35 seconds.", "Grey text, Tab, done."]}
        />

        <div className="film__frame" data-reveal style={{ "--d": 2 } as CSSProperties}>
          {playing ? (
            <video
              ref={(el) => el?.focus({ preventScroll: true })}
              className="film__video"
              src={SRC}
              poster={POSTER}
              controls
              autoPlay
              muted
              playsInline
              preload="auto"
              aria-label="Tabbit launch film, 35 seconds"
            />
          ) : (
            <button type="button" className="film__start" onClick={() => setPlaying(true)} aria-label="Play the 35-second Tabbit film">
              <img className="film__poster" src={POSTER} alt="" width={1600} height={900} loading="lazy" decoding="async" />
              <span className="film__play" aria-hidden="true">
                <svg viewBox="0 0 24 24" width="28" height="28">
                  <path d="M8 5.5v13a1 1 0 0 0 1.5.86l10.5-6.5a1 1 0 0 0 0-1.72L9.5 4.64A1 1 0 0 0 8 5.5Z" />
                </svg>
              </span>
            </button>
          )}
        </div>
        <p className="film__note" data-reveal style={{ "--d": 3 } as CSSProperties}>
          0:35 · Starts with the sound off.
          <span>Made for the launch, with a suggestion of five words. Today the model suggests up to four, unless you allow more in Settings.</span>
        </p>
        {/* Every line the film puts on screen, as text (checked against marketing/launch-video/video.json, scenes 0-8,
            and frames of public/video/tabbit-35s.mp4). A native disclosure: in the server HTML, opens without JS. */}
        <details className="film__script">
          <summary>What the film says</summary>
          <div className="film__script-body">
            <p>You type the same words all day. Emails. Replies. Messages. Again. There&rsquo;s a faster way.</p>
            <p>Meet Tabbit. Autocomplete for your whole Mac.</p>
            <p>
              Press Tab. Take the word. In a Mail draft, after &ldquo;Thanks for the notes, I&rsquo;ll&rdquo;, Tabbit suggests &ldquo;send the revised
              draft tonight.&rdquo; in grey, and each press of Tab takes one word.
            </p>
            <p>Mail. Notes. Slack. Every app.</p>
            <p>The AI runs on your Mac. What you type never leaves it.</p>
            <p>Free forever: no trial, no limits. Open source: MIT on GitHub. No account: nothing to sign up.</p>
            <p>Download now. Free for Mac. tabbit.alexplatret.com</p>
          </div>
        </details>
      </div>
    </section>
  );
}
