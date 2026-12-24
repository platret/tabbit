/**
 * /shortcuts/: "Keys and shortcuts."
 * Sources: Tabbit/Core/Preferences.swift (Tab, grave, Esc defaults; Esc only acts while there is something to undo),
 * README "Keyboard"; KeyboardPage.swift (toggle keys, "Accept with arrow keys"); Tabbit/Rewrite/RewriteTone.swift (tones,
 * number keys 1-7, Translate on 8 and its languages); AboutMePage.swift and release notes 0.4.0 (About me, Translate);
 * README "Everything else" and TextShortcut.swift (text shortcuts, {date} and {time}); Tabbit/Intents/TabbitIntents.swift
 * and TabbitShortcuts.swift (action titles and phrases); Tabbit/UI/MenuBar/MenuBarMenu.swift (the whole menu: no model
 * switching there).
 */
import { Keycap } from "../components/Keycap";
import { DocPage, DocTable } from "./DocPage";

const ACTIONS: [string, string][] = [
  ["Toggle Tabbit", "Turns suggestions on or off"],
  ["Pause Tabbit / Resume Tabbit", "Pauses or resumes suggestions"],
  ["Pause Tabbit for a While", "Pauses for a number of minutes, then comes back on its own"],
  ["Disable Tabbit for an App", "Adds an app to the blocklist"],
  ["Enable Tabbit for an App", "Takes an app off the blocklist"],
  ["Rewrite Text with Tabbit", "Rewrites any text in a tone"],
  ["Translate Text with Tabbit", "Translates any text into English, German, French, Italian or Spanish"],
  ["Get Today’s Tabbit Stats", "Words accepted, acceptance rate and time saved today"],
  ["Open Tabbit Settings", "Opens the settings window"],
];

/** The caps of one key or combination, and its name in words where the cap shows only a sign. */
function Keys({ caps, name }: { caps: string[]; name?: string }) {
  return (
    <span className="doc__keys">
      <span className="doc__caps" aria-hidden={name ? true : undefined}>
        {caps.map((c) => (
          <Keycap key={c} label={c} className={c.length === 1 ? "doc__sign" : ""} />
        ))}
      </span>
      {name ? <span>{name}</span> : null}
    </span>
  );
}

export function ShortcutsPage() {
  return (
    <DocPage
      label="Keys and shortcuts"
      title="Keys and shortcuts."
      lead="Tabbit works from the keyboard. These are the default keys. You can change them in Settings → Keyboard, and switch the arrow keys off there."
    >
      <h2>The keys</h2>
      <DocTable
        caption="Tabbit's default keys"
        head={["Key", "What it does"]}
        rows={[
          [<Keys key="k" caps={["Tab"]} />, "Takes the next word."],
          [
            <Keys key="k" caps={["`"]} name="Backtick" />,
            "Takes the whole suggestion. On US keyboards it is left of 1. On ISO keyboards, such as Swiss German, it is the < key next to the left Shift key.",
          ],
          [<Keys key="k" caps={["→"]} name="Right arrow" />, "Takes the rest of the sentence, when the suggestion is at the end of a line."],
          [
            <Keys key="k" caps={["⌥", "→"]} name="Option + right arrow" />,
            "Takes the next word, when the suggestion is at the end of a line. Handy where Tab moves to the next field.",
          ],
          [<Keys key="k" caps={["⌥", "`"]} name="Option + backtick" />, "Rewrites the selected text in another tone, or translates it."],
          [
            <Keys key="k" caps={["Esc"]} />,
            "Takes back what you just accepted. Only right after you accept; at any other time Esc does what it always does.",
          ],
        ]}
      />
      <p>In Settings → Keyboard you can also add keys that turn suggestions on and off, everywhere or only in the current app.</p>

      <h2>Rewrite or translate a selection</h2>
      <p>
        Select text in any app and press Option-backtick. Pick a tone: Professional, Casual, Friendly, Shorter, Longer, Fix grammar or Simplify, or write
        your own instruction. The number keys 1 to 7 pick a tone. The same model on your Mac does the rewrite.
      </p>
      <p>
        Or choose Translate, key 8, and then a language: English, Deutsch, Français, Italiano or Español. The language you used last comes first, and
        German follows your Swiss spelling setting.
      </p>

      <h2>About me</h2>
      <p>
        Add your email, phone, address and work details in Settings → About me. When a form asks for one, or you write &ldquo;my email is&rdquo;, it shows
        in grey, and nothing is typed until you accept. It works with no model, and never in password, payment or search fields. Your details stay on this
        Mac and are never sent to the model.
      </p>

      <h2>Text shortcuts</h2>
      <p>
        Type a short trigger like <code>;addr</code> and press Tab, and Tabbit puts in your own text: your address, a sign-off, anything you type often.{" "}
        <code>{"{date}"}</code> and <code>{"{time}"}</code> fill in today&rsquo;s date and the time. Set them up in Settings → Shortcuts.
      </p>
      <p>Text shortcuts work without a model and never in password fields. Your list of shortcuts is never sent to the model or learned from.</p>

      <h2>Shortcuts app, Spotlight and Siri</h2>
      <p>
        Tabbit adds these actions to the Shortcuts app, Spotlight and Siri, with nothing to set up. You can say, for example, &ldquo;Pause Tabbit&rdquo;.
      </p>
      <DocTable caption="Tabbit's actions in Shortcuts, Spotlight and Siri" head={["Action", "What it does"]} rows={ACTIONS} />

      <h2>From the menu bar</h2>
      <p>
        Click the bunny in the menu bar to pause for a while, turn Tabbit off for this app, this website or everywhere, report an app where it
        doesn&rsquo;t work, or check for updates. It also shows how many words Tabbit wrote for you today.
      </p>
    </DocPage>
  );
}
