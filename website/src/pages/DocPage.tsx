/**
 * The layout for the site's text pages (privacy, models, keys and shortcuts, what's new, the 404): one narrow column on
 * cream, an optional mono eyebrow, the page's only h1, a lead, then plain prose, lists and tables (DocPage.css).
 * No reveal animation: a reference page should be readable the moment it opens.
 */
import type { ReactNode } from "react";
import "./DocPage.css";

export function DocPage({ label, title, lead, children }: { label?: string; title: ReactNode; lead: ReactNode; children?: ReactNode }) {
  return (
    <article className="section ground-cream doc" aria-labelledby="doc-title">
      <div className="wrap wrap-text">
        <header className="doc__head">
          {label ? <p className="label">{label}</p> : null}
          <h1 id="doc-title" className="h2 doc__title">
            {title}
          </h1>
          <p className="lead">{lead}</p>
        </header>
        {children ? <div className="doc__body">{children}</div> : null}
      </div>
    </article>
  );
}

/** A table that scrolls sideways on its own on narrow screens, instead of the page. */
export function DocTable({ head, rows, caption }: { head: string[]; rows: ReactNode[][]; caption?: string }) {
  return (
    <div className="doc__table">
      <table>
        {caption ? <caption className="sr-only">{caption}</caption> : null}
        <thead>
          <tr>
            {head.map((h) => (
              <th key={h} scope="col">
                {h}
              </th>
            ))}
          </tr>
        </thead>
        <tbody>
          {rows.map((r, i) => (
            <tr key={i}>
              {r.map((c, j) =>
                j === 0 ? (
                  <th key={j} scope="row">
                    {c}
                  </th>
                ) : (
                  <td key={j}>{c}</td>
                ),
              )}
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}
