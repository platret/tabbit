/**
 * The short, checkable facts about Tabbit. One source for the "At a glance" block on the home page (sections/Glance.tsx)
 * and for /llms.txt (site/llms.ts), so the two never drift apart. `text` is the whole fact, for llms.txt; `line` is the
 * same fact in one line, for the page, where the questions above and the pages it links to tell the rest. Every line has
 * to be true in the shipping app:
 *   What it is   README "Every app"; Tabbit/App/TabbitApp.swift (a Dock app with a menu bar icon) and Preferences.showInDock
 *                (on by default, Settings → General; LaunchBehavior.swift overrides Info.plist's LSUIElement at launch)
 *   Price        LICENSE, README "Free forever" and FAQ
 *   Needs        project.yml (deploymentTarget macOS 14, arm64), README "Permissions"
 *   AI           Tabbit/Inference/ModelCatalog.swift, README "Models" and "Ollama and LM Studio"
 *   Offline      README "Models" and "Privacy"
 *   Your text    README "Privacy", Tabbit/Input/SecureFieldDetector.swift (secure text fields for certain; one-time-code and
 *                card fields by keywords, so "recognises")
 *   Keys         Tabbit/Core/Preferences.swift (tab, grave, escape, acceptWithArrowKeys), README "Keyboard"
 *   Languages    Tabbit/Engine/WritingLanguage.swift, Tabbit/Engine/SwissSpelling.swift
 *   Also         README "Everything else Tabbit does" (About me among them), Tabbit/Stats/DayStats.swift (time saved)
 *   Install      README "Install" and "Models"; APP_SIZE and the model sizes below
 *   Version      packaging/homebrew-tap/Casks/tabbit.rb (read by vite.config.ts)
 */
export const VERSION: string = __TABBIT_VERSION__;

/** Tabbit.dmg, rounded: 14,150,915 bytes for 0.4.2 (content-length of DOWNLOAD_URL, 2026-12-24). Check it again when a
 *  release changes the size by a megabyte or more. */
export const APP_SIZE = "14 MB";
/** The recommended and the smallest model with their downloads, as on /models/ (Tabbit/Inference/ModelCatalog.swift). */
export const MODEL_SIZE = { name: "Gemma 4 E2B", size: "3.1 GB" } as const;
export const SMALLEST_MODEL = { name: "Gemma 3 1B", size: "0.8 GB" } as const;

/** The name of the release feed (site/feed.ts), as a feed reader shows it. */
export const FEED_TITLE = "Tabbit releases";

/** `line` is left out where the whole fact already fits one line; `more` is the page with the details. */
export type Fact = { term: string; text: string; line?: string; more?: { label: string; href: string } };

export const GLANCE: Fact[] = [
  {
    term: "What it is",
    text: "A free, open-source AI autocomplete for Mac. The next words appear in grey at your text cursor in nearly any app. It has a menu bar icon, and a Dock icon you can turn off.",
    line: "Free, open-source AI autocomplete for Mac: the next words in grey at your cursor, in nearly any app.",
  },
  { term: "Price", text: "Free. MIT license. No paid tier, no trial, no word limit, no account." },
  {
    term: "Needs",
    text: "A Mac with Apple silicon (M1 or later) and macOS 14 Sonoma or later. Two macOS permissions: Accessibility and Input Monitoring.",
    line: "A Mac with Apple silicon (M1 or later) and macOS 14 Sonoma or later.",
  },
  {
    term: "Where the AI runs",
    text: "On your Mac. Gemma 4 E2B through llama.cpp by default, other Gemma, Qwen and Llama models, Apple Intelligence on macOS 26, or a model you run in Ollama or LM Studio on the same Mac.",
    line: "On your Mac: Gemma, Qwen or Llama, Apple Intelligence, Ollama or LM Studio.",
    more: { label: "Models", href: "/models/" },
  },
  {
    term: "Offline",
    text: "Works offline once the model is downloaded. Tabbit goes online only to download a model and to check for updates.",
    line: "Yes, once the model is downloaded. It goes online for models and updates only.",
  },
  {
    term: "Your text",
    text: "Never leaves your Mac. No account, no analytics, no telemetry. Password fields are never read, nor fields Tabbit recognises as one-time-code or card-number fields.",
    line: "Never leaves your Mac. No account, no analytics, no telemetry.",
    more: { label: "Privacy", href: "/privacy/" },
  },
  {
    term: "Keys",
    text: "Tab takes the next word, backtick takes the whole suggestion, Esc undoes, Option-backtick rewrites or translates the selected text. At the end of a line, → takes the rest of the sentence and Option-→ takes one word.",
    line: "Tab takes a word, backtick takes it all, Esc undoes, Option-backtick rewrites or translates.",
    more: { label: "All keys", href: "/shortcuts/" },
  },
  {
    term: "Languages",
    text: "English, German, French, Italian and Spanish, detected per text field. Optional Swiss spelling (ss instead of ß).",
    line: "English, German, French, Italian and Spanish, detected per text field.",
  },
  {
    term: "Also",
    text: "Learns your words and phrases. Offers your email, phone, address and work details when a form asks for them (About me). Text shortcuts. A writing style per app. An off switch per app or website. Statistics with time saved. Actions for Shortcuts, Spotlight and Siri.",
    line: "Learns your words, offers your own details in forms, text shortcuts, a writing style per app.",
  },
  {
    term: "Install",
    text: `Signed and notarised DMG (${APP_SIZE}), or Homebrew. On first launch it offers to download the recommended model, ${MODEL_SIZE.size}; the smallest in its settings is ${SMALLEST_MODEL.size}. Updates itself.`,
    line: "Signed and notarised DMG, or Homebrew. Updates itself.",
    more: { label: "Every step", href: "/start/" },
  },
  { term: "Latest version", text: VERSION, more: { label: "What's new", href: "/changelog/" } },
  { term: "Made by", text: "Alex Platret, an independent developer. The code is on GitHub." },
];
