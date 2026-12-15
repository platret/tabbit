# App compatibility

Tabbit reads and writes text fields through the macOS Accessibility API. How well that works depends on how an app
draws its text, so Tabbit sorts every app into one of three **families**:

- **native**: AppKit, SwiftUI, Mac Catalyst and most other apps. Text is read and written directly.
- **electron**: apps with Chromium built in (Electron, Microsoft's Edge WebView2, the Chromium Embedded Framework).
  Tabbit switches their accessibility on first, and their edits land a moment later.
- **chromiumBrowser**: Chrome and browsers built on Chromium. Like electron, plus Tabbit reads the page's address
  so blocked websites work.

Safari and Firefox are in the native family; Tabbit knows them as browsers by their bundle ID.

## Apps

Engine and family come from a read-only look at the apps installed on a test Mac (their `Contents/Frameworks` folder
and `Info.plist`). **checked** means tests prove the whole path for that kind of app; everything else is
**not yet checked** until someone runs the manual check below on it.

| App | Bundle ID | Engine | Tabbit family | Status |
|---|---|---|---|---|
| Slack | com.tinyspeck.slackmacgap | Electron | electron | not yet checked |
| Microsoft Teams | com.microsoft.teams2 | Edge WebView2 | electron | checked |
| Discord | com.hnc.Discord | Electron (no framework folder; found from Info.plist) | electron | not yet checked |
| WhatsApp | net.whatsapp.WhatsApp | Mac Catalyst | native | not yet checked |
| Notion | notion.id | Electron | electron | not yet checked |
| Obsidian | md.obsidian | Electron | electron | not yet checked |
| Figma | com.figma.Desktop | Electron | electron | not yet checked |
| Spotify | com.spotify.client | Chromium Embedded Framework | electron | not yet checked |
| Zoom | us.zoom.xos | AppKit (Chromium only in helper apps) | native | not yet checked |
| Outlook | com.microsoft.Outlook | AppKit (Microsoft Office) | native | not yet checked |
| Word | com.microsoft.Word | AppKit (Microsoft Office) | native | not yet checked |
| OneNote | com.microsoft.onenote.mac | AppKit, draws its own text | native (suggestions float under the line) | not yet checked |
| Mail | com.apple.mail | AppKit | native | not yet checked |
| Messages | com.apple.MobileSMS | Mac Catalyst | native | not yet checked |
| Notes | com.apple.Notes | AppKit | native | not yet checked |
| TextEdit | com.apple.TextEdit | AppKit | native | checked |
| Things | com.culturedcode.ThingsMac | AppKit | native | not yet checked |
| Safari | com.apple.Safari | WebKit | native (known browser) | not yet checked |
| Chrome | com.google.Chrome | Chromium | chromiumBrowser | not yet checked |
| Helium | net.imput.helium | Chromium | chromiumBrowser | not yet checked |
| Gmail in a browser | the browser's | the browser's | the browser's; mail.google.com can be blocked as a site | not yet checked |
| VS Code | com.microsoft.VSCode | Electron | electron | not yet checked |
| JetBrains IDEs | com.jetbrains.* | Java (JetBrains Runtime) | native (caret read one character at a time) | not yet checked |
| Telegram | ru.keepcoder.Telegram, org.telegram.desktop | AppKit; Qt for Telegram Desktop | native | not yet checked (not installed) |
| Signal | org.whispersystems.signal-desktop | Electron | electron | not yet checked (not installed) |

Why the two checked rows count: TextEdit is the pretend app the engine tests type into (`EngineHarness`), and its
native family is tested. Teams is detected from `MSWebView2.framework` (tested) and has worked since the 0.2.1 fix.

## How the family is detected

`AppCatalog.family` decides once per running app (`RunningAppRegistry` caches it). A known Chromium browser by
bundle ID comes first. Then a Chromium engine in `Contents/Frameworks` (`Electron Framework`, `MSWebView2` or
`Chromium Embedded Framework`) makes it electron. Apps that ship Electron without that folder still give it away in
`Info.plist`: the `ElectronAsarIntegrity` key or the `AtomApplication` principal class also mean electron (this is
how Discord is found). Last, an app that declares the Chromium extension file type (`org.chromium.extension`) is a
Chromium browser, so new browsers built on Chromium work before anyone lists them. Everything else is native.

## Manual check (for Alex)

Do this in each app you want to mark as checked. Use a draft, a note to yourself or a search box, and never send
anything.

1. Open the app and click into a text field (a message box, a note, a document).
2. Type a few words, for example "Thanks for the quick reply, I".
3. Wait a moment: grey ghost text should appear right at the caret (or in a small bubble under the line).
4. Press **Tab**: one word is taken.
5. Press **`** (the key left of 1; "<" on Swiss German keyboards): the rest is taken.
6. Press **Esc** right after: the last accept is undone.
7. Select a sentence and press **Option-`**: the rewrite panel opens. Close it without replacing anything.
8. Clear the text you typed.

What to note:

- Did ghost text show? Was it at the caret, or in a bubble, or somewhere off?
- Did Tab, ` and Esc each do the right thing, with nothing typed twice or lost?
- Anything odd: a slow field, a jumpy caret, a suggestion in a password field (should never happen).

If something is off, use **Not working here?** from the Tabbit menu bar menu while you are still in that app. It
makes a short report (versions, the app's family and a few yes/no checks, never your text) that you can copy or
open as a GitHub issue. Then set the row's status above to "checked" or add what you saw.
