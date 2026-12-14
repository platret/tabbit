/**
 * Tabbit brand marks, drawn from Design/logo/concepts/geometric (icon.svg, symbol.svg, badge.svg).
 * - <BunnyMark/>  the bunny symbol in currentColor (one-colour uses, on any ground)
 * - <AppIcon/>    the full app icon: white bunny on the carrot squircle
 * - <BunnyBadge/> the orange bunny silhouette the app shows beside ghost text
 * - <Wordmark/>   icon + "Tabbit" lockup used in the nav and footer
 */
import { useId } from "react";

const SYMBOL_D =
  "M180.79 123.25 A75 75 0 1 1 43.25 164.65 L43.25 44.65 A21 21 0 0 1 85.25 44.65 L85.25 82.16 A10.5 10.5 0 0 0 98.51 92.29 A75 75 0 0 1 129.18 90.45 A10.5 10.5 0 0 0 139.81 85.31 L173.56 26.84 A21 21 0 0 1 209.94 47.84 L180.07 99.58 A22.5 22.5 0 0 0 180.79 123.25 Z M108.12 152.28 A8.62 8.62 0 0 1 125.38 152.28 L125.38 168.03 A8.62 8.62 0 0 1 108.12 168.03 Z M146.38 152.28 A8.62 8.62 0 0 1 163.62 152.28 L163.62 168.03 A8.62 8.62 0 0 1 146.38 168.03 Z";
const ICON_BODY_D =
  "M340.5 100 H683.5 C861.47 100 924 162.53 924 340.5 V683.5 C924 861.47 861.47 924 683.5 924 H340.5 C162.53 924 100 861.47 100 683.5 V340.5 C100 162.53 162.53 100 340.5 100 Z";
const ICON_BUNNY_D =
  "M636.82 508.77 A177.34 177.34 0 1 1 311.61 606.66 L311.61 322.92 A49.65 49.65 0 0 1 410.92 322.92 L410.92 411.62 A24.83 24.83 0 0 0 442.28 435.58 A177.34 177.34 0 0 1 514.8 431.22 A24.83 24.83 0 0 0 539.92 419.07 L619.74 280.82 A49.65 49.65 0 0 1 705.74 330.48 L635.11 452.81 A53.2 53.2 0 0 0 636.82 508.77 Z M465.01 577.4 A20.39 20.39 0 0 1 505.8 577.4 L505.8 614.64 A20.39 20.39 0 0 1 465.01 614.64 Z M555.45 577.4 A20.39 20.39 0 0 1 596.24 577.4 L596.24 614.64 A20.39 20.39 0 0 1 555.45 614.64 Z";
const BADGE_D =
  "M191.68 119.76 A86.37 86.37 0 1 1 32.13 165.63 L32.13 44.72 A28.5 28.5 0 0 1 89.14 44.72 L89.14 68.7 A12.09 12.09 0 0 0 103.35 80.6 A86.37 86.37 0 0 1 127.01 79.68 A12.09 12.09 0 0 0 138.67 73.7 L170.68 18.25 A28.5 28.5 0 0 1 220.05 46.75 L191.26 96.61 A22.45 22.45 0 0 0 191.68 119.76 Z M103.82 151.81 A11.23 11.23 0 0 1 126.27 151.81 L126.27 172.54 A11.23 11.23 0 0 1 103.82 172.54 Z M150.46 151.81 A11.23 11.23 0 0 1 172.91 151.81 L172.91 172.54 A11.23 11.23 0 0 1 150.46 172.54 Z";

type MarkProps = { size?: number | string; className?: string; title?: string };

export function BunnyMark({ size = 24, className, title }: MarkProps) {
  return (
    <svg viewBox="0 0 256 256" width={size} height={size} className={className} role={title ? "img" : undefined} aria-hidden={title ? undefined : true}>
      {title ? <title>{title}</title> : null}
      <path fill="currentColor" fillRule="evenodd" d={SYMBOL_D} />
    </svg>
  );
}

export function AppIcon({ size = 40, className, title }: MarkProps) {
  const id = useId();
  return (
    <svg viewBox="100 100 824 824" width={size} height={size} className={className} role={title ? "img" : undefined} aria-hidden={title ? undefined : true}>
      {title ? <title>{title}</title> : null}
      <defs>
        <linearGradient id={id} x1="0" y1="100" x2="0" y2="924" gradientUnits="userSpaceOnUse">
          <stop offset="0" stopColor="#FF7A30" />
          <stop offset="1" stopColor="#EC5A12" />
        </linearGradient>
      </defs>
      <path fill={`url(#${id})`} d={ICON_BODY_D} />
      <path fill="#fff" fillRule="evenodd" d={ICON_BUNNY_D} />
    </svg>
  );
}

/** The orange bunny silhouette the app draws beside its ghost text (see the app's overlay). */
export function BunnyBadge({ size = 18, className, title }: MarkProps) {
  return (
    <svg viewBox="0 0 256 256" width={size} height={size} className={className} role={title ? "img" : undefined} aria-hidden={title ? undefined : true}>
      {title ? <title>{title}</title> : null}
      <path fill="var(--orange, #EC5A12)" fillRule="evenodd" d={BADGE_D} />
    </svg>
  );
}

export function Wordmark({ size = 30, className }: { size?: number; className?: string }) {
  return (
    <span className={className} style={{ display: "inline-flex", alignItems: "center", gap: Math.round(size * 0.32) }}>
      <AppIcon size={size} />
      <span style={{ fontWeight: 700, letterSpacing: "-0.03em", fontSize: Math.round(size * 0.68) }}>Tabbit</span>
    </span>
  );
}
