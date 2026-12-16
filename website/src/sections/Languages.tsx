/**
 * #languages: "Writes in your language." Five writing languages, detected per text field, and the Swiss spelling.
 * A calm list on paper: one sentence per language, typed text in ink and the suggestion in ghost grey, as in the hero.
 * The lines are examples. Each typed part has at least 20 letters (Tabbit's detection threshold,
 * Tabbit/Engine/LanguageDetector.swift) and each suggestion at most 4 words (the default length, Preferences.swift);
 * none invents a name, number or date (release notes 0.3.1).
 * Sources: Tabbit/Engine/WritingLanguage.swift, Tabbit/Engine/SwissSpelling.swift, Settings → General → Languages
 * (GeneralPage.swift), README "Keyboard" (the ISO key) and "Privacy" (never saved).
 */
import type { CSSProperties } from "react";
import { SectionHead } from "../components/SectionHead";
import "./Languages.css";

const EXAMPLES = [
  { name: "English", lang: "en", typed: "Thanks for the quick reply, I'll", ghost: " send it tonight." },
  { name: "German", lang: "de", typed: "Danke für die schnelle Antwort, ich", ghost: " melde mich morgen." },
  { name: "French", lang: "fr", typed: "Merci pour ta réponse rapide, je", ghost: " t'envoie ça ce soir." },
  { name: "Italian", lang: "it", typed: "Grazie per la risposta veloce, ti", ghost: " scrivo domani mattina." },
  { name: "Spanish", lang: "es", typed: "Gracias por la respuesta rápida, te", ghost: " escribo mañana." },
  { name: "German, Swiss spelling", lang: "de-CH", typed: "Vielen Dank für alles und liebe", ghost: " Grüsse" },
];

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
          {EXAMPLES.map((e, i) => (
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
          never saved.
        </p>
      </div>
    </section>
  );
}
