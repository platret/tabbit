# Tabbit implementation guide

Tabbit is a menu bar app (LSUIElement) for macOS 14+ on Apple silicon. It watches typing with a CGEventTap,
reads the focused field through the Accessibility API, asks a local model (llama.cpp or Apple Intelligence)
for the next words and draws them as grey ghost text in a transparent overlay panel at the caret.
Tab accepts one word, the whole-line key (keycode 50: ` on US keyboards, < on Swiss German) accepts everything,
→ and ⌥→ accept the rest of the sentence or one word at the end of a line, the undo key (Esc) takes the last accept
back, ⌥` rewrites or translates the selection. Never hard-code key glyphs in UI: draw them with
`KeyComboFormatter.capLabels`.

## Build

```bash
brew install xcodegen
make build    # xcodegen + xcodebuild into build/DerivedData
make test
make run
```

The Xcode project is generated from `project.yml`. Sources are picked up by folder, so adding a file needs no project edit.

## Modules

| Folder | Owns | Key types |
|---|---|---|
| `Core/` | Shared types and interfaces (stable) | `FieldSnapshot`, `Suggestion`, `KeyStroke`, `CompletionRequest`, protocols in `Services.swift`, `Preferences`, `UserName`, `Brand` |
| `App/` | Entry point and wiring | `TabbitApp`, `AppDelegate`, `AppServices` (composition root) |
| `Input/` | Event tap, Accessibility reading, text insertion, permissions | `EventTapKeyMonitor`, `AXFocusReader`, `AXTextInserter`, `PermissionsCenter` |
| `Overlay/` | Ghost text, mascot badge, Tab chip, mid-line bubble, typo diff | `OverlayController` |
| `Inference/` | llama.cpp + Apple Intelligence backends, prompts, model catalog and downloads | `LlamaBackend`, `AppleIntelligenceBackend`, `InferenceService`, `ModelStore` |
| `Engine/` | The suggestion loop: debounce, gating, streaming, accept/reject, typos, vocabulary, phrases, toggles | `CompletionEngine` |
| `Context/` | Window title, web page text (AX), on-screen text (ScreenCaptureKit + Vision), recently copied text (opt-in) | `ContextService`, `ClipboardContext` |
| `Rewrite/` | ⌥` rewrite panel: the user's presets (`Preferences.rewritePresets`; the seven tones and Translate until changed), Translate (the four languages the selection is not in, by `LanguageDetection.detect(selection:)`; the last one used first), a custom instruction; `RewriteOutputCleaner` strips preambles, notes and quotes (a stricter mode for translations) | `RewriteController`, `RewriteSession`, `RewritePrompts`, `RewriteTranslation`, `RewritePreset` (with `RewritePresetRules`, `RewritePresetKeys`, `RewritePresetEditing`) |
| `Stats/` | Counts-only statistics and the Statistics page | `StatsStore` (also `StatsUndoRecording`), `StatisticsPage`, `TodayStatsCard` |
| `Intents/` | Shortcuts actions (App Intents, run in-process): pause/resume/toggle, pause for N minutes, per-app on/off, rewrite text, translate text (`TranslateTextIntent`), today's stats, open settings | `TabbitShortcuts` (`AppShortcutsProvider`), `IntentServices` (the one adapter to app state). Every intent runs on the main actor and changes state only through `Preferences` + `AppServices.settingsChanged()` |
| `UI/Mascot/` | The living bunny: logo rig, moods, gestures, eye styles, menu bar frames; live bunnies stop drawing off screen | `TabbitMarkRig`, `BunnyView`, `BunnyMood`, `BunnyAnimator`, `BunnyRenderer`, `BunnyStyle`, `WindowVisibilityReader`, `MascotClap`, `MenuBarClapAnimator` |
| `UI/Onboarding/` | First-run flow with the talking bunny and the key playground | `OnboardingView`, `OnboardingModel`, `PlaygroundScript`, `OnboardingKeyBridge`, `DownloadEstimate` |
| `UI/` (rest) | Settings window, menu bar menu, shared components | `SettingsRootView`, `MenuBarMenu` |

## Keys

| Key | Default | Where | Notes |
|---|---|---|---|
| Accept word | Tab | `Preferences.acceptWordKey`, event tap | Swallowed only while a suggestion shows |
| Accept all | keycode 50 | `Preferences.acceptAllKey`, event tap | ` (US) / < (Swiss German) |
| Undo | Esc | `Preferences.undoKey`, event tap, `Engine/UndoHistory` | Only while an undo is pending: the history is non-empty and under 5 s old; any other key, click, scroll, app switch, change of window or settings/hotkey change clears it. Otherwise Esc passes through untouched. Before deleting, the field is re-read (same pid, not secure, text before the caret still ends with the accepted text); synthetic Deletes use a private event source so held modifiers never leak in; quick repeats are chained and cancelled when the user types. Each press reverts one accepted chunk. A completion is not shown again and stays turned down at that spot (`SuggestionRejections`), so a Tab right after does what Tab does; a typo fix or text shortcut shows again. Undone words are subtracted from stats (`StatsUndoRecording`). `CompletionEngine.onUndo` → `MascotClap.oops()` makes every bunny, the menu bar icon included, wince |
| Rewrite | ⌥` | KeyboardShortcuts `.rewriteSelection` | `RewriteController.interceptTrigger` lets the onboarding playground take it while its window is key |
| Preset shortcuts | none | KeyboardShortcuts, one name per preset (`RewritePreset.ID.shortcutName`) | Rewrite the selection without the panel. See Headless rewrites. Esc is swallowed only while such a rewrite runs |
| Accept sentence | → | `Preferences.acceptWithArrowKeys`, event tap (`KeyIntent.acceptSentence`) | Fixed key. Swallowed only while a suggestion shows and the caret is at the end of its line (`FieldSnapshot.isKnownToBeAtLineEnd`, the overlay's own rule, and the field re-read since the user last typed); takes through the next sentence end (`WordChunker.throughSentenceEnd`) or the rest. An About me detail goes whole, a typo fix or text shortcut as with Tab. Mid-line, with nothing shown, or with ⇧/⌘/⌃ held it passes through |
| Accept word at line end | ⌥→ | `Preferences.acceptWithArrowKeys`, event tap (`KeyIntent.acceptWordAtLineEnd`) | Fixed key. Same as Tab, under the same conditions as → |
| Numbered lists | 1 to 9, or ⌃1 to ⌃9 | `Preferences.showWordChoices` and `showSynonyms`, event tap (`KeyIntent.choice`) | Fixed keys. A plain number goes by the character it types, so the keypad and ⇧ with a digit on French layouts work; ⌃ goes by position on the top row. Swallowed only while that number is listed. See Word choices |

The first four are configurable in Settings › Keyboard (reset restores these defaults). The arrows have one switch
there, Accept with arrow keys (on by default). An accept or undo key remapped to an arrow keeps that meaning: the arrow
accepts are matched after them. Arrow accepts go through the same path as Tab and backtick (undo, stats, learning).

The macOS screenshot shortcuts leave the suggestion and both numbered lists on screen, so they can be photographed.

## Word choices

After a second without typing at a suggestion from the model (`Timing.choicePause`), a list under it shows up to five
next words (`ChoicesList`). The number takes one. The first is always the suggestion's own next word, so 1 does what Tab
does; another one replaces the suggestion, goes through the same accept path and asks for the next suggestion.

Where the model was not sure enough to suggest anything, a pause (`Timing.bareChoicePause`) shows the list on its
own, but only when the words on it are likely enough together (`CompletionEngine.bareChoicesChance`), and never mid-line
or at a sentence start. Tab keeps its normal meaning there. Esc closes the list and stops it in that field.

- `WordChoiceSearch` follows the likeliest tokens until a word is complete, so words of several tokens are ranked
  fairly. It compares words only with each other, never with a fixed confidence, so it does not depend on the model.
- `LlamaBackend.wordChoices` runs it on the suggestion's own prompt, which is still cached. Any key cancels it. Apple
  Intelligence, Ollama and LM Studio list nothing: `CompletionBackend.wordChoices` is empty by default.
- `CompletionEngine.choiceRequest` keeps that prompt's request in memory while the suggestion is up, and no longer.
- Plain digits stay safe to type. The list only comes once the user has stopped typing for a second. A number pressed
  within 0.25 s of the list appearing was meant as text, so it types. So does one after a held letter, which picks one
  of macOS's accents, and one typed with an input method or while VoiceOver is on, which does not read the list out. A
  number that is not listed types as always. There is no list right after a digit, nor where the model thinks a number
  may come next ("The train leaves at", `WordChoiceSearch.numberChance`). That is a guess: with both Gemma 4 E2B files
  it still missed some places.
- ⌃ with the number takes a word too. ⌥ does not, because ⌥ with a digit types a character on many layouts (# and [ on
  Swiss German). "Switch to Desktop 1" and so on in System Settings use the ⌃ keys where the user turned them on.

## Closed windows

A window can close without a key or a click. So while a suggestion, a typo fix or a list shows, `FieldWatch` looks at
the field every half second and takes it away after two looks in a row that find nothing. Every key starts the half
second again, so nothing is looked at while the user types. After a slow look the next one waits 20 times as long as it
took. Nothing is looked at during a screenshot, whose windows can take the focus. For suggestions it is the quick read
of `FocusReading.glance()`; for synonyms the word has to be selected still.

## Synonyms

A word or short phrase that stays selected for a moment gets the same kind of list under it, with up to five words and
the same keys (`SynonymController`, `Preferences.showSynonyms`). `Synonyms` builds a prompt of examples in the
sentence's language that the suggestion model continues, so no second model is loaded. The field is read again before
the word is swapped.
In German, with Gemma 4 E2B Base only, each word is then tried in the sentence (`SynonymFit`). An adjective before a noun
gets the ending of the selected one if that reads better, and a word that makes the sentence much less likely is left out.
This removes most wrong endings and genders, but words with a slightly different meaning still get through.
The undo key brings the original word back as long as nothing else was pressed or clicked since the swap.

## Mascot

The logo is a rig, not a redesign: `Design/logo/final/work/clap/gen_clap.py` (reusing the logo's own generator
`r2/tb2.py`) emits the badge and menu bar outlines without eyes over a grid of ear poses (forward ear 36°…15°, stem
ear +2°…−8°) into `TabbitMarkRig+Data.swift`; rest pose = the shipped `badge.svg` / `menubar.svg` (tested). Eyes are
drawn separately so they can blink, look, squint (> <), smile (^ ^) and sleep (– –).

- `BunnyView(mood:size:style:motion:cue:)`: moods `idle`, `happy(gaze)`, `excited`, `curious(gaze)`, `thinking`
  (eyes up, one squinted, ear sway), `munching` (eyes on the download bar, twitch + chew every 2.5 s), `sleepy`,
  `oops`, `hello`; springs between held poses, one-shot `BunnyGesture`s on top. Gaze moves the eyes up to 30 % of the
  eye spacing so moods read at the onboarding's 95 pt corner size (check the mood sheet's small row). Motion
  `.lively` (60 fps, breathing, blinks, twitches) for onboarding; `.calm` (sleeps between blinks, wakes for claps)
  for always-on places like the overlay badge (`ClappingMascot`); `.still` and Reduce Motion draw the mood's
  signature pose.
- Styles: `.standing` (orange, eyes painted white) wherever the bunny stands free on a window or field (onboarding,
  settings, rewrite panel, overlay), so it never turns hollow-eyed in dark mode; cut-out eyes (`.orange`, `.white`)
  only on its own orange tile; `.template` for the menu bar.
- Live bunnies stop drawing when their window is off screen (`WindowVisibilityReader`: occlusion, order out,
  minimise, close); claps and cues are skipped while hidden. The overlay swaps its badge for a still pose on
  `hide()`, and the Settings and onboarding windows tear their content down on close.
- `MascotClap.shared.clap()` (accept) and `.oops()` (undo) reach every live bunny; the menu bar icon claps, winces and
  sleeps while suggestions are off or paused (`AppServices.start` → `MenuBarClapAnimator.follow(preferences)`, which
  registers exactly one observation at a time; the timed-pause timer only re-applies the state).
- `BunnyRenderer.image/pngData` render any pose for stills and reviews.

## Onboarding

`OnboardingWindowController` (720×520, window identifier `WindowID.onboarding`) hosts `OnboardingView`. One
`BunnyView` (`.standing` style) lives for the whole flow and springs between spots per step (`OnboardingStage`); its
speech bubble hugs its text (at most 440 pt in the corner steps) and types each line out. One orange action per
screen. Steps:

- Hello: the bubble demonstrates the product (a sentence types itself, its ending waits as ghost text, is accepted
  with a clap, then "Want to see how?"); eyes follow the pointer; one privacy footnote.
- You (`OnboardingStep.name`): an ear perks up (`twitch`), the bunny looks at the field (`curious`) and asks "What
  should I call you?" / "So I can say hi, and finish your sign-offs.". One field, lined up with the bubble's text,
  focused and pre-filled with a guess from the Mac account's full name (`UserName.suggestion(fromFullName:)`),
  selected so typing replaces it (select-all only goes to the onboarding window). The bunny smiles when a name
  appears in the field and flicks an ear when it is emptied. Continue or Return stores `Preferences.userName`; the
  field settles into plain text with an orange check, Skip steps aside, the bunny waves (`hello`, no clap: that stays
  tied to taking a suggestion) and says "Nice to meet you, <first name>!" (announced to VoiceOver), and the step moves
  on after 2.1 s (4 s with VoiceOver). A greeting that wraps pushes the field down a line. Continue is disabled and
  Return does nothing on a blank field; clearing a name saved earlier (onboarding run again) forgets it. Skip moves on
  without changing anything. Later steps use the first name where it reads well (permissions "Both on. Thanks,
  <name>!", the practice suggestion signs off "… by Friday. Best, <name>" when the line still fits the field,
  measured, and the message goes to Jo instead of Sam when you are Sam; "You’re all set, <name>.").
- Permissions: two tiles; each whole tile (switch included) is the button that opens System Settings. Only the first
  ungranted tile is orange; the switches turn green live and the bunny hops on each grant.
- Brain: recommended model (Download is the one orange action; the footer is "Skip for now" until a brain is
  installed, downloading or Apple Intelligence is picked), size and time left while downloading (`DownloadEstimate`),
  the bunny `munching`. Vendor badges are monochrome here.
- Make it yours (`OnboardingStep.personalize`): the Permissions layout with two switch tiles, "Learn names and
  acronyms" (`Preferences.learnVocabulary`) and "Learn my phrases" (`Preferences.learnPhrases`), each with a small
  typed-plus-ghost example, and one line under them: everything stays on this Mac and can be seen and deleted in
  Settings. Each switch writes its preference at once. The phrases switch is turned on only the first time someone
  who never finished the tour reaches the step (people who set Tabbit up before phrases existed keep it off, even
  when they reopen the tour). The bunny is pleased while a switch is on and curious with both off.
- Practice, then Done: the bunny hops (`excited`) on arrival, then holds `happy(.upRight)` looking at its menu bar
  icon; the keys sit in a fixed 88 pt column.

Practice is a scripted playground (`PlaygroundScript`, unit-tested): five lessons (one word, the rest, undo, typo,
tone) with deterministic ghost text, using the user's real bindings. Bubbles give context; the key appears once, as a
glowing keycap in the hint row (never as a bare glyph in prose). After a win the hint row turns into one orange
"Next: …" button (Return), and lessons also auto-advance. Undo marks the span Esc would take back and praises the
take-back (a 0.5 s wince, then happy); as in the app, nothing is offered in its place; the typo shows a dotted orange underline with the fix waiting as a ghost chip;
the rewrite key again (or a click on the sentence) tries another tone. Keys come from a local `NSEvent` monitor
limited to the onboarding window; the global rewrite hotkey arrives through `OnboardingKeyBridge`. The real engine
never suggests in Tabbit's own windows, so the two never fight. Every animation (key presses, lesson changes, the
wiggle, auto-advance) is skipped under Reduce Motion.

Review renders: `TEST_RUNNER_TABBIT_ONBOARDING_RENDER=/folder xcodebuild … test -only-testing:TabbitTests/OnboardingRenderTests`
writes every step (light and dark, each lesson with the earlier ones ticked, plus each lesson's success state) and
the mood sheet (full size, onboarding corner size, on the tile, menu bar) as PNGs (`TABBIT_MASCOT_SHEET` does the same for mood stills
and gesture sequences via `MascotTests`).

## App language

Tabbit's own texts can be English, German, French, Italian or Spanish (`AppLanguage`, `Preferences.appLanguage`). English
is the default whatever the Mac uses, so there are no `.lproj` folders: macOS would pick one of those by itself. The
language is picked on the first step of the tour or in Settings › General and changes at once, without a restart. It has
nothing to do with the language suggestions come in (`WritingLanguage`).

- Write a text where it is used, in English: `tr("Quit \(Brand.name)")`. The sentence is its own key. Values become `%@`,
  the app's name stays in the sentence.
- Translations live in `Tabbit/Resources/Languages/de.json` and so on. Use `%1$@` and `%2$@` when a language needs the values in
  another order. A missing one shows in English.
- Write whole sentences. Glued parts ("Couldn't " + verb) can't be translated. For numbers use
  `tr(count, one: "1 word today", other: "\(count) words today")`.
- A `static let` keeps the language it was first read in, so make it a computed `static var`.
- `.github/scripts/check-translations.py` finds texts without a translation and translations nobody uses. GitHub runs it
  before the tests.
- German has Swiss spelling (ss). Names of macOS settings are the ones macOS itself uses in that language.
- Still English on purpose: the report for GitHub, logs, prompts for the models, the actions in Shortcuts.

## Rewrite presets

`Preferences.rewritePresets` (key `rewritePresets`, one JSON list, only in this Mac's UserDefaults) holds the panel's
choices in order: the built-in tones, Translate and the user's own presets (`RewritePreset`). Settings › Rewrite edits it.

- Nothing is stored while the list equals `RewritePreset.defaults`. A built-in stores only what the user changed (its
  name, prompt, hidden), so a later version can still improve a prompt nobody edited, and a tone added later shows up at the end.
- `RewritePresetRules` has the limits (name 1–30 characters, prompt 1–1,000, 20 custom presets, names unique ignoring
  case) and reads the stored list entry by entry: a damaged one never drops the rest.
- Number keys follow what shows (`RewritePresetKeys`): the first nine get 1–9, hiding one frees its number. In the
  language row the languages come first; Translate's own key goes back, or the one after the last language when a language needs it.
- `RewriteSession.presets` is a snapshot from when the panel opened, so keys never move under the user. A preset saved
  from the instruction field ("Save as preset") shows the next time. Only the instruction is stored, never the selection.
- A tone nobody edited runs with exactly the prompt, label and token budget of `RewriteInstruction(tone:custom:)`; one
  that is only renamed changes its label and nothing else. A prompt the user wrote is treated like a typed instruction:
  it may ask for another language and gets at least that budget.
- A result that leaves something out is never offered, since Replace would delete the rest of the selection. A selection the
  model has no room for, or an answer stopped at its limit, fails with a plain message (`RewriteLimitError`). Apple
  Intelligence does not say when it stopped at the limit, so there it can't be noticed.
- The Shortcuts actions (`IntentRewriteTone`) and the onboarding practice always use the built-in tones as shipped.

Review renders: `TEST_RUNNER_TABBIT_REWRITE_RENDER=/folder xcodebuild … test -only-testing:TabbitTests/RewritePresetsRenderTests`
writes the page and the panel, light and dark.

## Headless rewrites (preset shortcuts)

A preset can have its own global shortcut (Settings › Rewrite, none by default). It rewrites the selection without the
panel and replaces it when the result is ready. `HeadlessRewriter` runs it, `RewriteProgressIndicator` shows the
thinking bunny next to the selection, `RewriteTargetReader` (shared with the panel) reads and checks the selection.

- KeyboardShortcuts stores the keys, not `Preferences.rewritePresets`. `RewritePresetShortcuts` follows the list: hidden
  presets keep their shortcut, a deleted preset's shortcut is cleared, a copy starts without one. The recorders refuse a
  shortcut another preset or Tabbit action has (`ShortcutConflicts`).
- No panel holds the keyboard, so the user can move on. Esc, any other key, a click or another app stops the rewrite and
  nothing is replaced. A scroll stops it only where the app hides its selection from Accessibility, because there the last
  check could not tell that the caret moved.
- Before replacing, the field, the selection and the text before it have to be the same as at the start. Otherwise, or
  without an editable field, the result is copied and a message says so. Tabbit never brings the old app to the front.
- It uses `IntentServices.rewrite`, so suggestions and synonyms leave the model alone meanwhile. Undo is the app's own ⌘Z.
- Translate needs a language: its shortcut opens the panel with the language row.

## Rewrite changes

A finished rewrite shows what it changed: `RewriteChanges` compares it with the selection word by word and
`RewriteChangesText` draws the removed and added words. `RewriteSession.changes` holds the comparison, in memory only.

- The panel's Changes / Result switch (⌘D) is `Preferences.showRewriteChanges` (key `showRewriteChanges`, on by default).
- While text streams in it stays plain: half a result would mark everything still to come as removed.
- When fewer than half of the words stayed (`RewriteChanges.minReadableShare`) the plain result shows first, and the
  switch is not remembered. A translation has no switch.
- Replace and Copy always use `RewriteSession.result`, which carries no marks. The marked text cannot be selected.

`RewritePresetsRenderTests` writes the panel in these states too (`changes-…`).

## Rewrite panel size and position

The panel opens next to the selection. `WindowMoveArea` behind its content moves it from any spot without a control, and
`RewriteResizeArea` over its rim resizes it.

- The view decides the size and the window follows (`RewritePanelView.onSizeChange`). A drag changes `RewritePanelLayout`,
  never the window's frame. So the panel does not use `.resizable`.
- `Preferences.rewritePanelSize` (keys `rewritePanelWidth`, `rewriteResultHeight`) keeps the width and the most height the
  result may take. Until the user drags the height, a short result still gives a small panel. The position is not kept.
- After a move or a resize, `RewritePlacement.Pin` holds the corner that stays when the content changes height.
- Without a result only the width can change. A small screen limits what shows, not what is kept.

## Base models and Rewrite

A base model (`ModelEntry.isBase`) only continues text. It guesses the next word better than the chat-tuned version of the
same size, and its token scores say how often a phrase is right, so it has its own limits
(`SuggestionPolicy.Thresholds.base`, set by `InferenceService`): the first word by caret position, and the later words as
long as the chance of everything after the first word stays above `restChance`. Files the user copied in keep the default
limits, as nothing says what kind they are.

It can't follow an instruction. `RewriteModel` decides what rewrites (the ⌥` panel and the Shortcuts actions):

- The model picked under Settings › Models › Used for › Rewrite (`Preferences.rewriteModel`, nil by default), loaded next to
  the suggestion model. When both are the same there is only one copy. Deleting it in Settings goes back to nil; when the
  file is gone some other way, the panel says so and does not switch to another model by itself.
- Without a pick, the suggestion model when it is not a base model.
- Otherwise a second `InferenceService`: a downloaded chat model of the catalog (`gemma-4-e2b` first), else Apple
  Intelligence. It loads when the panel opens and is freed after 3 idle minutes.
- With less than 12 GB of memory the suggestion model sleeps while the second one loads and wakes with the next key; the
  second one is freed after 1 minute.
- With neither, the panel does not open and says which model to download.
- `RewriteModel.memoryWarning` shows in Settings when the picked model (with the suggestion model, unless that sleeps
  meanwhile) needs more than 60 % of the Mac's memory. An Ollama model that only Rewrite uses is kept for 3 minutes.

`Preferences.selectedModelID` starts with the base model for new users. Whoever finished the tour before and never picked a
model keeps `gemma-4-e2b`.

Compare models with shadow runs of the quality evaluation: `scripts/compare_shadow_runs.py` (equal precision) and
`scripts/tune_phrase_limits.py` (limits).

## Your name

`Preferences.userName` (key `userName`, default empty): trimmed, whitespace collapsed, at most 40 characters and 120
code points, with at most 6 code points per character (`UserName.normalized`), stored only in this Mac's UserDefaults.
`firstName` is the first word that has a letter and is not a title ("Dr. Maya Rossi" → "Maya"), for the bunny's
greetings in onboarding; empty keeps the plain wording, and it never appears in errors or on data labels. Set in
onboarding or Settings › General › You; `resetKeyboard()` leaves it alone. The onboarding field is pre-filled from
`NSFullUserName()` via `UserName.suggestion` (system name parser for the given name; nothing for generic accounts
such as "admin", initials, a title plus surname, digits or symbols).

The model learns it through `CompletionRequest.writerName`, filled where requests are built (`CompletionEngine`,
the warm-up in `InferenceService`), and through `RewriteSession.writerName` / `IntentServices` for rewrites; inference
code never reads settings. None of these parameters has a default, so a new call site cannot silently drop the name.
`UserName.promptSafe` keeps only letters, marks, digits, spaces, apostrophes, hyphens and periods (no new lines,
quotes or `<|…>` markers). With a name, the `PromptBuilder` header starts "<Name> is writing the text below in
<App>." and says nothing more about it: a base model continues text, so extra rules only make the name show up
more (as in "Hi Maya,"). The name comes before the app, so the KV cache survives app switches up to the app name,
and the header only changes when the name does. `ChatCompletionAdapter.instructions` (Apple Intelligence) adds
one rule for the instruction-tuned model: use the name only where the writer would, never as the addressee.
German text with Swiss spelling on has a header of its own (`germanHeader`): short labels, what is on screen first
and "App:" and "Language: German (Switzerland)" right before "Text:". There a line "Writer: <Name>" appears only
after a sign-off with a comma or an introduction ("Mein Name ist"), because as a label it led to greetings of the writer. On 30 German texts it saved
about 3 more keys per 100 characters; about 2 of them come from no longer telling the model "Use Swiss spelling:
write ss, never ß." (`CompletionEngine.spelled` turns every ß into ss anyway). Without Swiss spelling it gained
nothing, so German then keeps the sentences, as every other language does. The gain was measured in the app's engine
only with Gemma 4 E2B, Swiss spelling on and Suggestion length 6, so only that model gets the labels
(`PromptBuilder.forDownloadedModel`); every other model, local servers and Apple Intelligence keep the sentences.
`RewritePrompts.system` says "If the text already has a sign-off, keep it exactly as written; do not add one."
`InferenceBenchmarkTests.testWriterNameStaysOutOfGreetings` checks "Hi ", "Dear "… with the real model.

## How fast suggestions are

`CompletionEngine` times every request (`RequestStopwatch`): until the field settled, each field read, the wait for
context, the model's first piece and the total up to the grey text, plus how it ended (`SuggestionTry.Outcome`).
`RequestTimings` keeps the last 50 per front app, in memory only, as numbers and fixed words; nothing for blocked apps
and sites, password fields or fields that could not be read. The "Not working here?" report shows the median and the
95th percentile (**Speed**, **Speed by step**). A request that the next key overtook counts, without a total.

**Head start.** The field is read 25 ms after a key (`Timing.settle`), when apps have applied it. The built-in model does
not wait for that: at 8 and 15 ms (`Timing.earlyLooks`) the engine looks at the field, and the first look that certainly
shows everything typed starts the model. `TypedRun` decides that: the last characters typed in one go have to be there,
and they have to look different from a field that misses the last few ("hel" ends with "l" too). A click, an arrow, a paste
or a run that proves nothing keeps the usual wait. The usual read still decides alone what shows. It builds its own
`CompletionRequest`, and the early answer only counts when both are equal, so text the app changes a moment later
(autocorrect) is asked about again, and nothing shows sooner than 25 ms after the key. The re-reads of a field that is
behind are as they were: 3, each 30 ms after the last. The engine asks for the backend (`readyBackend`) only once a look
found a field that may get a suggestion: asking keeps the model in memory and loads it again after an idle unload, which
typing in a blocked app or a password field must not do.

**Slow apps.** A read holds the main thread, and the event tap runs there too: a key pressed during a read reaches the app
after it. One Accessibility call may take 50 ms at most, but a read makes several. After two reads in a row over 60 ms
(`Timing.slowRead`), a new request reads the field only once the user stops for 300 ms (`Timing.slowSettle`). A suggestion
the user types along with goes away then, since the grey text cannot follow the caret without a read for every key; the
pause brings a new one. After an accept the rest follows as fast as anywhere. One quick read, a click or another app ends
that. There are no early looks after a read over 20 ms.

`InferenceBenchmarkTests` measures the model on its own. Debug builds score words much slower, so measure in Release:

```bash
xcodebuild -project Tabbit.xcodeproj -scheme Tabbit -derivedDataPath build/DerivedData-bench -configuration Release \
  -destination 'platform=macOS,arch=arm64' ENABLE_TESTABILITY=YES ENABLE_HARDENED_RUNTIME=NO \
  -only-testing:TabbitTests/InferenceBenchmarkTests test
```

The two settings are only for that command (tests need the app's internals, and a locally signed app with the hardened
runtime does not load llama.cpp): the Release build that ships is made without them. The session replays of
`SuggestionQualityEvalTests` print the engine's own times for a whole typed text (`[timing]` lines). Their pretend app
answers at once; `TABBIT_QUALITY_EVAL_APP_DELAYS=1` makes it as slow as real ones, and
`TABBIT_QUALITY_EVAL_EARLY_LOOKS=0` leaves out the head start, to compare.

## VoiceOver

While VoiceOver is on, `SuggestionAnnouncer` reads a suggestion once it has stood still for half a second, so it does not
talk over typing. A suggestion that changes or goes before that is never read. With VoiceOver off nothing is posted.

## Copied text

`Preferences.useClipboardContext` (Settings › General › Use recent clipboard text) is off by default. While it is on,
`ClipboardContext` looks at the clipboard's change count once a second, and `CompletionEngine.contextIfEnabled` puts a
copy made in the last five minutes in front of the other context as one labelled line. The text is read for each
request in a field that may get a suggestion (never a secure field, a blocked app or a blocked site), off the main
thread and for at most 100 ms, and is not kept, stored, logged or put in the check-up report. Off means the object is gone.

- `ClipboardExcerpt.maxCharacters` (300) is a quarter of `PromptBuilder.maxContextCharacters`, so window, page and visible
  text still fit.
- Skipped: files, what password managers mark, copies from another device, copies made in a blocked app or in Tabbit's
  own windows (the front app is looked at once a second and at every app switch), and copies without a plain word (a
  code, a key, a link or a password with digits or symbols on its own). A password of letters only, a passphrase and a
  secret inside a longer copy are not recognised, and neither is the website a copy came from.
- Tabbit's own changes (`AXTextInserter.paste`, `RewriteSelectionCopier`, a copied rewrite) are reported to
  `ClipboardContext`: Tabbit's text never counts as a copy, and the user's keeps the rest of its five minutes. New
  code that writes to the general pasteboard has to do the same.
- Pasting and copying a selection both go through `PasteboardLoan`, which saves the user's clipboard and puts it back.
  While Tabbit's text is still there, the next one takes the same loan over instead of saving that text. When macOS
  does not let Tabbit read the clipboard there is no loan: nothing is pasted or copied, because the user's clipboard
  could not be put back.
- A type without data is a read macOS refused, an entry whose app hands nothing over, or an entry whose app hangs, and
  the read does not say which. When `accessBehavior` is `.alwaysAllow`, or before macOS 15.4, nothing was refused
  (`ClipboardAccess.refusal`). An app with nothing to give says so within milliseconds, so Tabbit goes on then, and the
  empty entry is gone afterwards. An answer that took over a second leaves the clipboard alone: the app may still give
  its data later. With `.default` and `.ask` no data counts as refused, so such an entry still stops a paste there until
  the next copy.
- A selection the app only copies after `RewriteSelectionCopier` gave up is not the user's copy either: changes in the
  next two seconds do not count (`ClipboardContext.lateCopyWindow`).
- `NSPasteboard` is for the main thread only. It is one shared object per name, and AppKit crashes when a second thread
  uses it. `BackgroundClipboard` reads through the Pasteboard Manager with its own reference instead.
- `ClipboardAccess`: since macOS 15.4 the user can decide who reads the clipboard. Tabbit reads for a suggestion only
  when no alert can follow (`.alwaysAllow`, or `.default` once Tabbit asked for text since it started). macOS's first
  alert is brought up by turning the switch on, or right after the first copy if there was no text then; after it
  (`.ask`, `.alwaysDeny`) nothing is read and the row points to System Settings › Privacy & Security › Paste from Other Apps.

## The model's memory

llama.cpp keeps what it has read (the KV cache, 4,096 tokens), so a keystroke only costs the new tokens. A rewrite or
translation used to push the typed text out, and the next suggestion read it all again. Now each has its own llama.cpp
sequence: `PromptMemory` keeps the books, `LlamaSession` carries them out.

- Both sequences share all cells (`kv_unified`), so this needs no extra memory. Without that flag llama.cpp would split
  the 4,096 tokens between them.
- A rewrite sits behind the suggestion prompt, and the next suggestion removes it. So the suggestion prompt is always in
  one piece at the start of the cache, and its words are the same as with one sequence.
- Room for the rewrite and everything it may generate is made before it is read. If that does not fit next to the
  suggestion prompt (selections from roughly 4,000 characters), the suggestion prompt goes, as it always did.
- Do not let two long prompts take turns in this cache. Gemma's sliding-window layers look back only 512 tokens, and
  llama.cpp can drop the start of the prompt that is waiting (`find_slot` counts the older cells as free), even with the
  full-size cache. Going on from such a prompt gives wrong words without an error. Keeping the prompts of two fields
  was tried and dropped for this: it was wrong at first, and with the check below it was no faster.
  `LlamaSession` asks `llama_memory_seq_pos_min` before it reuses a prompt and reads it again if its start is gone.
- For models with both sequences the context is made with `LLAMA_KV_ROWS_DISABLE` set. Otherwise llama.cpp gives the
  attention lists of cells, which rounds differently (b13171, Gemma 4 E2B: other scores in 115 of 450 suggestions, no
  other words) and was about 1 ms slower per suggestion; memory showed no clear difference. The variable is removed right
  after, because llama.cpp also uses the lists for a few models with one sequence (architecture `qwen4exp`).
- Recurrent and hybrid models cannot share or cut their state: they get one sequence for everything, as before 0.6.1.
  They can go on from it, so typing on after an accepted suggestion only reads the new text. Never ask for their first
  position: they keep only the newest state, so it is not 0 although nothing is lost.

`InferencePromptMemoryTests` checks the bookkeeping, a tiny recurrent model it writes itself, and with the real model
that suggestions (also from prompts of more than 600 tokens) are the same as if nothing had been rewritten, down to the
scores, in several orders.

## Downloads and memory

- `ModelDownloader` writes what arrives to a hidden `.part` file in the models folder and asks for the rest from there
  (`Range`), so a download goes on after a lost connection, a restart or a crash. The file is named after the address, as
  the rest of another version must not be added to it. `ModelStore.continueDownloads()` goes on at launch with the ones
  that were running; one the user stopped, or that failed, waits for the button.
- The model is freed after 30 idle minutes. While macOS says memory is short it is 5 minutes, and 1 when it is critical
  (`InferenceService.memoryPressure`), for downloaded models only: the others live in another process.
- On the way up from a text box to its web page (`WebAreaWalk`) no answer is not "no page", and neither is a page more
  levels up than one read goes: the field is not read then, as it may be on a site Tabbit is turned off for. The next
  read goes on from there.
- `CrashReport` takes the date, version, kind and place of Tabbit's last crash from macOS's own report, only for the
  "Not working here?" check. Its messages are left out. `atos` with the release's dSYM turns `Tabbit+4242` into a line.

## Rules

- Coordinates in `FieldSnapshot` are Quartz global (top-left origin). Convert with `CGRect.appKitRect(fromQuartz:)`.
- Never read, store or suggest in secure fields (`FieldSnapshot.isSecure`).
- Text on a blocked site is not read either: `FocusReading.snapshot()` leaves it out. Only a rewrite the user asks for
  reads it there (`requestedSnapshot()`).
- Typed text never touches disk except what was learned or added. Stats store numbers and app names only; learned or added words (`Preferences.learnedWords`), learned or added phrases (`Preferences.learnedPhrases`), the user's name, the About me details, the text shortcuts (`Preferences.textShortcuts`), the writing instructions (`Preferences.writingInstructions`, `writingInstructionsApps`) and the rewrite presets (`Preferences.rewritePresets`) are the only stored text. Word and phrase sightings stay in memory, and so do the suggestions turned down in the focused field (`SuggestionRejections`: Esc, an undone accept, or typed over twice and kept), forgotten in another field or app and when Tabbit pauses or stops.
- No network except model downloads and Sparkle update checks.
- UI-facing code is `@MainActor`. Model work runs off the main thread.
- Anything that animates respects Reduce Motion (`accessibilityReduceMotion` / `accessibilityDisplayShouldReduceMotion`).
- The event tap callback must return in a few milliseconds: decide pass/swallow synchronously, do the work async.

## Privacy permissions

| Permission | Why | API |
|---|---|---|
| Accessibility (required) | Read the focused field, caret position; insert text | `AXIsProcessTrusted` |
| Input Monitoring (required) | Follow typing in every app | `CGPreflightListenEventAccess` |
| Screen Recording (optional) | On-screen text as context, in memory only | `CGPreflightScreenCaptureAccess` |
| Paste from Other Apps (optional, macOS 15.4 or later) | Recently copied text as context, in memory only | `NSPasteboard.accessBehavior` |
