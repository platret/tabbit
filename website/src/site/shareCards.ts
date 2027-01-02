/**
 * The picture a link to each page shows when it is shared (og:image, 1200x630). `npm run share-cards` draws them from
 * this list (scripts/share-cards.mjs) into public/; they are committed, so the build needs no browser. When a page's
 * headline changes, change it here too and draw them again. Nothing on a card may go out of date with a release: no
 * version, no date. A page without a card shares the home page's (/og.png).
 */
import type { PageId } from "./pages";

export type ShareCard = {
  /** Path in public/, and on the site. */
  image: string;
  /** The page's headline: the first part in ink, the rest in ghost grey after the caret. */
  title: [ink: string, ghost: string];
  /** What sits under the headline: a text field with a suggestion, a row of names, or keys with what they do. */
  show: { field: [typed: string, ghost: string] } | { names: string[] } | { keys: [key: string, does: string][] };
  alt: string;
};

export const HOME_CARD: ShareCard = {
  image: "/og.png",
  title: ["Autocomplete for your", "whole Mac."],
  show: { field: ["Thanks for the notes, I’ll", " send the draft tonight."] },
  alt: "Tabbit: autocomplete for your whole Mac. A text field with grey suggested text after the cursor.",
};

const CARDS: Partial<Record<PageId | "start", ShareCard>> = {
  home: HOME_CARD,
  start: {
    image: "/og/start.png",
    title: ["From download to", "your first Tab."],
    show: { names: ["Download", "Two permissions", "Get the model", "Press Tab"] },
    alt: "Tabbit: from download to your first Tab. Download it, turn on two permissions, get the model, press Tab.",
  },
  privacy: {
    image: "/og/privacy.png",
    title: ["What Tabbit reads,", "keeps and sends."],
    show: { field: ["What you type", " never leaves your Mac."] },
    alt: "Tabbit: what Tabbit reads, keeps and sends. What you type never leaves your Mac.",
  },
  apps: {
    image: "/og/apps.png",
    title: ["It works where", "you type."],
    show: { names: ["Mail", "Notes", "Slack", "Teams", "Notion", "VS Code", "Browsers"] },
    alt: "Tabbit: it works where you type. Mail, Notes, Slack, Teams, Notion, VS Code and browsers.",
  },
  models: {
    image: "/og/models.png",
    title: ["Pick a model.", "It runs on your Mac."],
    show: { names: ["Gemma", "Qwen", "Llama", "Apple Intelligence", "Ollama", "LM Studio"] },
    alt: "Tabbit: pick a model, it runs on your Mac. Gemma, Qwen, Llama, Apple Intelligence, Ollama and LM Studio.",
  },
  shortcuts: {
    image: "/og/shortcuts.png",
    title: ["Keys and", "shortcuts."],
    show: {
      keys: [
        ["tab", "next word"],
        ["`", "all of it"],
        ["esc", "undo"],
        ["⌥ `", "rewrite"],
      ],
    },
    alt: "Tabbit: keys and shortcuts. Tab takes the next word, backtick all of it, Esc undoes, Option-backtick rewrites.",
  },
  changelog: {
    image: "/og/changelog.png",
    title: ["What’s new", "in Tabbit."],
    show: { field: ["Every release,", " newest first."] },
    alt: "Tabbit: what's new in Tabbit. Every release, newest first.",
  },
};

export const shareCardFor = (id: PageId): ShareCard => CARDS[id] ?? HOME_CARD;
export const SHARE_CARDS: ShareCard[] = Object.values(CARDS);
