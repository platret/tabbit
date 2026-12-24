/**
 * The Translate result in the rewrite demo (RewriteBelt.tsx): the languages as a small row of buttons, and the sentence
 * in the chosen one. As in the app's panel (Tabbit/Rewrite/RewriteTone.swift, RewriteTranslation): the languages carry
 * their own names, and the language of the selected text, English here, is not offered. All four sentences sit in one
 * grid cell, so changing the language never moves the page.
 */
import "./RewriteTranslate.css";

const LANGUAGES = [
  { code: "de", name: "Deutsch", text: "Hey, ich schaffe es am Donnerstag doch nicht. Geht stattdessen Freitag? Sorry!" },
  { code: "fr", name: "Français", text: "Salut, finalement je ne peux plus jeudi. On peut faire vendredi à la place ? Pardon !" },
  { code: "it", name: "Italiano", text: "Ehi, alla fine giovedì non riesco. Possiamo fare venerdì invece? Scusa!" },
  { code: "es", name: "Español", text: "Hola, al final no puedo el jueves. ¿Podemos quedar el viernes? ¡Perdona!" },
];

/** `language`: the index into LANGUAGES. `onPick` also stops the demo from moving on by itself. */
export function RewriteTranslate({ language, onPick }: { language: number; onPick: (language: number) => void }) {
  return (
    <>
      <div className="rwt__langs" role="group" aria-label="Translate into">
        {LANGUAGES.map((l, i) => (
          <button key={l.code} type="button" lang={l.code} className="rwt__lang" aria-pressed={language === i} onClick={() => onPick(i)}>
            {l.name}
          </button>
        ))}
      </div>
      <div className="rwt__stack">
        {LANGUAGES.map((l, i) => (
          <p key={l.code} lang={l.code} className={`rw__text rwt__text${language === i ? " is-on" : ""}`} aria-hidden={language === i ? undefined : true}>
            {l.text}
          </p>
        ))}
      </div>
    </>
  );
}
