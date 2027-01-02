/**
 * Stops and restarts everything on the page that moves by itself (WCAG 2.2.2): the demos, the drifting light, the belt, the
 * footer's paint. What the visitor does still moves. Hidden under reduced motion, where nothing plays anyway.
 */
import { setMotionPaused, useMotionPaused } from "../lib/motion";
import "./PauseMotion.css";

export function PauseMotion() {
  const paused = useMotionPaused();
  const label = paused ? "Play animations" : "Pause animations";
  return (
    <button type="button" className="pausemotion" aria-label={label} title={label} onClick={() => setMotionPaused(!paused)}>
      <svg viewBox="0 0 16 16" width="16" height="16" fill="currentColor" aria-hidden="true">
        {paused ? <path d="M5 3.2v9.6a.6.6 0 0 0 .92.5l7.3-4.8a.6.6 0 0 0 0-1L5.92 2.7A.6.6 0 0 0 5 3.2z" /> : <path d="M4 3h2.8v10H4zM9.2 3H12v10H9.2z" />}
      </svg>
    </button>
  );
}
