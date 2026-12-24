/**
 * The home page's JSON-LD: WebSite (so search engines use "Tabbit" as the site name on this subdomain),
 * SoftwareApplication and Person. Rules:
 * - No aggregateRating, review, interactionStatistic, download counts or awards, ever. Google's software-app rich
 *   result needs a rating or review, so Tabbit is not eligible for it; the markup is here for a clean entity, not stars.
 *   So the Rich Results Test and Search Console's "Software apps" report will flag "Either aggregateRating or review
 *   should be specified". That is expected: never "fix" it with a rating or review, Tabbit has none to show
 *   (https://developers.google.com/search/docs/appearance/structured-data/software-app, checked 2026-12-16).
 * - No FAQPage markup.
 * - Every featureList line is said in visible text on the home page (Glance, FAQ, Languages, Privacy, RewriteBelt).
 * - The Person @id is the one alexplatret.com publishes, so both sites describe the same person.
 */
import { DOWNLOAD_URL, GITHUB_URL, LICENSE_URL, PRODUCT_HUNT_URL, X_URL } from "../lib/links";
import { VERSION } from "./facts";

const SITE: string = __SITE_ORIGIN__;
const PERSON_ID = "https://alexplatret.com/#person";

export function homeStructuredData() {
  return {
    "@context": "https://schema.org",
    "@graph": [
      {
        "@type": "WebSite",
        "@id": `${SITE}/#website`,
        url: `${SITE}/`,
        name: "Tabbit",
        alternateName: "Tabbit autocomplete",
        inLanguage: "en",
        publisher: { "@id": PERSON_ID },
      },
      {
        "@type": "SoftwareApplication",
        "@id": `${SITE}/#app`,
        name: "Tabbit",
        alternateName: "Tabbit autocomplete",
        description:
          "Free, open-source AI autocomplete for Mac. Shows the next words in grey at the text cursor in nearly any app. The AI model runs on the Mac.",
        url: `${SITE}/`,
        applicationCategory: "UtilitiesApplication",
        operatingSystem: "macOS 14 or later",
        softwareRequirements: "Mac with Apple silicon (M1 or later)",
        softwareVersion: VERSION,
        downloadUrl: DOWNLOAD_URL,
        releaseNotes: `${SITE}/changelog/`,
        license: LICENSE_URL,
        isAccessibleForFree: true,
        offers: { "@type": "Offer", price: "0", priceCurrency: "USD" },
        image: `${SITE}/og.png`,
        featureList: [
          "AI suggestions in grey at the text cursor in nearly any Mac app",
          "Tab accepts the next word, backtick the whole suggestion, Esc undoes",
          "Option-backtick rewrites selected text in a chosen tone, or translates it into English, German, French, Italian or Spanish",
          "Runs on the Mac: llama.cpp with Gemma, Qwen or Llama, Apple Intelligence, Ollama or LM Studio",
          "Writes in English, German, French, Italian and Spanish, with optional Swiss spelling",
          "Learns your words and phrases; offers your About me details when a form asks for them; text shortcuts; a writing style per app",
          "Off per app or website; password fields, and fields it recognises as one-time-code or card-number fields, are never read",
        ],
        author: { "@id": PERSON_ID },
        sameAs: [GITHUB_URL, PRODUCT_HUNT_URL],
      },
      {
        "@type": "Person",
        "@id": PERSON_ID,
        name: "Alex Platret",
        url: "https://alexplatret.com/",
        sameAs: ["https://github.com/platret", X_URL, "https://ch.linkedin.com/in/alex-platret-087b2b351"],
      },
    ],
  };
}
