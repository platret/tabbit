/**
 * /apps/: how Tabbit behaves in each kind of app, and what to do where it shows nothing.
 * Everything here comes from docs/COMPATIBILITY.md (keep the two in step), Tabbit/Input/AppCatalog.swift (the families,
 * and OneNote's bubble), Preferences.defaultBlockedApps (the terminals) and README "Privacy" (the report). The page
 * names no app as tested: COMPATIBILITY.md says which ones are.
 */
import { DocPage, DocTable } from "./DocPage";

const KINDS: [string, string, string][] = [
  ["Mac apps", "Mail, Notes, Messages, TextEdit, Word", "Grey words right at your cursor."],
  [
    "Apps built on web technology",
    "Slack, Teams, Discord, Notion, Obsidian, VS Code",
    "The same. Right after you open the app, the first suggestion can take a few seconds.",
  ],
  ["Browsers", "Safari, Chrome, Edge, Brave, Arc, Firefox", "Works in the text fields of web pages. You can turn Tabbit off for one website."],
  ["OneNote", "Draws its own text", "Suggestions show in a small bubble under the line."],
  ["Terminals", "Terminal, iTerm, Ghostty, Warp, kitty", "Off until you turn them on in Settings → Blocklist."],
];

/** Two columns, with the examples under the kind: three are too narrow on a phone. */
const ROWS = KINDS.map(([kind, examples, see]) => [
  <>
    {kind}
    <span className="doc__sub">{examples}</span>
  </>,
  see,
]);

export function AppsPage() {
  return (
    <DocPage
      label="Apps"
      title={
        <>
          <span className="doc__line">It works where you type.</span> <span className="doc__line">Mostly the same way.</span>
        </>
      }
      lead="Tabbit has no plugins and no list of supported apps. It reads the text field you are in through macOS, so what you see depends on how an app draws its text."
    >
      <h2>What to expect</h2>
      <DocTable caption="How suggestions look in each kind of app" head={["Kind of app", "What you see"]} rows={ROWS} />

      <h2>When the words show in a bubble</h2>
      <p>
        Some fields don&rsquo;t say exactly where the cursor is. Tabbit then shows the suggestion in a small bubble under the line, and Tab takes it as usual.
        To always get the bubble, choose it in Settings → General → Suggestion style.
      </p>

      <h2>When suggestions wait until you pause</h2>
      <p>
        If an app is slow to hand over its text, Tabbit waits until you stop typing for a moment, so it never holds up your keys. It goes back to normal
        when the app is quick again.
      </p>

      <h2>VS Code asks about a screen reader</h2>
      <p>
        VS Code can&rsquo;t tell Tabbit from a screen reader. If it asks whether you use one, answer No and the editor stays as it is. To never see the
        question, set <code>editor.accessibilitySupport</code> to <code>off</code> in VS Code&rsquo;s settings.
      </p>

      <h2>Where Tabbit stays out</h2>
      <p>
        Password fields are always skipped, and so are the one-time-code and card fields Tabbit recognises. You can turn it off for any app or website from
        the bunny&rsquo;s menu, or in Settings → Blocklist.
      </p>

      <h2 id="not-working">Nothing shows up in an app?</h2>
      <ol>
        <li>Try Notes or TextEdit. If it is quiet there too, a permission or the model is missing: see <a href="/start/#trouble-title">getting started</a>.</li>
        <li>Quit the other app and open it again. Some apps only share their text after a fresh start.</li>
        <li>
          Still nothing? Click into the text field, then choose &ldquo;Not working here?&rdquo; in the bunny&rsquo;s menu. It writes a report with versions, the
          app&rsquo;s name and a few checks, never your text. You can open it as a GitHub issue; Tabbit sends nothing by itself.
        </li>
      </ol>
    </DocPage>
  );
}
