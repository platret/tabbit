import { useEffect, useRef, useState } from "react";
import { BREW_CMD } from "../lib/links";
import { CheckGlyph, CopyGlyph } from "./icons";
import "./BrewLine.css";

/** The `$ brew install --cask tabbit` line with a copy button. `note` adds a small tag (e.g. "coming soon"). */
export function BrewLine({ note = "coming soon", tone = "light" }: { note?: string | null; tone?: "light" | "dark" }) {
  const [copied, setCopied] = useState(false);
  const timer = useRef(0);
  useEffect(() => () => window.clearTimeout(timer.current), []);
  const copy = async () => {
    try {
      await navigator.clipboard.writeText(BREW_CMD);
      setCopied(true);
      window.clearTimeout(timer.current);
      timer.current = window.setTimeout(() => setCopied(false), 1600);
    } catch {
      /* clipboard blocked: the command is still selectable text */
    }
  };
  return (
    <div className={`brew brew--${tone}`}>
      <code className="brew__cmd">
        <span className="brew__prompt" aria-hidden="true">
          $
        </span>
        {BREW_CMD}
      </code>
      <button type="button" className="brew__copy" onClick={copy} aria-label={copied ? "Copied" : "Copy the Homebrew command"}>
        {copied ? <CheckGlyph /> : <CopyGlyph />}
      </button>
      {note ? <span className="brew__note">{note}</span> : null}
      <span className="sr-only" aria-live="polite">
        {copied ? "Command copied" : ""}
      </span>
    </div>
  );
}
