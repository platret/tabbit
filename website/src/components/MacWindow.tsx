import type { ReactNode } from "react";
import "./MacWindow.css";

/**
 * A macOS window frame drawn in CSS: traffic lights, a centred title, optional toolbar slot, then content.
 * Use it for every UI mockup (Mail compose, Tabbit settings, the model list) so they share one look.
 *   <MacWindow title="New Message">…</MacWindow>
 *   <MacWindow title="Tabbit Settings" tone="dark" sidebar={<nav>…</nav>}>…</MacWindow>
 */
export function MacWindow({
  title,
  toolbar,
  sidebar,
  children,
  tone = "light",
  className = "",
}: {
  title?: ReactNode;
  toolbar?: ReactNode;
  sidebar?: ReactNode;
  children: ReactNode;
  tone?: "light" | "dark";
  className?: string;
}) {
  return (
    <div className={`macwin macwin--${tone} ${className}`}>
      <div className="macwin__bar">
        <span className="macwin__lights" aria-hidden="true">
          <i />
          <i />
          <i />
        </span>
        {title ? <span className="macwin__title">{title}</span> : null}
        {toolbar ? <span className="macwin__tools">{toolbar}</span> : null}
      </div>
      <div className={`macwin__body${sidebar ? " has-sidebar" : ""}`}>
        {sidebar ? <aside className="macwin__side">{sidebar}</aside> : null}
        <div className="macwin__main">{children}</div>
      </div>
    </div>
  );
}
