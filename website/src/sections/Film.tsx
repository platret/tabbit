/**
 * #film: the 35-second launch film, after the features bento on the same paper ground. Nothing loads until the
 * visitor asks: the section shows a still (public/video/tabbit-35s-poster.jpg, ~50 KB) with a play button, and only
 * a click swaps in the <video> (public/video/tabbit-35s.mp4, H.264 + AAC, ~3.7 MB, faststart). It starts muted with
 * the native controls showing, so sound is always the visitor's choice. The film has no spoken words: every line
 * it says is on screen, so it needs no captions.
 */
import { useState } from "react";
import type { CSSProperties } from "react";
import { SectionHead } from "../components/SectionHead";
import "./Film.css";

const SRC = "/video/tabbit-35s.mp4";
const POSTER = "/video/tabbit-35s-poster.jpg";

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
        </p>
      </div>
    </section>
  );
}
