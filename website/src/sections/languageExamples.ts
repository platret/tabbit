/**
 * One sentence per writing language, for #languages on the home page and the 0.3.0 entry of the changelog.
 * The lines are examples. Each typed part has at least 20 letters (Tabbit's detection threshold,
 * Tabbit/Engine/LanguageDetector.swift) and each suggestion at most 4 words (the default length, Preferences.swift);
 * none invents a name, number or date (release notes 0.3.1).
 */
export const LANGUAGE_EXAMPLES = [
  { name: "English", lang: "en", typed: "Thanks for the quick reply, I'll", ghost: " send it tonight." },
  { name: "German", lang: "de", typed: "Danke für die schnelle Antwort, ich", ghost: " melde mich morgen." },
  { name: "French", lang: "fr", typed: "Merci pour ta réponse rapide, je", ghost: " t'envoie ça ce soir." },
  { name: "Italian", lang: "it", typed: "Grazie per la risposta veloce, ti", ghost: " scrivo domani mattina." },
  { name: "Spanish", lang: "es", typed: "Gracias por la respuesta rápida, te", ghost: " escribo mañana." },
  { name: "German, Swiss spelling", lang: "de-CH", typed: "Vielen Dank für alles und liebe", ghost: " Grüsse" },
];
