/**
 * Section 5, #privacy: "Stays on your Mac". The page's one night ground.
 * A centred two-tone statement, four mono facts, then what runs it (the model picker, a dark Tabbit settings
 * window) and where it stays quiet (the blocklist). It ends on the stats float: a lighter card with counts-only
 * statistics and Construct Design `activity-heatmap` (components/design/ActivityHeatmap.tsx, installed with its
 * curl, tinted from --orange in Privacy.css). The card sits on the section's bottom edge and crosses into #faq.
 * Every number in it is sample data and the card says so.
 */
import { useEffect, useMemo, useRef, type CSSProperties } from "react";
import ActivityHeatmap from "../../components/design/ActivityHeatmap";
import { AppIcon } from "../components/Brand";
import { CheckGlyph } from "../components/icons";
import { SectionHead } from "../components/SectionHead";
import { MacWindow } from "../components/MacWindow";
import { useInView } from "../lib/motion";
import "./Privacy.css";

const FACTS: { k: string; v: string }[] = [
  { k: "Runs on the chip", v: "Apple silicon does the thinking. There is no GPU server somewhere else." },
  { k: "Held in memory", v: "Your sentence lives in memory while you write. What it saves is what you give it: your name, your About me details, learned words and phrases, shortcuts and settings, on this Mac." },
  { k: "Online only for two things", v: "To fetch the model you pick, and to check for updates: when it starts and once a day." },
  { k: "Open source", v: "Every line is on GitHub, so you can read exactly what it does." },
];

type Model = { name: string; note: string; state: "selected" | "download" | "downloading" | "system"; tag?: string };
const MODELS: Model[] = [
  { name: "Gemma 4 E2B", note: "On this Mac · llama.cpp", state: "selected", tag: "Recommended" },
  { name: "Gemma 4 E4B", note: "On this Mac · llama.cpp", state: "downloading" },
  { name: "Gemma 3", note: "On this Mac · llama.cpp", state: "download" },
  { name: "Qwen 3", note: "On this Mac · llama.cpp", state: "download" },
  { name: "Llama 3.1 8B", note: "On this Mac · llama.cpp", state: "download" },
  { name: "Apple Intelligence", note: "macOS 26 with Apple Intelligence on", state: "system" },
];

const SIDEBAR = ["General", "Statistics", "Models", "Keyboard", "Blocklist", "About"];

/* ---------- sample statistics (an example year, seeded so server and browser agree) ---------- */
const YEAR = 2026;
const TODAY = "2026-12-14";
const DAY = 864e5;

function sampleWords(): Record<string, number> {
  const out: Record<string, number> = {};
  const start = Date.UTC(YEAR, 0, 1);
  const end = Date.parse(`${TODAY}T00:00:00Z`);
  for (let t = start, i = 0; t <= end; t += DAY, i++) {
    const d = new Date(t);
    const dow = d.getUTCDay();
    const m = d.getUTCMonth();
    const n = Math.abs((Math.sin(i * 12.9898 + 78.233) * 43758.5453) % 1);
    const weekend = dow === 0 || dow === 6;
    // a writer's year: busy weekdays, quiet weekends, a slow start, a summer break, a busy autumn
    let v = weekend ? (n > 0.6 ? Math.round(10 + n * 50) : 0) : Math.round(40 + n * 180);
    if (m < 1) v = Math.round(v * 0.45);
    if (m === 7 && d.getUTCDate() >= 3 && d.getUTCDate() <= 21) v = 0;
    if (m >= 8 && m <= 10 && !weekend) v += Math.round(n * 90);
    if (n < 0.06 && !weekend) v = 0;
    if (m === 11 || (m === 10 && d.getUTCDate() >= 18)) v = Math.max(v, Math.round(12 + n * 40)); // a run going into December
    if (v > 0) out[d.toISOString().slice(0, 10)] = v;
  }
  return out;
}

function summarise(words: Record<string, number>) {
  const start = Date.UTC(YEAR, 0, 1);
  const end = Date.parse(`${TODAY}T00:00:00Z`);
  let total = 0;
  let run = 0;
  let longest = 0;
  for (let t = start; t <= end; t += DAY) {
    const c = words[new Date(t).toISOString().slice(0, 10)] ?? 0;
    total += c;
    run = c > 0 ? run + 1 : 0;
    longest = Math.max(longest, run);
  }
  let current = 0;
  for (let t = end; t >= start && (words[new Date(t).toISOString().slice(0, 10)] ?? 0) > 0; t -= DAY) current++;
  // sample assumption for the example: an accepted word saves about 1.5 s of typing
  const minutes = Math.round((total * 1.5) / 60);
  return { total, current, longest, hours: Math.floor(minutes / 60) };
}


export function Privacy() {
  const words = useMemo(sampleWords, []);
  const s = useMemo(() => summarise(words), [words]);
  const [modelsRef, modelsLive] = useInView<HTMLDivElement>();
  const scroller = useRef<HTMLDivElement>(null);

  // On narrow screens the calendar (not its heading or foot) scrolls sideways: start at the recent end.
  useEffect(() => {
    const el = scroller.current?.querySelector<HTMLElement>(".ahm-body");
    if (el && el.scrollWidth > el.clientWidth) el.scrollLeft = el.scrollWidth;
  }, []);

  // the other counts sit in the heatmap's foot as plain figures, next to its streak and best day
  const extra = (
    <>
      <span>
        Acceptance rate <b>36%</b>
      </span>
      <span>
        Time saved <b>{s.hours} h</b>
      </span>
    </>
  );

  return (
    <section id="privacy" className="section ground-night sheet-night privacy" aria-labelledby="privacy-title">
      <div className="wrap">
        <SectionHead
          id="privacy-title"
          align="center"
          title={["Nothing you type leaves your Mac."]}
          lead="No account, no analytics, no cloud. The model reads the sentence you are in, offers the next words, and lets them go. The words and phrases it learns stay on this Mac. There is no server to send them to."
          className="privacy__head"
        />

        <ul className="privacy__facts" aria-label="What Tabbit does with your text">
          {FACTS.map((f, i) => (
            <li key={f.k} data-reveal style={{ "--d": i } as CSSProperties}>
              <span className="privacy__fact-k">
                <CheckGlyph size={14} />
                {f.k}
              </span>
              <span className="privacy__fact-v">{f.v}</span>
            </li>
          ))}
        </ul>
        <p className="privacy__more" data-reveal>
          <a className="privacy__link" href="/privacy/">
            Everything Tabbit reads, keeps and sends
          </a>
        </p>

        <div className="privacy__pair">
          {/* ---------- what runs it ---------- */}
          <div className="privacy__block privacy__block--models">
            <div className="privacy__copy" data-reveal>
              <h3 className="h3 privacy__h3">Pick the model. It runs right here.</h3>
              <p>Gemma 4 E2B is where we'd start. Larger models think a little harder and ask more of your Mac. Apple Intelligence works too on macOS 26.</p>
              <p>Works with Ollama and LM Studio. Tabbit only talks to them on this Mac.</p>
              <p>
                <a className="privacy__link" href="/models/">
                  Every model, its size, and how to set up Ollama or LM Studio
                </a>
              </p>
            </div>
            <p className="sr-only">
              Illustration of Tabbit's model settings. Models offered: Gemma 4 E2B (recommended and selected), Gemma 4 E4B, Gemma 3, Qwen 3 and Llama 3.1 8B, all running
              on your Mac through llama.cpp, plus Apple Intelligence, which needs macOS 26 with Apple Intelligence turned on. Models you run in Ollama or LM Studio work too, reached only on
              this Mac.
            </p>
            <div ref={modelsRef} className={`privacy__shot${modelsLive ? " is-live" : ""}`} aria-hidden="true" data-reveal style={{ "--d": 1 } as CSSProperties}>
              <MacWindow
                tone="dark"
                title="Models"
                className="pv-win"
                sidebar={
                  <div className="pv-side">
                    <div className="pv-side__app">
                      <AppIcon size={30} />
                      <span>
                        <b>Tabbit</b>
                        <small>
                          <i className="pv-dot" /> On · this Mac
                        </small>
                      </span>
                    </div>
                    <ul>
                      {SIDEBAR.map((n) => (
                        <li key={n} className={n === "Models" ? "is-on" : undefined}>
                          {n}
                        </li>
                      ))}
                    </ul>
                  </div>
                }
              >
                <div className="pv-pane">
                  <div className="pv-group">
                    <div className="pv-row pv-row--plain">
                      <span className="pv-row__text">
                        <b>Runs on</b>
                        <small>Where suggestions come from</small>
                      </span>
                      <span className="pv-select">This Mac</span>
                    </div>
                  </div>
                  <p className="pv-caption">Models</p>
                  <ul className="pv-group pv-models">
                    {MODELS.map((m) => (
                      <li key={m.name} className={`pv-row pv-model pv-model--${m.state}`}>
                        <span className="pv-radio" />
                        <span className="pv-row__text">
                          <b>
                            {m.name}
                            {m.tag ? <em className="pv-tag">{m.tag}</em> : null}
                          </b>
                          <small>{m.note}</small>
                          {m.state === "downloading" ? (
                            <span className="pv-bar">
                              <i />
                            </span>
                          ) : null}
                        </span>
                        <span className="pv-action">
                          {m.state === "selected" ? "Selected" : m.state === "downloading" ? "Downloading" : m.state === "system" ? "Built in" : <span className="pv-btn">Download</span>}
                        </span>
                      </li>
                    ))}
                  </ul>
                </div>
              </MacWindow>
            </div>
          </div>

          {/* ---------- where it stays quiet ---------- */}
          <div className="privacy__block privacy__block--block">
            <div className="privacy__copy" data-reveal>
              <h3 className="h3 privacy__h3">Say where it stays quiet.</h3>
              <p>Switch Tabbit off for any app or site from the menu bar. A few places it never touches at all.</p>
            </div>
            <p className="sr-only">
              Illustration of Tabbit's blocklist. Password fields are always off, and so are fields Tabbit recognises as one-time-code or card fields. Terminals such as Terminal, iTerm and Warp are off by default.
              You can add your own apps and websites, for example a banking site.
            </p>
            <div className="privacy__shot" aria-hidden="true" data-reveal style={{ "--d": 2 } as CSSProperties}>
              <MacWindow tone="dark" title="Blocklist" className="pv-win">
                <div className="pv-pane">
                  <div className="pv-group">
                    <div className="pv-row">
                      <span className="pv-ico pv-ico--lock">
                        <LockGlyph />
                      </span>
                      <span className="pv-row__text">
                        <b>Password, one-time-code and card fields</b>
                        <small>Tabbit skips every one it recognises</small>
                      </span>
                      <span className="pv-pill">Always off</span>
                    </div>
                  </div>

                  <p className="pv-caption">
                    Apps <span>Terminals: off by default</span>
                  </p>
                  <ul className="pv-group">
                    {[
                      ["Terminal", "com.apple.Terminal"],
                      ["iTerm", "com.googlecode.iterm2"],
                      ["Warp", "dev.warp.Warp-Stable"],
                    ].map(([n, id]) => (
                      <li key={n} className="pv-row">
                        <span className="pv-ico">
                          <PromptGlyph />
                        </span>
                        <span className="pv-row__text">
                          <b>{n}</b>
                          <small className="pv-mono">{id}</small>
                        </span>
                        <span className="pv-off">Off</span>
                      </li>
                    ))}
                  </ul>

                  <p className="pv-caption">Sites</p>
                  <ul className="pv-group">
                    <li className="pv-row">
                      <span className="pv-ico">
                        <GlobeGlyph />
                      </span>
                      <span className="pv-row__text">
                        <b>yourbank.example</b>
                        <small>Added from the menu bar</small>
                      </span>
                      <span className="pv-off">Off</span>
                    </li>
                  </ul>
                  <span className="pv-add">
                    <PlusGlyph /> Add app or site
                  </span>
                </div>
              </MacWindow>
            </div>
          </div>
        </div>
      </div>

      {/* ---------- the stats float: lighter card on the bottom edge, crossing into #faq ---------- */}
      <div className="wrap privacy__float-wrap">
        <figure className="privacy__stats" data-reveal>
          <div className="pv-stats__head">
            <div>
              <p className="pv-example">
                <span>Example</span> Sample data, not real numbers
              </p>
              <h3 id="privacy-stats-title" className="h3 privacy__h3 pv-stats__title">
                Counts, never words.
              </h3>
              <p className="pv-stats__lead">Tabbit keeps tallies on your Mac: how many words you took, how often, and how much typing you skipped. Here is what a year could look like.</p>
            </div>
          </div>
          <div className="pv-heat" ref={scroller}>
            <ActivityHeatmap counts={words} year={YEAR} today={TODAY} tone="var(--orange)" noun="accepted words" sound={false} extra={extra} monthKeys={false} />
          </div>
          <figcaption className="sr-only">
            Example statistics with sample data: {s.total.toLocaleString("en-US")} accepted words in {YEAR}, a 36% acceptance rate, about {s.hours} hours of typing saved, and a
            calendar of accepted words per day.
          </figcaption>
        </figure>
      </div>
    </section>
  );
}

/* small glyphs for the mockups (decorative, inside aria-hidden) */
function LockGlyph() {
  return (
    <svg viewBox="0 0 16 16" width="14" height="14" fill="none" stroke="currentColor" strokeWidth="1.5" strokeLinecap="round" strokeLinejoin="round">
      <rect x="3.5" y="7" width="9" height="6.5" rx="1.6" />
      <path d="M5.5 7V5.2a2.5 2.5 0 0 1 5 0V7" />
    </svg>
  );
}
function PromptGlyph() {
  return (
    <svg viewBox="0 0 16 16" width="14" height="14" fill="none" stroke="currentColor" strokeWidth="1.5" strokeLinecap="round" strokeLinejoin="round">
      <path d="M3.5 5l3 3-3 3M8.5 11.5h4" />
    </svg>
  );
}
function GlobeGlyph() {
  return (
    <svg viewBox="0 0 16 16" width="14" height="14" fill="none" stroke="currentColor" strokeWidth="1.4">
      <circle cx="8" cy="8" r="5.6" />
      <path d="M2.4 8h11.2M8 2.4c1.6 1.6 2.4 3.5 2.4 5.6S9.6 12 8 13.6C6.4 12 5.6 10.1 5.6 8S6.4 4 8 2.4z" />
    </svg>
  );
}
function PlusGlyph() {
  return (
    <svg viewBox="0 0 16 16" width="12" height="12" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round">
      <path d="M8 3.5v9M3.5 8h9" />
    </svg>
  );
}
