/**
 * #faq: "Questions about Tabbit". The last doubts, answered plainly. It opens with a one-paragraph definition that
 * stands on its own (people and AI answers quote it as is). Native <details>, so every answer is in
 * the server render, opens with the keyboard and works without JavaScript. Two independent columns on desktop
 * (opening one never shifts the other), one column on phones. Hand-built: a list is right when the content is a list.
 */
import type { CSSProperties, ReactNode } from "react";
import { SectionHead } from "../components/SectionHead";
import { BREW_CMD, GITHUB_URL, ISSUES_URL, LICENSE_URL, NEW_TAB } from "../lib/links";
import { APP_SIZE, MODEL_SIZE, SMALLEST_MODEL } from "../site/facts";
import "./Faq.css";

type QA = { q: string; a: ReactNode };

const QUESTIONS: QA[] = [
  {
    q: "What is Tabbit?",
    a: (
      <p>
        Tabbit is a free, open-source AI autocomplete for Mac. As you type in email, chat, notes, your browser and nearly any other app, it shows the
        next words in grey at your cursor. Press Tab to take a word. The AI model runs on your Mac, so what you type never leaves it.
      </p>
    ),
  },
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
    q: "Will it slow down my Mac?",
    a: (
      <p>
        It only works while you type. The recommended model needs about as much memory as its {MODEL_SIZE.size} download, and Tabbit frees it when you
        haven&rsquo;t typed for half an hour. Rewriting loads a second model for a few minutes. If memory is tight, pick {SMALLEST_MODEL.name} or Apple
        Intelligence.
      </p>
    ),
  },
  {
    q: "Which AI model does it use?",
    a: (
      <>
        <p>
          Gemma 4 E2B Base out of the box. It is quick and light, and it is the one we recommend for suggestions. Rewrite uses a second model, such as
          Gemma 4 E2B or Apple Intelligence. In settings you can switch to Gemma 4 E4B, Gemma 3, Qwen 3 or Llama 3.1 8B, all running locally through
          llama.cpp.
        </p>
        <p>On macOS 26 with Apple Intelligence turned on, you can use Apple&rsquo;s on-device model instead.</p>
        <p>Works with Ollama and LM Studio. Tabbit only talks to them on this Mac, and it won&rsquo;t use Ollama&rsquo;s cloud models.</p>
        <p>
          Sizes, and how to set up Ollama or LM Studio, are on the <a href="/models/">models page</a>.
        </p>
      </>
    ),
  },
  {
    q: "Which languages does it write in?",
    a: (
      <p>
        English, German, French, Italian and Spanish, detected per text field, with an optional Swiss spelling. Tabbit&rsquo;s own menus and settings
        are in English. Examples are under <a href="#languages">Writes in your language</a>.
      </p>
    ),
  },
  {
    q: "Where does my typing go?",
    a: (
      <>
      <p>
        Nowhere. Suggestions are made on your Mac, and your text is only held in memory while you write. What it keeps is what you give it: your name,
        the words and phrases Tabbit has learned or you added, your text shortcuts, your rewrite presets, your writing instructions, the details you enter in Settings → About me
        (never sent to the model) and your settings, stored on this Mac, and you can see and delete them in Settings. There is no account and no analytics, and statistics are counts and app names. Tabbit goes online for two things: downloading the model you pick, and checking for updates.
      </p>
      <p>
        The full list of what Tabbit reads, keeps and sends is on the <a href="/privacy/">privacy page</a>.
      </p>
      </>
    ),
  },
  {
    q: "Does it work offline?",
    a: (
      <p>
        Yes, once the model is downloaded. Suggestions and rewrites are made on your Mac without a connection. Tabbit only goes online to download the
        model you pick and to check for updates. With Apple Intelligence there is nothing for Tabbit to download.
      </p>
    ),
  },
  {
    q: "Which apps does it work in?",
    a: (
      <p>
        Nearly any place you type: Mail, Messages, Slack, Notes, Teams, Outlook, your browser, chat apps and the rest. Terminals are off
        by default, and you can add your own exceptions. More on the <a href="/apps/">apps page</a>.
      </p>
    ),
  },
  {
    q: "Which keys does it use?",
    a: (
      <p>
        Tab takes the next word, the backtick key (<code>`</code>) takes the whole suggestion, and Esc takes back what you just accepted. Select text and
        press Option and backtick to rewrite or translate it. At the end of a line the arrow keys work too: → takes the rest of the sentence, Option and →
        one word. You can change the keys, or switch the arrows off, in Settings → Keyboard. All keys, text shortcuts and Siri actions are on the <a href="/shortcuts/">keys and shortcuts page</a>.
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
        The app itself, {APP_SIZE}, then one model. The model is the big part: {MODEL_SIZE.size} for {MODEL_SIZE.name}, the one Tabbit offers you on
        first launch. In settings you can pick another, down to {SMALLEST_MODEL.size} for {SMALLEST_MODEL.name}. Every size is on
        the <a href="/models/">models page</a>. With Apple Intelligence there is no model to download.
      </p>
    ),
  },
  {
    q: "Which permissions does it need?",
    a: (
      <>
        <p>
          Two, and Tabbit walks you through them on first launch. Accessibility, to read the text field you are typing in, find the cursor, and insert
          accepted words. Input Monitoring, to notice when you type and when you press Tab, in every app.
        </p>
        <p>
          Screen Recording is optional, only for &ldquo;Use what&rsquo;s on screen&rdquo;. On-screen text is read in memory, never saved or sent. More on
          the <a href="/privacy/">privacy page</a>.
        </p>
      </>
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
          Every step up to the first Tab, with pictures, is on the <a href="/start/">getting started page</a>.
        </p>
        <p>
          Tabbit updates itself. It looks for a new version when it starts and every four hours while it runs, and installs it in place when you say yes. You
          can also choose Check for Updates in the menu bar.
        </p>
      </>
    ),
  },
  {
    q: "How do I uninstall it?",
    a: (
      <>
        <p>
          Delete any models you downloaded in Tabbit&rsquo;s settings, quit it from the menu bar, then drag Tabbit from Applications to the Trash.
        </p>
        <p>
          Your settings and learned words stay on your Mac in case you come back. You can clear the words in Settings → General first. If you installed
          Tabbit with Homebrew, <code>brew uninstall --zap tabbit</code> removes everything: the app, settings, words and models.
        </p>
      </>
    ),
  },
  {
    q: "Is Tabbit related to other apps called Tabbit?",
    a: (
      <p>
        No. This Tabbit is the free AI autocomplete for Mac made by Alex Platret, with its code at{" "}
        <a href={GITHUB_URL} {...NEW_TAB}>github.com/platret/tabbit</a>. Other apps and services that use the same name are not connected to it.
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
        <SectionHead id="faq-title" title={["Questions about Tabbit"]} />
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
