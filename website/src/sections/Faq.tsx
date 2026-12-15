/**
 * #faq: "Questions". The last doubts, answered plainly. Native <details>, so every answer is in
 * the server render, opens with the keyboard and works without JavaScript. Two independent columns on desktop
 * (opening one never shifts the other), one column on phones. Hand-built: a list is right when the content is a list.
 */
import type { CSSProperties, ReactNode } from "react";
import { SectionHead } from "../components/SectionHead";
import { BREW_CMD, GITHUB_URL, ISSUES_URL, LICENSE_URL, NEW_TAB } from "../lib/links";
import "./Faq.css";

type QA = { q: string; a: ReactNode };

const QUESTIONS: QA[] = [
  {
    q: "Is it really free?",
    a: (
      <>
        <p>
          Yes, all of it. Tabbit is open source under the <a href={LICENSE_URL} {...NEW_TAB}>MIT license</a>. There is no paid tier, no trial and no
          word limit, so there is nothing to upgrade to.
        </p>
      </>
    ),
  },
  {
    q: "What Mac do I need?",
    a: (
      <p>
        A Mac with Apple silicon (M1 or newer) on macOS 14 Sonoma or later. The model runs on your own chip, so Intel Macs are not supported.
      </p>
    ),
  },
  {
    q: "Which AI model does it use?",
    a: (
      <>
        <p>
          Gemma 4 E2B out of the box. It is quick and light, and it is the one we recommend. In settings you can switch to Gemma 4 E4B, Gemma 3,
          Qwen 3 or Llama 3.1 8B, all running locally through llama.cpp.
        </p>
        <p>On macOS 26 with Apple Intelligence turned on, you can use Apple&rsquo;s on-device model instead.</p>
        <p>Works with Ollama and LM Studio. Tabbit only talks to them on this Mac, and it won&rsquo;t use Ollama&rsquo;s cloud models.</p>
      </>
    ),
  },
  {
    q: "Where does my typing go?",
    a: (
      <p>
        Nowhere. Suggestions are made on your Mac, and your text is only held in memory while you write. The only text kept is the words and phrases
        Tabbit has learned or you added, and the text shortcuts you set up, stored on this Mac, and you can see and delete them in Settings. There is no account and no analytics,
        and statistics are counts only. Tabbit goes online for two things: downloading the model you pick, and checking for updates.
      </p>
    ),
  },
  {
    q: "Which apps does it work in?",
    a: (
      <p>
        Nearly any place you type: Mail, Messages, Slack, Notes, Teams, Outlook, your browser, chat apps and the rest. Terminals are off
        by default, and you can add your own exceptions.
      </p>
    ),
  },
  {
    q: "Can I keep it out of one app?",
    a: (
      <p>
        Yes, or out of one website. Open Tabbit in the menu bar to pause it, or switch it off for the app or site you are in. Everything you have switched off
        lives in one blocklist in settings, where you can add or remove more.
      </p>
    ),
  },
  {
    q: "What does it download?",
    a: (
      <p>
        The app itself, then the one model you choose on first launch. The model is the big part. Lighter models download quicker and
        leave more memory free, and you can switch whenever you like in settings.
      </p>
    ),
  },
  {
    q: "Is it signed?",
    a: (
      <p>
        Yes. Tabbit is signed with an Apple Developer ID and notarised by Apple, so it opens like any other Mac app. The{" "}
        <a href={GITHUB_URL} {...NEW_TAB}>source is on GitHub</a> if you would rather read it first, or build it yourself.
      </p>
    ),
  },
  {
    q: "How do I install and update it?",
    a: (
      <>
        <p>
          Download Tabbit.dmg and drag Tabbit to Applications. Or, with Homebrew: <code>{BREW_CMD}</code>
        </p>
        <p>
          Tabbit updates itself. It looks for a new version each time it starts, and installs it in place when you say yes. You can also choose Check for
          Updates in the menu bar.
        </p>
      </>
    ),
  },
  {
    q: "How do I uninstall it?",
    a: (
      <p>
        Delete any models you downloaded in Tabbit&rsquo;s settings, quit it from the menu bar, then drag Tabbit from Applications to the Trash.
        That&rsquo;s it.
      </p>
    ),
  },
  {
    q: "How can I help?",
    a: (
      <p>
        Use it, and tell us where it trips up. Bugs and ideas go in <a href={ISSUES_URL} {...NEW_TAB}>GitHub issues</a>, and pull requests are very
        welcome. A star on <a href={GITHUB_URL} {...NEW_TAB}>the repository</a> helps other people find it.
      </p>
    ),
  },
];

function Item({ q, a, i }: QA & { i: number }) {
  return (
    <details className="faq__item" data-reveal style={{ "--d": i } as CSSProperties}>
      <summary className="faq__q">
        <span>{q}</span>
        <i className="faq__icon" aria-hidden="true" />
      </summary>
      <div className="faq__a">{a}</div>
    </details>
  );
}

export function Faq() {
  const half = Math.ceil(QUESTIONS.length / 2);
  const cols = [QUESTIONS.slice(0, half), QUESTIONS.slice(half)];
  return (
    <section id="faq" className="section ground-cream faq" aria-labelledby="faq-title">
      <div className="wrap">
        <SectionHead id="faq-title" title={["Questions"]} />
        <div className="faq__grid">
          {cols.map((col, c) => (
            <div className="faq__col" key={c}>
              {col.map((item, i) => (
                <Item key={item.q} {...item} i={i} />
              ))}
            </div>
          ))}
        </div>
      </div>
    </section>
  );
}
