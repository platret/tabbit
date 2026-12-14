import type { ReactNode } from "react";
import "./Keycap.css";

/**
 * A physical keycap. Cream face, 10px radius, two-layer key shadow. `pressed` sinks it 3px and fills it orange.
 *   <Keycap label="tab" size="lg" pressed={key === "tab"} />
 *   <Keycap label="`" /> <Keycap label="⌥" />
 */
export function Keycap({
  label,
  size = "md",
  pressed = false,
  wide = false,
  className = "",
  ariaLabel,
}: {
  label: ReactNode;
  size?: "sm" | "md" | "lg";
  pressed?: boolean;
  wide?: boolean;
  className?: string;
  ariaLabel?: string;
}) {
  return (
    <kbd
      className={`keycap keycap--${size}${wide ? " keycap--wide" : ""}${pressed ? " is-pressed" : ""} ${className}`}
      aria-label={ariaLabel}
    >
      <span className="keycap__face">{label}</span>
    </kbd>
  );
}
