<div align="center">

<a href="https://tabbit.alexplatret.com">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/readme/banner-dark.svg">
    <img src="docs/readme/banner-light.svg" alt="Tabbit: autocomplete for your whole Mac. Grey ghost text appears at the cursor; Tab takes the next word." width="100%">
  </picture>
</a>

### The next words, in grey, right at your cursor. In nearly any app.

Tabbit is a free, open-source AI autocomplete for Mac. Press <kbd>Tab</kbd> to take a word.<br>The AI runs on your Mac, so nothing you type ever leaves it.

<p>
  <a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-F26419?style=flat-square"></a>
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-1d1c1a?style=flat-square&logo=apple&logoColor=white">
  <img alt="Apple silicon" src="https://img.shields.io/badge/Apple%20silicon-M1%20and%20later-1d1c1a?style=flat-square">
  <img alt="Swift and SwiftUI" src="https://img.shields.io/badge/Swift-SwiftUI-F05138?style=flat-square&logo=swift&logoColor=white">
  <a href="https://github.com/platret/tabbit/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/platret/tabbit?style=flat-square&color=F26419&label=release"></a>
  <a href="https://tabbit.alexplatret.com"><img alt="Website" src="https://img.shields.io/badge/website-tabbit.alexplatret.com-f3efe2?style=flat-square&labelColor=1d1c1a"></a>
</p>

**[Website](https://tabbit.alexplatret.com)** &nbsp;·&nbsp; **[Download Tabbit.dmg](https://github.com/platret/tabbit/releases/latest/download/Tabbit.dmg)** &nbsp;·&nbsp; **[Homebrew](#install)** &nbsp;·&nbsp; **[Build from source](#build-from-source)** &nbsp;·&nbsp; **[Report a bug](https://github.com/platret/tabbit/issues/new?template=bug_report.yml)** &nbsp;·&nbsp; **[Buy me a coffee](https://ko-fi.com/platret)**

<br>

<img src="docs/readme/demo.gif" alt="Typing in a mail draft: grey ghost text appears after the cursor and Tab accepts it word by word" width="88%">

</div>

<br>

## Why Tabbit

<table>
  <tr>
    <td width="50%" valign="top">
      <h4>Free forever</h4>
      No trial, no subscription, no word limits. Tabbit is MIT-licensed open source. Use it as much as you like.
    </td>
    <td width="50%" valign="top">
      <h4>Private by design</h4>
      The model runs on your Mac. Nothing you type is sent anywhere. No account, no analytics, no telemetry.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h4>Every app</h4>
      Mail, Notes, Slack, Messages, browsers, editors. If it has a text field and supports Accessibility, Tabbit can help.
    </td>
    <td width="50%" valign="top">
      <h4>Gets out of the way</h4>
      Grey text you can ignore. Keep typing and it disappears. Password fields and one-time codes are always skipped.
    </td>
  </tr>
</table>

## Features

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/readme/feature-keys.svg" alt="Grey ghost text at the cursor, above the four keys: tab, backtick, option-backtick and esc" width="100%">
      Suggestions appear right where you type. <kbd>Tab</kbd> takes the next word, <kbd>`</kbd> (backtick) takes the whole suggestion, <kbd>Esc</kbd> takes it back.
    </td>
    <td width="50%" valign="top">
      <img src="docs/readme/feature-typo.svg" alt="A typo with the wrong letters struck out and the right ones in green" width="100%">
      Wrong letters are struck out, the right ones show in green. One key fixes it.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/readme/feature-bubble.svg" alt="A suggestion bubble in the middle of a line" width="100%">
      Editing in the middle of a sentence? The suggestion shows in a small bubble so it never covers your text.
    </td>
    <td width="50%" valign="top">
      <img src="docs/readme/feature-rewrite.svg" alt="The rewrite panel with tones like Professional and Casual" width="100%">
      Select text and press <kbd>⌥</kbd> <kbd>`</kbd>. Pick Professional, Casual, Friendly, Shorter, Longer, Fix grammar, Simplify, Translate, or write your own.
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/readme/feature-privacy.svg" alt="A dashed 'Your Mac' boundary holding a text field and the local model, with a crossed-out cloud outside: 0 bytes of your typing sent" width="100%">
      Local models through llama.cpp, or Apple Intelligence on macOS 26. Works with Ollama and LM Studio too: Tabbit only talks to them on this Mac. Network is only used to download models and check for updates.
    </td>
    <td width="50%" valign="top">
      <img src="docs/readme/feature-stats.svg" alt="A statistics heatmap of accepted words per day" width="100%">
      See words accepted, time saved and a heatmap of the last six months. The statistics store numbers and app names, never your text.
    </td>
  </tr>
</table>

<details>
<summary><b>Everything else Tabbit does</b></summary>
<br>

- **Learns your words and phrases.** Names, acronyms and product terms you use often are suggested back to you. Turn on phrase learning and sentences you type again and again are suggested as soon as you start them again: <kbd>`</kbd> takes the whole suggestion, <kbd>Tab</kbd> takes it word by word. You can add your own, and see and delete them all in Settings.
- **Rewrite presets.** Save the instructions you use often under a name and run them with a number key. Reorder, rename, edit or hide the built-in tones too. Set them up in Settings → Rewrite, or press the bookmark button next to your instruction in the rewrite panel.
- **A shortcut per preset.** Record one in Settings → Rewrite and it rewrites the selected text headless: right away, without the panel. A thinking bunny shows while it works. <kbd>Esc</kbd>, typing or a click stops it.
- **See what a rewrite changed.** Removed words are red and struck through, added ones green and underlined. Switch to the plain result with <kbd>⌘&nbsp;D</kbd>. Replace and Copy always use the clean text.
- **Move and resize the rewrite panel.** Drag it by its header or any empty spot, or drag an edge or a corner. Tabbit remembers the size and opens the panel next to your selection again.
- **Text shortcuts.** Type a shortcut like `;addr` and <kbd>Tab</kbd> turns it into your own text: your address, a sign-off. `{date}`, `{time}` and `{weekday}` fill themselves in, and `{date+7}` is a week from now. Works with no model, never in password fields. Set them up in Settings → Shortcuts.
- **About me.** Add your email, phone, address and work details in Settings → About me. When a form asks for one, or you write “my email is”, it shows in grey, and nothing is typed until you accept. Works with no model, never in password or search fields.
- **A writing style per app.** Casual in Messages and WhatsApp, Professional in Mail and Outlook, Short in Slack and Teams. Change any app in Settings → Style, and give a website like `linkedin.com` its own style there too.
- **Save battery.** Turn it on in Settings → General, and in Low Power Mode Tabbit waits for a short pause, suggests up to 3 words and does not read the screen.
- **Settings file.** Save all your settings to a file and load them on another Mac, either adding what is missing there or replacing everything, at the bottom of Settings → General. Nothing is synced: you keep the file and decide where it goes.
- **Your instructions.** Say who you are and add a short message the way you’d write it, for all apps or just one, in Settings → Style. The model on your Mac reads it before every suggestion, as a hint. An example works better than a rule.
- **Synonyms.** Select a word and up to five others that fit show under it. Press the number of one to swap it, <kbd>Esc</kbd> right after brings it back. Works best in English.
- **Emoji.** Tabbit offers a fitting emoji after a sentence like “Happy birthday!”, never in apps with the Professional style. The emoji come from a fixed list, so no model is needed. Turn it off in Settings → General.
- **Quick maths.** Type `15% of 80 =` or `(12 + 3) * 4 =` and the answer shows in grey. Units too: `5 km in miles =`. No model needed. Turn it off in Settings → General.
- **Doubled words.** “the the” is offered as a typo fix.
- **Writes in five languages.** English, German, French, Italian and Spanish: Tabbit notices which one you are writing in each text field and suggests in the same language. Swiss spelling (ss instead of ß) is on by default on Swiss Macs, and British spelling (colour, not color) on British, Irish, Australian and New Zealand ones.
- **The app in your language.** Tabbit’s own menus, settings and welcome tour come in the same five languages. English is the default, pick another on the first page of the welcome tour or in Settings → General.
- **Your month with Tabbit.** See how many words Tabbit wrote for you this month and about how much time that saved, then share it as a picture.
- **Reads on below your cursor.** In a reply or in the middle of a document, Tabbit also uses the text below your cursor in the same field, such as the mail you are answering. With Gemma 4 E2B Base and Gemma 4 E2B.
- **Optional context.** Let Tabbit read the window title, the web page you are on, or the text on screen, so suggestions fit what you are working on. Text you copied in the last five minutes can help too, if you turn that on. Screen text and copied text are read in memory and never saved.
- **Blocklist.** Turn Tabbit off for specific apps or websites, or let it suggest only in the apps you choose. Terminals are off by default.
- **Menu bar controls.** Pause for a while, turn off for this app, this website or everywhere, report an app where it doesn't work, check for updates. It also shows how many words Tabbit wrote for you today.
- **Shortcuts actions.** Pause, resume, rewrite, translate and more from the Shortcuts app, Spotlight or Siri.
- **VoiceOver.** While VoiceOver is on, a suggestion is read out once you pause. Numbers then type as always, and <kbd>⌃</kbd> with the number takes a listed word.
- **A bunny with moods.** The little mascot reacts as you type, and claps its ears when you press <kbd>Tab</kbd>.

</details>

## Keyboard

| Key | What it does |
|---|---|
| <kbd>Tab</kbd> | Accept the next word |
| <kbd>`</kbd> (backtick) | Accept the whole suggestion. It is the key left of <kbd>1</kbd> on US keyboards. On ISO keyboards, such as Swiss German, it is the <kbd><</kbd> key next to left <kbd>Shift</kbd>. |
| <kbd>→</kbd> | Accept the rest of the sentence, when the suggestion is at the end of a line |
| <kbd>⌥&nbsp;→</kbd> | Accept the next word, when the suggestion is at the end of a line. Handy where <kbd>Tab</kbd> moves to the next field |
| <kbd>1</kbd> to <kbd>5</kbd> | Take that word from the numbered list, while one shows. It has up to five next words after about a second without typing (models downloaded by Tabbit only), or up to five synonyms when you select a word. <kbd>⌃</kbd> with the number works too |
| <kbd>⌥&nbsp;`</kbd> | Rewrite the selected text in another tone or with your own preset, or translate it |
| <kbd>Esc</kbd> | Undo, right after you accept a suggestion or swap a word for a synonym |

A number that is not in the list types as always, and so do all numbers when no list shows. Where a number is likely to come next, as in “the train leaves at”, Tabbit tries not to show a list of next words.

Taking a screenshot with the macOS shortcuts leaves the suggestion and the lists on screen, so you can show them to someone. A picture of a single window leaves the lists out.

Every shortcut can be changed in **Settings → Keyboard**, and the arrow keys, the numbered list and the synonyms can be switched off there. You can also add shortcuts there to turn suggestions on and off, everywhere or just in the current app.

## Models

Download a model in **Settings → Models** and pick what it is used for at the top: **Suggestions**, **Rewrite** or both. After the download everything runs offline. A download that was interrupted goes on where it stopped, also after a restart.

| Model | Download | Notes |
|---|---|---|
| **Gemma 4 E2B Base** | 3.4 GB | **Recommended.** The best suggestions for its size, on any Apple silicon Mac. |
| Gemma 4 E4B Base | 5.3 GB | Slightly better suggestions, needs more memory. |
| Gemma 4 E2B | 3.1 GB | Suggests and rewrites. Rewrite uses it next to a Base model. |
| Gemma 4 E4B | 5.0 GB | Suggests and rewrites, needs more memory. |
| Gemma 3 4B | 2.5 GB | Solid all-rounder. |
| Gemma 3 1B | 0.8 GB | Smallest and fastest. Good for 8 GB Macs. |
| Qwen 3 4B | 2.5 GB | |
| Qwen 3 1.7B | 1.1 GB | |
| Llama 3.1 8B | 4.9 GB | Largest. Best on Macs with 16 GB or more. |
| Apple Intelligence | none | Built into macOS 26 or later, on Macs where Apple Intelligence is turned on. |

The two **Base** models only continue text. That makes their suggestions better, but they can't follow an instruction, so the ⌥` rewrite panel uses a second model: one of the other models if you downloaded one (Gemma 4 E2B first), else Apple Intelligence. It loads when you open the panel and is freed again a few minutes later.

To pick that model yourself, use the **Rewrite** menu. A bigger model for rewrites leaves your suggestions as fast as they are, but needs more memory while it is loaded. It can be any model on this Mac that follows instructions: a downloaded one, Apple Intelligence, or one in Ollama or LM Studio.

GGUF models run through [llama.cpp](https://github.com/ggml-org/llama.cpp) using Q4_K_M files from Hugging Face. You can also drop your own `.gguf` file into the models folder.

### Ollama and LM Studio

Already run a model in [Ollama](https://ollama.com) or [LM Studio](https://lmstudio.ai)? Its models show up in the **Suggestions** and **Rewrite** menus in **Settings → Models**. If they don't, press **Check Connection** further down.

- **Ollama** is found at `http://localhost:11434`. Open the Ollama app (or run `ollama serve`) and download a model first, e.g. `ollama pull llama3.2`.
- **LM Studio** is found at `http://localhost:1234`. Turn on the server in LM Studio's Developer tab and load or download a model.

You can change the port. The address has to be this Mac: `localhost`, `127.0.0.1` or `[::1]`. Tabbit refuses any other host, never follows a redirect and does not go through a proxy. It also hides and refuses Ollama's cloud models, because Ollama would pass your text on to its cloud. One thing Tabbit can't see: if you link devices with LM Link in LM Studio, a model on another device looks local, so pick one that is loaded on this Mac. Base models and small instruct models work best for suggestions; Tabbit sends the text as a plain prompt, without a chat template.

> [!NOTE]
> Models are not part of Tabbit. Gemma, Qwen and Llama are downloaded separately from Hugging Face and come with their own licences and terms of use.

## Privacy

Tabbit is built so your writing stays yours.

- **Your text never leaves your Mac.** Suggestions are made by a model running locally. If you pick Ollama or LM Studio, Tabbit sends your text only to that app on this Mac (`localhost`, `127.0.0.1` or `[::1]`), refuses any other address and refuses Ollama's cloud models.
- **Only what it learns is kept.** Statistics are counts and app names. The text it keeps is what you give it: your name, the words and phrases Tabbit has learned or you added, your text shortcuts, your rewrite presets, your writing instructions, the details you enter in Settings → About me and your settings, stored on this Mac. The About me details are never sent to the model. Once you accept one, it is part of your text like anything you type. Phrase learning is your choice, and you can see and delete everything in Settings → General, Settings → Shortcuts and Settings → Rewrite. Your list of shortcuts is never sent to the model or learned from. Once a shortcut is expanded, the text is part of your field like anything else you write. A rewrite preset's prompt goes to the model on your Mac when you pick it; presets are never learned from, and the text you select is never saved.
- **Settings are just settings.** The writing style you pick for an app or a website stores the app or the address you typed and the style, nothing else. The instructions you write in Settings → Style are stored there until you delete them. They go to the model on your Mac with each suggestion, and are never learned from or put in a report. A settings file is only written when you save one, and it holds your details as plain text. The language you write in is worked out on your Mac and never saved.
- **Sensitive fields are skipped.** Password fields and one-time-code fields are never read.
- **Copied text is off by default.** Turn on Settings → General → Use recent clipboard text, and the start of what you copied in the last five minutes goes to the model as a hint. It is read in memory and never saved.
- **No account, no analytics, no tracking.**
- **Reports are yours to send.** The "Not working here?" report holds versions, the app's name, yes/no checks, how looking for the text cursor went (box sizes and error codes), how the last suggestion ended, how fast the last ones were, and when and where in its code Tabbit last crashed, never your text. Tabbit sends nothing: you copy it, or open it as a GitHub issue in your browser and edit it before you submit.
- **Network is used for two things only:** downloading the model you pick, and checking for app updates.

More detail: [what Tabbit reads, keeps and sends](https://tabbit.alexplatret.com/privacy/).

### Permissions

| Permission | Needed | Why |
|---|---|---|
| **Accessibility** | Required | To read the text field you are typing in, find the cursor, and insert accepted words. |
| **Input Monitoring** | Required | To notice when you type and when you press <kbd>Tab</kbd>, in every app. |
| **Screen Recording** | Optional | Only if you turn on screen context. On-screen text is read in memory to improve suggestions, never saved or sent. |

On macOS 27.3 and later, Accessibility is called **System & App Protection Override**: click +, pick Tabbit, then **Override System Protections**. With **Choose Apps**, Tabbit can't type the words you accept.

## Install

**Requirements:** a Mac with Apple silicon (M1 or later) and macOS 14 Sonoma or later.

**[Download Tabbit.dmg](https://github.com/platret/tabbit/releases/latest/download/Tabbit.dmg)**, open it and drag Tabbit to Applications. Or use Homebrew:

```bash
brew tap platret/tap
brew trust platret/tap
brew install --cask tabbit
```

(Homebrew asks you to trust a tap once before it installs from it.)

Tabbit is signed with an Apple Developer ID and notarised by Apple, so it opens like any other Mac app. On first launch it walks you through the permissions and the model download.

**Updates:** Tabbit looks for a new version when it starts and every four hours while it runs, and installs it in place when you say yes. You can also choose **Check for Updates** in the menu bar. Older versions are on the [Releases](https://github.com/platret/tabbit/releases) page.

### Build from source

You need Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
git clone https://github.com/platret/tabbit.git
cd tabbit
make run
```

`make run` generates the Xcode project, builds a debug app and opens it. Tabbit then walks you through the permissions and the first model download.

<details>
<summary><b>More make targets</b></summary>
<br>

| Command | What it does |
|---|---|
| `make project` | Generate `Tabbit.xcodeproj` from `project.yml` |
| `make build` | Build into `build/DerivedData` |
| `make test` | Run the unit tests |
| `make run` | Build and open the app |
| `make clean` | Remove build output and the generated project |

</details>

## Shortcuts

Tabbit adds these actions to the Shortcuts app, Spotlight and Siri. No setup needed.

| Action | What it does |
|---|---|
| Toggle Tabbit | Turn suggestions on or off |
| Pause Tabbit / Resume Tabbit | Pause or resume suggestions |
| Pause Tabbit for a While | Pause for a number of minutes, then come back on its own |
| Disable Tabbit for an App | Add an app to the blocklist |
| Enable Tabbit for an App | Take an app off the blocklist |
| Rewrite Text with Tabbit | Rewrite any text in a tone |
| Translate Text with Tabbit | Translate any text into English, German, French, Italian or Spanish |
| Get Today's Tabbit Stats | Words accepted, acceptance rate and time saved today |
| Open Tabbit Settings | Open the settings window |

## How it works

<details>
<summary><b>Architecture</b></summary>
<br>

Tabbit is a Mac app with a menu bar icon, written in Swift and SwiftUI. It follows your typing with an event tap, reads the focused field through the Accessibility API, asks a local model for the next words, and draws them in a transparent overlay at the cursor.

```mermaid
flowchart LR
    you(["You type"]) --> input
    subgraph mac["Everything stays on your Mac"]
        direction LR
        input["<b>Input</b><br/>event tap, Accessibility"] --> engine
        context["<b>Context</b><br/>window, web page, screen,<br/>copied text (opt-in)"] -.-> engine
        intents["<b>Intents</b><br/>Shortcuts actions"] --> engine
        engine["<b>Engine</b><br/>debounce, typos, words and phrases"] <--> inference["<b>Inference</b><br/>llama.cpp, Apple Intelligence,<br/>or Ollama / LM Studio on this Mac"]
        rewrite["<b>Rewrite</b><br/>tones panel"] --> inference
        engine --> overlay["<b>Overlay</b><br/>ghost text, bubble, typo diff"]
        engine --> stats[("<b>Stats</b><br/>counts + app names")]
        overlay -- "Tab" --> insert["<b>Insert</b><br/>accepted words, via Input"]
    end
    classDef mod fill:#fbfaf6,stroke:#F26419,stroke-width:1.5px,color:#1d1c1a
    classDef hot fill:#F26419,stroke:#EC5A12,stroke-width:1.5px,color:#ffffff
    class input,context,intents,inference,rewrite,overlay,stats,insert mod
    class engine,you hot
    style mac fill:none,stroke:#F26419,stroke-width:1.5px,stroke-dasharray:6 4,color:#F26419
    linkStyle default stroke:#F26419,stroke-width:1.5px
```

Settings, the menu bar menu and onboarding live in `UI/` and talk to the rest through shared preferences and types in `Core/`.

| Folder | What it owns |
|---|---|
| `Core/` | Shared types, service protocols, preferences |
| `App/` | Entry point and wiring |
| `Input/` | Event tap, Accessibility reading, text insertion, permissions |
| `Overlay/` | Ghost text, mascot badge, Tab chip, mid-line bubble, typo diff |
| `Inference/` | llama.cpp, Apple Intelligence and local server (Ollama, LM Studio) backends, prompts, model downloads |
| `Engine/` | The suggestion loop: debounce, gating, streaming, accept and undo, typos, vocabulary and phrases |
| `Context/` | Window title, web page text, on-screen text, recently copied text (opt-in) |
| `Rewrite/` | The ⌥` rewrite panel, tones and presets |
| `Stats/` | Counts-only statistics |
| `Intents/` | Shortcuts actions |
| `UI/` | Settings, menu bar menu, onboarding, the mascot |

More detail in [docs/IMPLEMENTATION.md](docs/IMPLEMENTATION.md).

</details>

## FAQ

<details>
<summary><b>Is it really free?</b></summary>
<br>
Yes. Tabbit is open source under the MIT licence. There is no paid tier, no trial and no word limit. The models it downloads are free too.
</details>

<details>
<summary><b>Does it send my text anywhere?</b></summary>
<br>
No. The model runs on your Mac. Tabbit only goes online to download the model you choose and to check for app updates. Neither request contains anything you typed.
</details>

<details>
<summary><b>Can I use a model I already have in Ollama or LM Studio?</b></summary>
<br>
Yes. Works with Ollama and LM Studio. Tabbit only talks to them on this Mac. Open Settings → Models and pick one of its models in the Suggestions or Rewrite menu. If they are missing, press Check Connection. If Ollama isn't running or LM Studio's server is off, the Models page says so. Tabbit only accepts `localhost`, `127.0.0.1` or `[::1]` as the address, so your text can't be sent to another computer by mistake. Ollama's cloud models are hidden and refused for the same reason.
</details>

<details>
<summary><b>Does it keep anything I type?</b></summary>
<br>
Only what you give it: your name, the words and phrases it has learned or you added, the text shortcuts you set up, the rewrite presets you made, the writing instructions in Settings → Style and the details you enter in Settings → About me (never sent to the model), stored on this Mac. Phrase learning stays off if you set Tabbit up before it existed. New installs see it switched on in the welcome tour and can turn it off there or later. You can see, remove or clear them in Settings → General (shortcuts in Settings → Shortcuts, presets in Settings → Rewrite, instructions in Settings → Style). Statistics are counts and app names, never text, and the month card and its picture use counts only too.
</details>

<details>
<summary><b>Which apps does it work in?</b></summary>
<br>
Most apps with a normal text field: Mail, Notes, Messages, Slack, Safari, Chrome, Arc, Notion, Pages, VS Code and many more. Apps that do not expose their text through Accessibility may not work. Terminals are off by default, and you can turn Tabbit off for any app or website.

Not working in an app? Choose **Not working here?** from the Tabbit menu bar menu while you're in it, then copy the report or open it as a GitHub issue. [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md) lists the apps checked so far.
</details>

<details>
<summary><b>Why does it need Accessibility and Input Monitoring?</b></summary>
<br>
Tabbit has to see where your cursor is and what you just typed, and it has to insert the words you accept. macOS only allows that with these two permissions. Screen Recording is optional and only used if you turn on screen context.
</details>

<details>
<summary><b>Does it run on Intel Macs?</b></summary>
<br>
No. Tabbit needs Apple silicon (M1 or later). Running a language model on every keystroke is only fast enough on Apple's own chips.
</details>

<details>
<summary><b>How do I pause it?</b></summary>
<br>
Click the bunny in the menu bar. You can pause for a while, turn it off for the current app, or turn it off everywhere. You can also set a keyboard shortcut in Settings → Keyboard, or use the Shortcuts actions.
</details>

<details>
<summary><b>Will it slow down my Mac?</b></summary>
<br>
The recommended model needs about as much memory as its 3.4 GB download, and it only works while you type. Rewriting loads a second model for a few minutes. If memory is tight, pick Gemma 3 1B or Apple Intelligence.
</details>

## Roadmap

- [x] Signed, notarised releases with automatic updates through Sparkle
- [x] Suggestions in German, French, Italian and Spanish, with Swiss spelling
- [x] The app itself in German, French, Italian and Spanish
- [x] A writing style per app, so Messages can be casual and Mail can be professional
- [ ] An MLX backend next to llama.cpp

Have an idea? Open a [feature request](https://github.com/platret/tabbit/issues/new?template=feature_request.yml).

## Contributing

Bug reports, ideas and pull requests are all welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) to get set up, and please follow the [Code of Conduct](CODE_OF_CONDUCT.md). Found a security issue? See [SECURITY.md](SECURITY.md) and report it privately.

## Support Tabbit

Tabbit is free and stays free: nothing is locked behind a tip. If it saves you some typing and you want to say thanks, you can [buy me a coffee on Ko-fi](https://ko-fi.com/platret). A star on this repo or a good bug report helps just as much.

## Credits

Tabbit stands on the shoulders of these projects:

- [llama.cpp](https://github.com/ggml-org/llama.cpp) by ggml-org, MIT licence. Runs the models.
- [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) by Sindre Sorhus, MIT licence. Re-bindable shortcuts.
- [Sparkle](https://github.com/sparkle-project/Sparkle), MIT licence. App updates.
- [Gemma](https://ai.google.dev/gemma) by Google DeepMind. The recommended model, under the Gemma terms of use.
- Model files packaged as GGUF by [Unsloth](https://huggingface.co/unsloth) and [mradermacher](https://huggingface.co/mradermacher).

## License

Tabbit is released under the [MIT License](LICENSE). Models are downloaded separately and keep their own licences. Three animated components on the website are licensed from a third-party design library for use on the site only; they are not part of this repository or of the MIT licence.

<br>

<div align="center">
  <img src="docs/readme/icon-256.png" alt="Tabbit app icon" width="72">
  <br>
  <sub>Made by <a href="https://alexplatret.com">Alex Platret</a>. Hop in, the Tab key is waiting.</sub>
</div>
