/**
 * Section 2, "Works where you already write". A calm, still wall of the apps people write in, each shown with its
 * current macOS icon (exported from the apps' own bundles, light style) and its name in mono underneath. Only the
 * tile under the pointer lights (a pale pad and a 2px lift). The icons only say where Tabbit runs; nothing implies a
 * partnership. Terminals sit apart, greyed and slashed, under "off by default".
 */
import type { CSSProperties } from "react";
import { SectionHead } from "../components/SectionHead";
import "./AppWall.css";

/** `tile`: the bundle ships an old edge-to-edge icon, so it sits on a white macOS squircle like the rest. */
type App = { name: string; icon: string; tile?: boolean };

const APPS: App[] = [
  { name: "Mail", icon: "mail" },
  { name: "Messages", icon: "messages" },
  { name: "Notes", icon: "notes" },
  { name: "Safari", icon: "safari" },
  { name: "Chrome", icon: "chrome" },
  { name: "Slack", icon: "slack" },
  { name: "Teams", icon: "teams" },
  { name: "WhatsApp", icon: "whatsapp" },
  { name: "Discord", icon: "discord" },
  { name: "Outlook", icon: "outlook" },
  { name: "Claude", icon: "claude" },
  { name: "ChatGPT", icon: "chatgpt" },
  { name: "Notion", icon: "notion", tile: true },
  { name: "Obsidian", icon: "obsidian" },
  { name: "Word", icon: "word" },
  { name: "Figma", icon: "figma" },
];

const OFF: App[] = [
  { name: "Terminal", icon: "terminal" },
  { name: "Ghostty", icon: "ghostty" },
];

function AppIcon({ app }: { app: App }) {
  return (
    <span className={`apps__icon${app.tile ? " apps__icon--tile" : ""}`}>
      <picture>
        <source srcSet={`/app-icons/${app.icon}.webp`} type="image/webp" />
        <img src={`/app-icons/${app.icon}.png`} alt="" width={160} height={160} loading="lazy" decoding="async" />
      </picture>
    </span>
  );
}

export function AppWall() {
  return (
    <section id="apps" className="section ground-paper sheet" aria-labelledby="apps-title">
      <div className="wrap">
        <SectionHead
          id="apps-title"
          align="center"
          eyebrow="Any app with a text field"
          title={["Works where you already write."]}
          lead="No plugins and no list of supported apps. Tabbit follows your text cursor, so if you can type there, the grey words turn up there too."
        />

        <div className="apps" data-reveal style={{ "--d": 3 } as CSSProperties}>
          <ul className="apps__wall" aria-label="Some of the apps Tabbit works in">
            {APPS.map((a) => (
              <li key={a.name} className="apps__cell">
                <span className="apps__pad" aria-hidden="true" />
                <AppIcon app={a} />
                <span className="apps__name">{a.name}</span>
              </li>
            ))}
          </ul>

          <div className="apps__foot">
            <p className="apps__more">
              <i className="apps__caret" aria-hidden="true" />
              and every other place you type
            </p>

            <div className="apps__off">
              <ul className="apps__offlist" aria-label="Terminals, off by default">
                {OFF.map((a) => (
                  <li key={a.name} className="apps__cell apps__cell--off">
                    <AppIcon app={a} />
                    <span className="apps__name">{a.name}</span>
                  </li>
                ))}
              </ul>
              <p className="label apps__offlabel" aria-hidden="true">
                <i />
                off by default
              </p>
            </div>
          </div>
        </div>

        <p className="apps__note" data-reveal style={{ "--d": 4 } as CSSProperties}>
          Password fields are always skipped, and so are the one-time-code and card fields Tabbit recognises.{" "}
          <a href="/apps/">What to expect in each app</a>
        </p>
        <p className="apps__legal">App names and icons belong to their owners and are shown only to say where Tabbit runs.</p>
      </div>
    </section>
  );
}
