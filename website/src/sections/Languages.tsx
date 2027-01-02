/**
 * #languages: "Writes in your language." Five writing languages, detected per text field, and the Swiss spelling.
 * A calm list on paper: one sentence per language, typed text in ink and the suggestion in ghost grey, as in the hero.
 * The sentences and the rules they follow are in languageExamples.ts.
 * Sources: Tabbit/Engine/WritingLanguage.swift, Tabbit/Engine/SwissSpelling.swift, Settings → General → Languages
 * (GeneralPage.swift), Tabbit/Core/AppTexts.swift (the app's own language), README "Keyboard" (the ISO key) and "Privacy" (never saved).
 */
import type { CSSProperties } from "react";
import { SectionHead } from "../components/SectionHead";
import { LANGUAGE_EXAMPLES } from "./languageExamples";
import "./Languages.css";

export function Languages() {
  return (
    <section id="languages" className="section ground-paper" aria-labelledby="languages-title">
      <div className="wrap">
        <SectionHead
          id="languages-title"
          eyebrow="Five languages"
          title={["Writes in your language."]}
          lead="After the first few words in a text field, Tabbit knows whether you are writing English, German, French, Italian or Spanish, and suggests in the same language. There is nothing to switch."
        />
        <p className="label lang__label" data-reveal>
          Examples
        </p>
        <ul className="lang" role="list">
          {LANGUAGE_EXAMPLES.map((e, i) => (
            <li key={e.name} className="lang__row" data-reveal style={{ "--d": i } as CSSProperties}>
              <span className="label lang__name">{e.name}</span>
              <span className="lang__line" lang={e.lang}>
                {e.typed}
                <i className="ghost-caret" aria-hidden="true" />
                <span className="sr-only"> Suggestion:</span>
                <span className="lang__ghost">{e.ghost}</span>
              </span>
            </li>
          ))}
        </ul>
        <p className="lang__note" data-reveal>
          Swiss spelling (ss instead of ß) is on by default on Macs set to Switzerland, and you can switch it in Settings → General. On Swiss German and
          other ISO keyboards, the key that takes the whole suggestion is &lt; next to the left Shift key. The language is worked out on your Mac and
          never saved. Tabbit’s own menus and settings come in the same five languages: English is the default, and you pick another in Settings → General.
        </p>
      </div>
    </section>
  );
}
