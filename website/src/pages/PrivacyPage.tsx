/**
 * /privacy/: "What Tabbit reads, keeps and sends." README "Privacy" and "Permissions", spelled out on a page of its own.
 * Sources, section by section (keep them in step when the app changes):
 *   Short version         README "Privacy"
 *   Reads                 README "Permissions"; Tabbit/Context/ContextService.swift, ContextAssembler.swift;
 *                         Settings → General "Use the web page" / "Use what's on screen" (GeneralPage.swift; both on by
 *                         default in Preferences.swift, screen text only with Screen Recording); the page's host
 *                         (AXFocusReader.swift kAXURLAttribute → host only; Preferences.isBlocked(host:),
 *                         WritingStyleResolver sites, ContextAssembler "Page:");
 *                         Settings → General "Use recent clipboard text" (off by default in Preferences.swift;
 *                         Tabbit/Context/ClipboardContext.swift: five minutes, 300 characters, what is skipped)
 *                         text below the cursor: ContextAssembler.adding(textBelowCaret:), ModelCatalog.modelsReadingBelowCaret,
 *                         TextWindow.defaultMaxAfter (1,000 characters)
 *   Inserting             Tabbit/Input/AXTextInserter.swift and InsertionPolicy.swift (Accessibility edit, typed key
 *                         events, or ⌘V with the clipboard saved, marked transient and restored after 0.5 s);
 *                         Tabbit/Rewrite/RewriteSelectionCopier.swift (⌘C when an app doesn't expose the selection)
 *   Never reads           Tabbit/Input/SecureFieldDetector.swift (secure text fields for certain; one-time-code and
 *                         card fields by keywords, so "recognises"); Preferences.defaultBlockedApps; README "Blocklist"
 *   Keeps                 README "Privacy"; GeneralPage.swift (learned words, phrases, "Learn my phrases");
 *                         AboutMePage.swift (the name and the About me details); RewritePreset.swift (rewrite presets);
 *                         Preferences.swift (blockedApps, blockedSites, other settings); SettingsNavigation.swift
 *                         (pages); ModelsPage.swift
 *   Settings file         Tabbit/Core/SettingsFile.swift (every field in it, and what stays on the Mac);
 *                         SettingsFileSection.swift (Save…, Load…, Add or Replace)
 *   Online                README "Privacy" and "Install"; ModelCatalog.swift (Hugging Face); Info.plist (Sparkle feed);
 *                         Updater.swift (a check at launch and Sparkle's own every four hours while it runs)
 *   Ollama and LM Studio  README "Ollama and LM Studio"; LocalServerAddress.swift; LocalServerTransport.swift
 *   Reports               README "Privacy"; MenuBarMenu.swift ("Not working here?"); Tabbit/Checkup/CrashReport.swift (macOS's
 *                         own crash log, read when the report opens: the day, versions, kind and place, 14 days back)
 */
import { GITHUB_URL, LICENSE_URL, NEW_TAB } from "../lib/links";
import { DocPage, DocTable } from "./DocPage";

export function PrivacyPage() {
  return (
    <DocPage
      label="Privacy in detail"
      title="What Tabbit reads, keeps and sends."
      lead="Tabbit is a free AI autocomplete for Mac, and its model runs on your Mac. This page lists what it reads while you type, what it keeps, and every reason it goes online. The code is on GitHub if you would rather check for yourself."
    >
      <h2>The short version</h2>
      <ul>
        <li>What you type never leaves your Mac.</li>
        <li>No account, no analytics, no telemetry.</li>
        <li>Tabbit goes online for two things only: downloading the model you pick, and checking for updates.</li>
      </ul>

      <h2>What it reads while you type</h2>
      <ul>
        <li>
          The text field you are in, and where your cursor is. Tabbit reads them through the macOS Accessibility API. With Gemma 4 E2B Base and Gemma 4
          E2B, the text below your cursor in the same field, such as the mail you are answering, goes to the model too: up to about 1,000 characters.
        </li>
        <li>Your keystrokes, so it knows when you type and when you press Tab. That is what Input Monitoring is for.</li>
        <li>The name of the app and the title of its window.</li>
        <li>
          In browsers, the address of the page you are on. Tabbit uses only the site&rsquo;s name, such as <code>example.com</code>: for your website
          blocklist, for the writing style, and as a hint for the model.
        </li>
        <li>
          In browsers and web apps, the text around the field, such as the post you are replying to. This is on by default. Turn it off in Settings →
          General → Use the web page.
        </li>
        <li>
          The text in the window you are writing in, but only if you allow Screen Recording for Tabbit. It is read on your Mac with on-device text
          recognition, kept in memory and never saved. Turn it off in Settings → General → Use what&rsquo;s on screen.
        </li>
        <li>
          Text you copied in the last five minutes, but only if you turn on Settings → General → Use recent clipboard text. It is off by default. The
          start of it, up to about 300 characters, goes to the model as a hint. Tabbit keeps no clipboard history. It skips files, anything a password
          manager marks as secret, copies made in an app on your blocklist, and a code, link or random-looking password copied on its own. It can&rsquo;t spot a
          password made of ordinary letters or words or a secret inside a longer text, or tell which website a copy came from, so a
          copied secret can show up in a suggestion.
        </li>
      </ul>
      <p>All of this is held in memory while you write, and let go.</p>

      <h2>How accepted words go in</h2>
      <p>
        Words you accept go in through the Accessibility API too, or are typed as key presses. When neither works, and for text with line breaks in
        Chrome-based browsers and apps like Slack, Tabbit pastes it: the text sits on your clipboard for half a second, marked so that clipboard managers
        can skip it, and then your own clipboard comes back. To rewrite a selection that an app doesn&rsquo;t share through Accessibility, Tabbit copies it
        with ⌘C, reads it, and then puts your clipboard back. If Tabbit can&rsquo;t read your clipboard, it couldn&rsquo;t put it back, so it leaves it
        alone and doesn&rsquo;t paste or copy.
      </p>

      <h2>What it never reads</h2>
      <ul>
        <li>Password fields, and fields Tabbit recognises as one-time-code or card-number fields. It never reads or suggests in them.</li>
        <li>Terminals. Terminal, iTerm, Ghostty, Warp and kitty are off by default.</li>
        <li>Any app or website you switch Tabbit off for, from the menu bar or in Settings → Blocklist. Nothing is learned there either.</li>
      </ul>

      <h2>What it keeps on your Mac</h2>
      <DocTable
        caption="What Tabbit keeps on your Mac, and where to see or delete it"
        head={["What", "Where to see or delete it"]}
        rows={[
          ["Words and phrases it learned from you, like names, terms and sentences you repeat", "Settings → General. Phrase learning can be switched off there."],
          ["Words and phrases you added yourself", "Settings → General"],
          ["Your name, if you gave one. It is used for greetings and sign-offs in suggestions.", "Settings → About me"],
          [
            "The details you enter in About me: your email, phone, address and work details. The About me details are never sent to the model. Once you accept one, it is part of your text like anything you type.",
            "Settings → About me",
          ],
          ["Your text shortcuts. They are never sent to the model or learned from.", "Settings → Shortcuts"],
          [
            "Your rewrite presets: their names and prompts. A prompt goes to the model on your Mac when you pick the preset. Presets are never learned from, and the text you select is never saved.",
            "Settings → Rewrite",
          ],
          [
            "The writing style you picked for an app or a website. Only the app, or the website address you typed, and the style are stored. Tabbit keeps no list of the sites you visit.",
            "Settings → Style",
          ],
          [
            "The instructions you wrote about yourself and how you write, for all apps or for one. They go to the model on your Mac with each suggestion, and are never learned from or put in a report.",
            "Settings → Style",
          ],
          ["Statistics: counts and app names, never your text", "Settings → Statistics"],
          ["The apps and websites you switched Tabbit off for, and the apps you picked if it should suggest only there", "Settings → Blocklist"],
          ["The models you downloaded", "Settings → Models"],
          [
            "The process number and start time of open apps like VS Code that Tabbit already asked for access to their text. App names are not stored.",
            "No setting. An app that has quit is removed when Tabbit asks the next one.",
          ],
          ["Your other settings, such as your keys, the model you picked and the Ollama or LM Studio address", "Settings"],
        ]}
      />
      <p>The language you write in is worked out on your Mac and never saved.</p>

      <h2>The settings file</h2>
      <p>
        To move to another Mac or keep a copy, you can save your settings to a file in Settings → General → Settings file. Tabbit writes this file only when
        you choose Save, puts it where you say, and never sends it anywhere.
      </p>
      <ul>
        <li>
          <strong>In the file:</strong> your name and About me details, learned and added words and phrases, text shortcuts, rewrite presets, writing styles and
          instructions, your lists of apps and websites, your keys, and your switches.
        </li>
        <li>
          <strong>Not in the file:</strong> your statistics, the models and which one you picked, the Ollama or LM Studio address, and the macOS permissions.
        </li>
      </ul>
      <p>The file is plain text, so anyone who opens it can read your details. Keep it to yourself, and delete it when you no longer need it.</p>

      <h2>When it goes online</h2>
      <p>For two things only, and neither request contains anything you typed:</p>
      <ol>
        <li>To download the model you pick, from Hugging Face.</li>
        <li>To check for a new version, from GitHub: when it starts and every four hours while it runs. You can also choose Check for Updates in the menu bar.</li>
      </ol>
      <p>Apple Intelligence uses Apple&rsquo;s on-device model, so there is nothing for Tabbit to download.</p>

      <h2>Ollama and LM Studio</h2>
      <p>
        If you pick Ollama or LM Studio, Tabbit sends your text to that app on this Mac and nowhere else. The address has to be <code>localhost</code>,{" "}
        <code>127.0.0.1</code> or <code>[::1]</code>. Tabbit refuses any other address, never follows a redirect and does not go through a proxy. It also
        hides and refuses Ollama&rsquo;s cloud models, because Ollama would pass your text on to its cloud. One thing Tabbit can&rsquo;t see: if you link
        devices with LM Link in LM Studio, a model on another device looks local, so pick one that is loaded on this Mac.
      </p>
      <p>
        Setup for both is on the <a href="/models/">models page</a>.
      </p>

      <h2>Permissions</h2>
      <DocTable
        caption="The macOS permissions Tabbit asks for"
        head={["Permission", "Needed", "Why"]}
        rows={[
          ["Accessibility", "Required", "To read the text field you are typing in, find the cursor, and insert accepted words."],
          ["Input Monitoring", "Required", "To notice when you type and when you press Tab, in every app."],
          ["Screen Recording", "Optional", "Only for “Use what’s on screen”. On-screen text is read in memory, never saved or sent."],
        ]}
      />

      <h2>Bug reports</h2>
      <p>
        &ldquo;Not working here?&rdquo; in the menu bar makes a report with versions, the app&rsquo;s name, yes/no checks, how looking for
        the text cursor went (box sizes and error codes), how the last suggestion ended and how fast the last ones were, never
        your text. Tabbit sends nothing itself: you copy the report, or open it as a GitHub issue in your browser and edit it
        before you submit.
      </p>
      <p>
        If Tabbit crashed in the last 14 days, the report also says on which day, in which version, what kind of crash it was and where in the code it
        happened. Tabbit takes this from the crash log macOS keeps on your Mac, and looks there only when you open the report. It leaves out the
        messages in that log, because they can quote text.
      </p>

      <h2>This website</h2>
      <p>This website counts visits with Cloudflare Web Analytics, without cookies. The app itself sends no analytics.</p>

      <h2>Check it yourself</h2>
      <p>
        Tabbit is open source under the{" "}
        <a href={LICENSE_URL} {...NEW_TAB}>
          MIT license
        </a>
        .{" "}
        <a href={GITHUB_URL} {...NEW_TAB}>
          Read the code on GitHub
        </a>
        , or build it yourself. Release builds are signed with an Apple Developer ID and notarised by Apple.
      </p>
    </DocPage>
  );
}
