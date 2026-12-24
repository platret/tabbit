/**
 * The practice field in the hero, without any UI: what is in the field, what is suggested, and what each key does.
 * Everything here is scripted. The keys follow the app:
 *   - Tabbit/Engine/KeyPolicy.swift: Tab takes a word, backtick all of it, → up to the sentence end and ⌥→ a word (both
 *     only at the end of a line). Esc takes back the last accept while it is fresh, otherwise it hides the suggestion.
 *   - Tabbit/Engine/SuggestionProgress.swift: typing the grey letters keeps the suggestion, anything else drops it.
 *   - Tabbit/Engine/SuggestionRejections.swift: what was hidden or taken back is not offered again in the same place.
 * What may be suggested is cut to the app's own size by `fit` (Tabbit/Inference/SuggestionPolicy.swift, ValueFloor.swift);
 * tests/trykeys.test.ts checks every prepared line against those rules.
 *
 * One thing is kept simpler than the app, so that Esc always frees the Tab key: a typo fix that was taken back is not
 * shown a second time.
 */

export type TryKey = "tab" | "tick" | "right" | "optright" | "esc";
type Fix = { wrong: string; right: string };
type Undo = { inserted: string; restored: string; offered: string; session: number };

export type TryState = {
  text: string;
  /** The grey words after the caret. */
  ghost: string;
  /** The last word is a typo: both sides include the space or mark that ended it. */
  fix: Fix | null;
  /** Where the words that were just taken begin. */
  taken: number | null;
  /** What happened last; picks the line of help under the field. */
  last: "start" | "took" | "fixed" | "through" | "undone" | "hidden" | "typed";
  /** What a screen reader hears. */
  said: string;
  session: number;
  undo: Undo[];
  undoUntil: number;
  turnedDown: { spot: string; offered: string }[];
  leftAlone: string[];
};

/** UndoHistory, `undoLifetime`: how long after an accept Esc still takes it back. */
const UNDO_MS = 5000;

/* ------------------------------------------------------------------ the prepared lines */

/** The half-written mails, in the order they come. Each one shows something else. */
export const EXAMPLES = [
  "Hi Priya,\n\nThanks for the notes, I’ll", // whole words
  "Hi Pr", // the rest of a half-typed word
  "Hi Priya,\n\nSee you at the meeitng.", // a typo
  "Hi Priya,\n\nI’m looking forw", // the rest of a word, and more
];

/** After `lead`, one of these. The first that fits wins; a letter typed instead picks another one. */
export const FOLLOWS: { lead: string; say: string[] }[] = [
  {
    lead: "I’ll",
    say: [
      " send the draft tonight.",
      " look at them now.",
      " read them tonight.",
      " get back to you.",
      " be in touch soon.",
      " fix the typos first.",
      " add the missing part.",
      " check with the team.",
      " take another look.",
      " write it up today.",
      " keep you posted.",
      " make the changes now.",
      " have it ready soon.",
      " call you later.",
      " do it right away.",
      " update the draft today.",
      " let you know soon.",
    ],
  },
  { lead: "draft tonight.", say: [" Let me know"] },
  { lead: "Let me know", say: [" if anything is unclear.", " what you think."] },
  { lead: "Hi Pr", say: ["iya,"] },
  { lead: "Hi Priya,", say: [" thanks for the notes!"] },
  { lead: "Hi", say: [" Priya,"] },
  { lead: "thanks for the notes!", say: [" I’ll read them"] },
  { lead: "the meeting.", say: [" Thanks for everything."] },
  { lead: "could you", say: [" take another look?"] },
  { lead: "thanks for", say: [" the quick reply!"] },
  { lead: "thank you", say: [" for the quick reply!"] },
];

/** Started anywhere, at the start of a sentence or after a comma, these are finished. */
export const SENTENCES = [
  "Are you free this week?",
  "Best regards,",
  "Could you take another look?",
  "Do you have a minute?",
  "Everything looks good so far.",
  "Fine by me.",
  "Great, thank you!",
  "Have a good evening.",
  "I’m looking forward to the meeting.",
  "I think this reads much better.",
  "I have a small question.",
  "Just a quick note.",
  "Kind regards,",
  "Let me know if anything is unclear.",
  "Maybe we can talk about it.",
  "No rush at all.",
  "Of course, happy to help.",
  "Please take your time.",
  "Quick question about the draft.",
  "See you at the meeting.",
  "Sorry for the late reply.",
  "Thanks for the notes.",
  "The draft looks good.",
  "Until then, all the best.",
  "Very happy with the draft.",
  "What do you think?",
  "We can talk about it later.",
  "You are welcome.",
];

export const TYPOS: Record<string, string> = {
  meeitng: "meeting",
  meetign: "meeting",
  recieve: "receive",
  tommorow: "tomorrow",
  tomorow: "tomorrow",
  definately: "definitely",
  seperate: "separate",
  freind: "friend",
  becuase: "because",
  adress: "address",
  untill: "until",
  reveiw: "review",
  beleive: "believe",
  tongiht: "tonight",
  quesiton: "question",
  thansk: "thanks",
  thnaks: "thanks",
  recieved: "received",
  agian: "again",
  wich: "which",
  waht: "what",
  taht: "that",
  tihs: "this",
  jsut: "just",
  teh: "the",
  hte: "the",
  yuo: "you",
  adn: "and",
};

/* ------------------------------------------------------------------ the app's rules */

/** SuggestionPolicy.danglingEnglish and moreDanglingEnglish: a suggestion that was cut does not end on one of these. */
const DANGLING = new Set(
  ("the a an to for of and or with by in on at from about into than we your my our is are next but so that this if as because " +
    "not each every its their very were per via until unless whether although").split(" "),
);
const SENTENCE_END = /[.!?…]$/;
const letters = (s: string) => s.replace(/[^\p{L}\p{N}]/gu, "").length;
const isWordChar = (s: string) => /[\p{L}\p{N}’']$/u.test(s);
/** Straight and curly quotes count as the same, and so do capitals (TextRules.folded). */
const fold = (s: string) => s.replace(/[‘’]/g, "'").toLowerCase();

/** The piece one press of Tab takes: the space before the word, the word, the marks on it (WordChunker.nextChunk). */
export const nextChunk = (s: string) => /^\s*\S+/.exec(s)?.[0] ?? s;
/** Up to and including the first sentence end (WordChunker.throughSentenceEnd). */
export const throughSentence = (s: string) => /^[\s\S]*?[.!?…]+["'”’)»]*(?=\s|$)/.exec(s)?.[0] ?? s;

/** Cuts a prepared line to what the app would show after `text`, or to nothing. */
export function fit(text: string, line: string): string {
  const mid = isWordChar(text) && !/^\s/.test(line);
  const mark = text.trimEnd().slice(-1);
  const startsSentence = !isWordChar(text) && (/\n\s*$/.test(text) || !mark || SENTENCE_END.test(mark));
  const onlyWord = isWordChar(text) && text.trim().split(/\s+/).length < 2;
  if (onlyWord && !mid) return "";
  const cap = onlyWord ? 1 : startsSentence ? 3 : 4;

  const words: string[] = [];
  let rest = line;
  let cut = false;
  while (rest.trim()) {
    const word = nextChunk(rest);
    if (words.length === cap || words.join("").length + word.length > 48) {
      cut = true;
      break;
    }
    words.push(word);
    rest = rest.slice(word.length);
    if (SENTENCE_END.test(word)) break;
  }
  while (cut && words.length > (mid ? 1 : 0) && DANGLING.has(words[words.length - 1].trim().toLowerCase())) words.pop();
  // ValueFloor: an ending for the word being typed brings three letters, or the next word with it.
  if (mid && words.length === 1 && letters(words[0]) < 3) return "";
  return words.join("");
}

/** SuggestionProgress.continues: the grey text goes on through what was typed. A capital for a small letter does not. */
function continues(ghost: string, typed: string): boolean {
  if (!typed || typed.length > ghost.length) return false;
  for (let i = 0; i < typed.length; i++) {
    const shown = fold(ghost[i]);
    if (fold(typed[i]) !== shown) return false;
    if (/\p{Lu}/u.test(typed[i]) && !/\p{Lu}/u.test(ghost[i])) return false;
  }
  return true;
}

/** How much of `line` the text already ends with, given that `lead` comes first. -1: the lead is not there. */
function reached(text: string, lead: string, line: string): number {
  const have = fold(text);
  const whole = fold(lead + line);
  for (let n = whole.length; n >= lead.length; n--) {
    const part = whole.slice(0, n);
    if (part && have.endsWith(part) && !isWordChar(have.slice(0, have.length - part.length))) return n - lead.length;
  }
  return -1;
}

const TYPO_AT_END = /(?:^|[\s("“‘])(\p{L}{3,})([.,!?;:]? ?)$/u;

function findFix(text: string, leftAlone: string[]): Fix | null {
  const m = TYPO_AT_END.exec(text);
  if (!m || !m[2]) return null;
  const [, word, end] = m;
  const right = TYPOS[word.toLowerCase()];
  if (!right || leftAlone.includes(word.toLowerCase()) || /\p{Lu}/u.test(word.slice(1))) return null;
  const capital = /\p{Lu}/u.test(word[0]);
  // A capital in the middle of a sentence is a name to the app, and names are never corrected.
  const before = text.slice(0, text.length - word.length - end.length);
  if (capital && before.trim() && !/\n\s*$/.test(before) && !SENTENCE_END.test(before.trimEnd())) return null;
  return { wrong: word + end, right: (capital ? right[0].toUpperCase() + right.slice(1) : right) + end };
}

function findGhost(text: string, turnedDown: TryState["turnedDown"]): string {
  const spot = fold(text);
  const allowed = (line: string) => {
    const ghost = fit(text, line);
    if (!letters(ghost)) return "";
    return turnedDown.some((t) => t.spot === spot && fold(ghost).startsWith(t.offered)) ? "" : ghost;
  };
  // The longest lead that is there wins; under it, the line that agrees with the most of what was typed.
  let best = "";
  let score = -1;
  for (const { lead, say } of FOLLOWS) {
    for (const line of say) {
      const at = reached(text, lead, line);
      if (at < 0 || at === line.length || lead.length + at <= score) continue;
      const ghost = allowed(line.slice(at));
      if (ghost) [best, score] = [ghost, lead.length + at];
    }
  }
  if (best) return best;
  // The sentence so far, then what comes after its last comma.
  const sentence = /[^.!?…\n]*$/.exec(text)?.[0].trimStart() ?? "";
  const clause = /[^,;:]*$/.exec(sentence)?.[0].trimStart() ?? "";
  for (const start of sentence === clause ? [sentence] : [sentence, clause]) {
    if (!start) continue;
    for (const line of SENTENCES) {
      if (line.length <= start.length || !fold(line).startsWith(fold(start))) continue;
      const ghost = allowed(line.slice(start.length));
      if (ghost) return ghost;
    }
  }
  return "";
}

/* ------------------------------------------------------------------ the field */

const withSuggestion = (s: TryState, said: string): TryState => {
  const fix = findFix(s.text, s.leftAlone);
  const ghost = fix ? "" : findGhost(s.text, s.turnedDown);
  const offer = fix ? `Typo. Suggestion: ${fix.right.trim()}` : ghost ? `Suggestion: ${ghost.trim()}` : "";
  return { ...s, fix, ghost, session: s.session + 1, said: [said, offer].filter(Boolean).join(" ") };
};

export function start(example = 0): TryState {
  return withSuggestion(
    {
      text: EXAMPLES[example % EXAMPLES.length],
      ghost: "",
      fix: null,
      taken: null,
      last: "start",
      said: "",
      session: 0,
      undo: [],
      undoUntil: 0,
      turnedDown: [],
      leftAlone: [],
    },
    "",
  );
}

export const isOffering = (s: TryState) => Boolean(s.ghost || s.fix);
export const canUndo = (s: TryState, now: number) => s.undo.length > 0 && now < s.undoUntil;

/** One of the app's keys. Returns the same state when the key has nothing to do. */
export function press(s: TryState, key: TryKey, now: number): TryState {
  if (key === "esc") return escape(s, now);
  if (!isOffering(s)) return s;
  // A new suggestion starts a new history: Esc walks back through one suggestion at most.
  const undo = s.undo.filter((u) => u.session === s.session);
  if (s.fix) {
    const { wrong, right } = s.fix;
    const head = s.text.slice(0, s.text.length - wrong.length);
    undo.push({ inserted: right, restored: wrong, offered: "", session: s.session });
    return withSuggestion(
      { ...s, text: head + right, taken: head.length, last: "fixed", undo, undoUntil: now + UNDO_MS },
      `${right.trim()}`,
    );
  }
  const chunk = key === "tick" ? s.ghost : key === "right" ? throughSentence(s.ghost) : nextChunk(s.ghost);
  undo.push({ inserted: chunk, restored: "", offered: s.ghost, session: s.session });
  const next: TryState = {
    ...s,
    text: s.text + chunk,
    ghost: s.ghost.slice(chunk.length),
    taken: s.text.length,
    last: "took",
    undo,
    undoUntil: now + UNDO_MS,
  };
  return next.ghost ? { ...next, said: `${chunk.trim()}. Still suggested: ${next.ghost.trim()}` } : withSuggestion(next, chunk.trim());
}

function escape(s: TryState, now: number): TryState {
  if (canUndo(s, now)) {
    const undo = s.undo.slice();
    const u = undo.pop()!;
    const text = s.text.slice(0, s.text.length - u.inserted.length) + u.restored;
    return {
      ...s,
      text,
      ghost: "",
      fix: null,
      taken: null,
      last: "undone",
      undo,
      undoUntil: now + UNDO_MS,
      turnedDown: u.offered ? [...s.turnedDown, { spot: fold(text), offered: fold(u.offered) }] : s.turnedDown,
      leftAlone: u.restored ? [...s.leftAlone, wordOf(u.restored)] : s.leftAlone,
      said: `Taken back: ${u.inserted.trim()}`,
    };
  }
  if (!isOffering(s)) return s;
  return {
    ...s,
    ghost: "",
    fix: null,
    taken: null,
    last: "hidden",
    undo: [],
    turnedDown: s.ghost ? [...s.turnedDown, { spot: fold(s.text), offered: fold(s.ghost) }] : s.turnedDown,
    leftAlone: s.fix ? [...s.leftAlone, wordOf(s.fix.wrong)] : s.leftAlone,
    said: "Suggestion hidden. Tab moves on.",
  };
}
const wordOf = (typo: string) => typo.replace(/[^\p{L}]/gu, "").toLowerCase();

/** The field holds `value` now, whatever the visitor did to it. */
export function type(s: TryState, value: string, now: number): TryState {
  if (value === s.text) return s;
  const added = value.startsWith(s.text) ? value.slice(s.text.length) : "";
  // A backtick that arrives as text (a dead key, a phone's keyboard) is still the key.
  if (added === "`" && isOffering(s)) return press(s, "tick", now);
  // One press too many, right after everything was taken: not a letter anyone meant.
  if (added === "`" && (s.last === "took" || s.last === "fixed")) return s;
  if (s.ghost && continues(s.ghost, added)) {
    const next: TryState = { ...s, text: value, ghost: s.ghost.slice(added.length), taken: null, last: "through", undo: [] };
    return next.ghost ? next : withSuggestion(next, "");
  }
  return withSuggestion({ ...s, text: value, taken: null, last: "typed", undo: [] }, "");
}
