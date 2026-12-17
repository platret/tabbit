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
| `Context/` | Window title, web page text (AX), on-screen text (ScreenCaptureKit + Vision) | `ContextService` |
| `Rewrite/` | ⌥` rewrite panel: tones, Translate (the four languages the selection is not in, by `LanguageDetection.detect(selection:)`; the last one used first), a custom instruction; `RewriteOutputCleaner` strips preambles, notes and quotes (a stricter mode for translations) | `RewriteController`, `RewriteSession`, `RewritePrompts`, `RewriteTranslation` |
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
| Undo | Esc | `Preferences.undoKey`, event tap, `Engine/UndoHistory` | Only while an undo is pending: the history is non-empty and under 5 s old; any other key, click, scroll, app switch or settings/hotkey change clears it. Otherwise Esc passes through untouched. Before deleting, the field is re-read (same pid, not secure, text before the caret still ends with the accepted text); synthetic Deletes use a private event source so held modifiers never leak in; quick repeats are chained and cancelled when the user types. Each press reverts one accepted chunk. A completion is not shown again and stays turned down at that spot (`SuggestionRejections`), so a Tab right after does what Tab does; a typo fix or text shortcut shows again. Undone words are subtracted from stats (`StatsUndoRecording`). `CompletionEngine.onUndo` → `MascotClap.oops()` makes every bunny, the menu bar icon included, wince |
| Rewrite | ⌥` | KeyboardShortcuts `.rewriteSelection` | `RewriteController.interceptTrigger` lets the onboarding playground take it while its window is key |
| Accept sentence | → | `Preferences.acceptWithArrowKeys`, event tap (`KeyIntent.acceptSentence`) | Fixed key. Swallowed only while a suggestion shows and the caret is at the end of its line (`FieldSnapshot.isKnownToBeAtLineEnd`, the overlay's own rule, and the field re-read since the user last typed); takes through the next sentence end (`WordChunker.throughSentenceEnd`) or the rest. An About me detail goes whole, a typo fix or text shortcut as with Tab. Mid-line, with nothing shown, or with ⇧/⌘/⌃ held it passes through |
| Accept word at line end | ⌥→ | `Preferences.acceptWithArrowKeys`, event tap (`KeyIntent.acceptWordAtLineEnd`) | Fixed key. Same as Tab, under the same conditions as → |

The first four are configurable in Settings › Keyboard (reset restores these defaults). The arrows have one switch
there, Accept with arrow keys (on by default). An accept or undo key remapped to an arrow keeps that meaning: the arrow
accepts are matched after them. Arrow accepts go through the same path as Tab and backtick (undo, stats, learning).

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
`RewritePrompts.system` says "If the text already has a sign-off, keep it exactly as written; do not add one."
`InferenceBenchmarkTests.testWriterNameStaysOutOfGreetings` checks "Hi ", "Dear "… with the real model.

## Rules

- Coordinates in `FieldSnapshot` are Quartz global (top-left origin). Convert with `CGRect.appKitRect(fromQuartz:)`.
- Never read, store or suggest in secure fields (`FieldSnapshot.isSecure`).
- Typed text never touches disk except what was learned or added. Stats store numbers and app names only; learned or added words (`Preferences.learnedWords`), learned or added phrases (`Preferences.learnedPhrases`) and the user's name are the only stored text. Word and phrase sightings stay in memory, and so do the suggestions turned down in the focused field (`SuggestionRejections`: Esc, an undone accept, or typed over twice and kept), forgotten in another field or app and when Tabbit pauses or stops.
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
