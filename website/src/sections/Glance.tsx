/**
 * #glance: "Tabbit, in twelve lines." Twelve self-contained facts of one line each, for people who skim and for search
 * engines and AI answers that quote them; a link at the end of a row leads to the details. The rows come from src/site/facts.ts, which also writes /llms.txt, so the two
 * never drift apart. The version row is the visible match for the structured data's softwareVersion.
 */
import { SectionHead } from "../components/SectionHead";
import { GLANCE } from "../site/facts";
import "./Glance.css";

export function Glance() {
  return (
    <section id="glance" className="section ground-cream" aria-labelledby="glance-title">
      <div className="wrap">
        <SectionHead id="glance-title" eyebrow="At a glance" title={["Tabbit, in twelve lines."]} />
        <dl className="glance" data-reveal>
          {GLANCE.map((f) => (
            <div key={f.term} className="glance__row">
              <dt className="label">{f.term}</dt>
              <dd>
                <span>{f.line ?? f.text}</span>
                {f.more ? <a href={f.more.href}>{f.more.label}</a> : null}
              </dd>
            </div>
          ))}
        </dl>
      </div>
    </section>
  );
}
