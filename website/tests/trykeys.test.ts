/**
 * The hero's practice field (src/lib/trykeys.ts): its keys, and that every prepared line is one the app could show.
 * The rules are the app's: Tabbit/Inference/SuggestionPolicy.swift, Tabbit/Engine/ValueFloor.swift, TypoDetector.swift.
 *   node --test tests/trykeys.test.ts     (Node 22.18 or later runs TypeScript as it is; no other tool needed)
 */
import assert from "node:assert/strict";
import { test } from "node:test";
import { EXAMPLES, FOLLOWS, press, SENTENCES, start, throughSentence, type, TYPOS, type TryState } from "../src/lib/trykeys.ts";

const T0 = 1_000_000;
const BODY = "Hi Priya,\n\n";
/** What the mail window shows besides the text: Tabbit may not copy four words in a row from it. */
const ON_SCREEN = "To: Priya Raman Subject: Notes on the launch draft";
const words = (s: string) => s.toLowerCase().replace(/’/g, "'").match(/[\p{L}\p{N}']+/gu) ?? [];
const write = (text: string): TryState => type(start(0), text, T0);

/** Every place where a prepared line can come up: after each letter of it. */
function* everySuggestion(): Generator<{ text: string; ghost: string }> {
  const seen = function* (s: TryState) {
    for (let n = 0; n < 12 && s.ghost; n++) {
      yield { text: s.text, ghost: s.ghost };
      s = press(s, "tick", T0);
    }
  };
  for (let n = 0; n < EXAMPLES.length; n++) {
    const s = start(n);
    yield* seen(s.fix ? press(s, "tab", T0) : s);
  }
  for (const { lead, say } of FOLLOWS)
    for (const line of say) for (let n = 0; n < line.length; n++) yield* seen(write(BODY + lead + line.slice(0, n)));
  for (const line of SENTENCES) for (let n = 1; n < line.length; n++) yield* seen(write(BODY + line.slice(0, n)));
}

test("every suggestion is one the app could show", () => {
  const specifics =
    /\d|\b(mon|tues|wednes|thurs|fri|satur|sun)day\b|\b(january|february|april|june|july|august|september|october|november|december|o'clock)\b|\b(two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|twenty|thirty|fifty)\b|\b(fourth|fifth|sixth|tenth)\b/i;
  const dangling = /\s(the|a|an|to|for|of|and|or|with|by|in|on|at|from|about|is|are|but|so|that|this|if|as|we|your|my|our|not|very)$/i;
  let count = 0;
  for (const { text, ghost } of everySuggestion()) {
    count++;
    const where = JSON.stringify(`${text.slice(-30)}|${ghost}`);
    const n = ghost.trim().split(/\s+/).length;
    const mark = text.trimEnd().slice(-1);
    const startsSentence = /[.!?]/.test(mark) || /\n$/.test(text);
    assert.ok(n <= (startsSentence ? 3 : 4), `too many words: ${where}`);
    assert.ok(ghost.length <= 48, `too long: ${where}`);
    assert.ok(!specifics.test(ghost), `a number, day or month: ${where}`);
    assert.ok(!dangling.test(ghost), `ends on a small word: ${where}`);
    assert.ok(!/[.!?]\s/.test(ghost), `goes past the sentence: ${where}`);
    if (/[\p{L}’]$/u.test(text) && !/^\s/.test(ghost) && n === 1) assert.ok(words(ghost).join("").length >= 3, `too small an ending: ${where}`);
    const all = words(text + ghost);
    const screen = ` ${words(ON_SCREEN).join(" ")} `;
    for (let i = 0; i + 4 <= all.length; i++) assert.ok(!screen.includes(` ${all.slice(i, i + 4).join(" ")} `), `copied from the screen: ${where}`);
  }
  assert.ok(count > 500);
});

test("a typo's fix is close to the word, as the app asks", () => {
  // Optimal string alignment: a swap of two neighbours counts once.
  const distance = (a: string, b: string) => {
    const d = Array.from({ length: a.length + 1 }, (_, i) => [i, ...Array<number>(b.length).fill(0)]);
    for (let j = 0; j <= b.length; j++) d[0][j] = j;
    for (let i = 1; i <= a.length; i++)
      for (let j = 1; j <= b.length; j++) {
        d[i][j] = Math.min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1));
        if (i > 1 && j > 1 && a[i - 1] === b[j - 2] && a[i - 2] === b[j - 1]) d[i][j] = Math.min(d[i][j], d[i - 2][j - 2] + 1);
      }
    return d[a.length][b.length];
  };
  for (const [wrong, right] of Object.entries(TYPOS)) assert.ok(distance(wrong, right) <= (wrong.length <= 4 ? 1 : 2), `${wrong} → ${right}`);
  assert.equal(write(BODY + "I will meet you tomorow").fix, null, "not while the word is being typed");
  assert.deepEqual(write(BODY + "Teh ").fix, { wrong: "Teh ", right: "The " });
  assert.equal(write(BODY + "I met Teh ").fix, null, "a capital inside a sentence is a name");
});

test("Tab, backtick and the arrows take what they take in the app", () => {
  const s = start(0);
  assert.equal(press(s, "tab", T0).ghost, " the draft tonight.");
  assert.equal(press(s, "optright", T0).ghost, " the draft tonight.");
  assert.ok(press(s, "tick", T0).text.endsWith("I’ll send the draft tonight."));
  assert.ok(press(s, "right", T0).text.endsWith("I’ll send the draft tonight."));
  assert.equal(throughSentence(" tonight. Thanks again."), " tonight.");
});

test("Esc takes back a fresh accept, and hides the suggestion otherwise", () => {
  const taken = press(start(0), "tab", T0);
  const undone = press(taken, "esc", T0 + 4000);
  assert.equal(undone.text, EXAMPLES[0]);
  assert.equal(undone.ghost, "");
  const hidden = press(taken, "esc", T0 + 6000);
  assert.equal(hidden.text, taken.text);
  assert.equal(hidden.ghost, "");
  // Not offered again in the same place, but another line may be.
  const back = type(type(hidden, `${hidden.text}x`, T0), hidden.text, T0);
  assert.notEqual(back.ghost, taken.ghost);
});

test("typing the grey letters keeps the suggestion, anything else brings the next one that fits", () => {
  const s = start(0);
  assert.equal(type(s, `${s.text} se`, T0).ghost, "nd the draft tonight.");
  assert.equal(type(s, `${s.text} l`, T0).ghost, "ook at them now.");
  assert.equal(type(s, `${s.text} zz`, T0).ghost, "");
  assert.ok(type(s, `${s.text}\``, T0).text.endsWith("tonight."), "a backtick that comes in as text is the key");
});

test("every mail comes to an end, so Tab always gets out", () => {
  for (let n = 0; n < EXAMPLES.length; n++) {
    let s = start(n);
    let presses = 0;
    while ((s.ghost || s.fix) && presses++ < 40) s = press(s, "tab", T0);
    assert.ok(presses < 20, EXAMPLES[n]);
  }
});
