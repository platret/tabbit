/**
 * /shortcuts/: "Keys and shortcuts."
 * Sources: Tabbit/Core/Preferences.swift (Tab, grave, Esc defaults; Esc only acts while there is something to undo),
 * README "Keyboard"; KeyboardPage.swift (toggle keys); Tabbit/Rewrite/RewriteTone.swift (tones, number keys 1-7);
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
  ["Get Today’s Tabbit Stats", "Words accepted, acceptance rate and time saved today"],
  ["Open Tabbit Settings", "Opens the settings window"],
];

export function ShortcutsPage() {
  return (
    <DocPage
      label="Keys and shortcuts"
      title="Keys and shortcuts."
      lead="Tabbit works from the keyboard. These are the default keys, and you can change every one of them in Settings → Keyboard."
    >
      <h2>The four keys</h2>
      <DocTable
        caption="Tabbit's default keys"
        head={["Key", "What it does"]}
        rows={[
          [<Keycap key="k" size="sm" label="Tab" ariaLabel="Tab" />, "Takes the next word."],
          [
            <span key="k" className="doc__keys">
              <Keycap size="sm" label="`" ariaLabel="Backtick" /> backtick
            </span>,
            "Takes the whole suggestion. On US keyboards it is left of 1. On ISO keyboards, such as Swiss German, it is the < key next to the left Shift key.",
          ],
          [
            <span key="k" className="doc__keys">
              <Keycap size="sm" label="⌥" ariaLabel="Option" />
              <Keycap size="sm" label="`" ariaLabel="backtick" />
            </span>,
            "Rewrites the selected text in another tone.",
          ],
          [
            <Keycap key="k" size="sm" label="Esc" ariaLabel="Escape" />,
            "Takes back what you just accepted. Only right after you accept; at any other time Esc does what it always does.",
          ],
        ]}
      />
      <p>In Settings → Keyboard you can also add keys that turn suggestions on and off, everywhere or only in the current app.</p>

      <h2>Rewrite a selection</h2>
      <p>
        Select text in any app and press Option-backtick. Pick a tone: Professional, Casual, Friendly, Shorter, Longer, Fix grammar or Simplify, or write
        your own instruction. The number keys 1 to 7 pick a tone. The same model on your Mac does the rewrite.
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
