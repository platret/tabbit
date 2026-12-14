import type { ReactNode } from "react";

/**
 * The page's heading pattern: an optional mono eyebrow, a two-tone h2 (claim in ink, the rest in grey,
 * like typed text and its suggestion), and an optional lead. Align "center" for statement sections,
 * "left" for explaining sections.
 *   <SectionHead id="features-title" eyebrow="What it does" title={["Six small habits.", "All of them quiet."]} lead="…" />
 */
export function SectionHead({
  id,
  eyebrow,
  title,
  lead,
  align = "left",
  className = "",
}: {
  id?: string;
  eyebrow?: ReactNode;
  title: [ReactNode, ReactNode?];
  lead?: ReactNode;
  align?: "left" | "center";
  className?: string;
}) {
  const center = align === "center";
  return (
    <header
      className={className}
      style={{ display: "flex", flexDirection: "column", alignItems: center ? "center" : "flex-start", textAlign: center ? "center" : "left", gap: 16 }}
    >
      {eyebrow ? (
        <p className="label" data-reveal>
          {eyebrow}
        </p>
      ) : null}
      <h2 id={id} className="h2" data-reveal style={{ maxWidth: "18ch", ["--d" as string]: 1 }}>
        {title[0]}
        {title[1] ? (
          <>
            {" "}
            <span className="tone-2">{title[1]}</span>
          </>
        ) : null}
      </h2>
      {lead ? (
        <p className="lead" data-reveal style={{ ["--d" as string]: 2, marginTop: 8 }}>
          {lead}
        </p>
      ) : null}
    </header>
  );
}
