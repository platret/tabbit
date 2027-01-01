/**
 * /start/: from the download to the first Tab, in the order it happens on the Mac. A download button on a Mac leads
 * here, and this page starts the file (src/lib/getTabbit.ts).
 *
 * Sources, step by step (keep them in step when the app changes):
 *   1 Drag         scripts/dmg/background.html and dmg-settings.py (the real installer window and its icon positions),
 *                  README "Install"
 *   2 Open         README "Install" (signed, notarised); OnboardingSteps.swift NameContent; OnboardingModel.swift (.name)
 *   3 Switches     README "Permissions"; OnboardingSteps.swift PermissionsContent and RestartNote;
 *                  PermissionDragHelper.swift (the icon to drag into the list)
 *   4 Model        OnboardingSteps.swift BrainContent (it offers the recommended model, Apple Intelligence where the Mac
 *                  has it, and your own .gguf; the other models are in Settings → Models); ModelCatalog.swift; README "Models"
 *   5 Learning     OnboardingSteps.swift PersonalizeContent; OnboardingModel.swift seedPhraseLearning; Preferences.swift
 *   6 First Tab    PlaygroundScript.swift (works before a model is there); README "Keyboard"
 *   Menu bar       MenuBarMenu.swift; OnboardingSteps.swift DoneContent
 *   No grey words  ModelsPage.swift, PermissionsPage.swift, Preferences.defaultBlockedApps, README "Privacy" (reports),
 *                  AboutPage.swift (Show Welcome Tour)
 *
 * The pictures in src/assets/tour/ are the welcome tour drawn by its own code: OnboardingView through ImageRenderer at
 * 2x, light, US key names, with the states OnboardingTests.swift uses for its review renders. All match 0.8.0 (compared
 * pixel by pixel on 2027-01-01, except the two of the model step, which are 0.8.0's own, as a Mac with 16 GB shows it).
 * The permissions ones are from macOS 27.3.
 * installer.webp is scripts/dmg/background.html. None of them is a macOS dialog, and none is made up.
 */
import { useEffect, useRef, useState, type CSSProperties, type ReactNode } from "react";
import { AppIcon } from "../components/Brand";
import { BrewLine } from "../components/BrewLine";
import { GetButton, GetNote } from "../components/GetTabbit";
import { ArrowGlyph } from "../components/icons";
import { Keycap } from "../components/Keycap";
import { MacWindow } from "../components/MacWindow";
import { DOWNLOAD_URL, REQUIREMENTS } from "../lib/links";
import { startHandedOverDownload } from "../lib/getTabbit";
import { useInView, useReducedMotion } from "../lib/motion";
import { ApplicationsFolder } from "../sections/Download";
import { APP_SIZE, MODEL_SIZE, SMALLEST_MODEL } from "../site/facts";
import brain from "../assets/tour/brain.webp";
import brainDownloading from "../assets/tour/brain-downloading.webp";
import done from "../assets/tour/done.webp";
import installer from "../assets/tour/installer.webp";
import name from "../assets/tour/name.webp";
import permissions from "../assets/tour/permissions.webp";
import permissionsBoth from "../assets/tour/permissions-both.webp";
import practice from "../assets/tour/practice.webp";
import practiceTaken from "../assets/tour/practice-taken.webp";
import welcome from "../assets/tour/welcome.webp";
import yours from "../assets/tour/yours.webp";
import "./StartPage.css";

/* ------------------------------------------------------------------ pictures */
type Frame = { src: string; alt: string; label?: string };
/** A part of the 720 by 520 pt window: left, top, width, height in points. */
type Crop = [x: number, y: number, w: number, h: number];

/** The tour's two cards side by side, one crop each. */
const CARDS: Crop[] = [
  [30, 168, 332, 216],
  [358, 168, 332, 216],
];

/**
 * One window of the welcome tour. With two frames it shows the step being done: once, when the picture is reached, the
 * second state fades in over the first. The buttons underneath go back and forth by hand, and are all there is under
 * reduced motion.
 * A phone is half as wide as the window, so nobody could read it there. Up to 640px it shows `crops` instead: the parts
 * the step is about, at about their real size, one under the other. They are the same pictures, only cut by CSS.
 */
function TourWindow({ frames, crops }: { frames: Frame[]; crops: Crop[] }) {
  const [at, setAt] = useState(0);
  const [ref, active] = useInView<HTMLDivElement>("0px", 0.6);
  const reduced = useReducedMotion();
  const played = useRef(false);

  useEffect(() => {
    if (!active || reduced || played.current || frames.length < 2) return;
    const id = window.setTimeout(() => {
      played.current = true;
      setAt(1);
    }, 1600);
    return () => window.clearTimeout(id);
  }, [active, reduced, frames.length]);

  return (
    <figure className="tour">
      <div className="tour__win" ref={ref}>
        {crops.map(([x, y, w, h], c) => (
          <div
            key={x}
            className="tour__view"
            style={{ "--w": w, "--h": h, "--img-w": `${(720 / w) * 100}%`, "--img-x": `${(-x / w) * 100}%`, "--img-y": `${(-y / h) * 100}%` } as CSSProperties}
          >
            {frames.map((f, i) => (
              <img
                key={f.src}
                className={i <= at ? "is-on" : undefined}
                src={f.src}
                alt={i === at && c === 0 ? f.alt : ""}
                aria-hidden={i === at && c === 0 ? undefined : true}
                width={1440}
                height={1040}
                loading="lazy"
                decoding="async"
              />
            ))}
          </div>
        ))}
        <span className="macwin__lights tour__lights" aria-hidden="true">
          <i />
          <i />
          <i />
        </span>
      </div>
      {frames.length > 1 ? (
        <div className="tour__flip" role="group" aria-label="What the picture shows">
          {frames.map((f, i) => (
            <button
              key={f.src}
              type="button"
              aria-pressed={i === at}
              onClick={() => {
                played.current = true;
                setAt(i);
              }}
            >
              {f.label}
            </button>
          ))}
        </div>
      ) : null}
    </figure>
  );
}

/** The installer window: its real background, with the two icons where Finder puts them. The bunny is dragged over once. */
function InstallerWindow() {
  const [ref, active] = useInView<HTMLDivElement>("0px", 0.6);
  const [played, setPlayed] = useState(false);
  if (active && !played) setPlayed(true);
  return (
    <figure className="tour">
      <MacWindow title="Tabbit" className="inst">
        <div
          ref={ref}
          className={`inst__pane${played ? " is-played" : ""}`}
          role="img"
          aria-label="The window that opens with Tabbit.dmg: the Tabbit icon on the left, an arrow, and the Applications folder on the right."
        >
          <img src={installer} alt="" width={1320} height={800} decoding="async" />
          <span className="inst__icon inst__icon--app">
            <AppIcon size="100%" />
          </span>
          <span className="inst__name inst__name--app">Tabbit</span>
          <span className="inst__icon inst__icon--folder">
            <ApplicationsFolder />
          </span>
          <span className="inst__name inst__name--folder">Applications</span>
          <span className="inst__drag-x">
            <span className="inst__drag-y">
              <AppIcon size="100%" />
            </span>
          </span>
        </div>
      </MacWindow>
    </figure>
  );
}

/* ------------------------------------------------------------------ steps */
function Step({ n, title, picture, children }: { n: number; title: string; picture: ReactNode; children: ReactNode }) {
  return (
    <li className="step" id={`step-${n}`}>
      <div className="step__text">
        <span className="step__n" aria-hidden="true">
          <Keycap label={n} />
        </span>
        <h2 className="step__title">{title}</h2>
        <div className="step__body">{children}</div>
      </div>
      {picture}
    </li>
  );
}

/** The card under the headline: the file, and what is happening with it. */
function FileCard() {
  return (
    <div className="file">
      <span className="file__icon" aria-hidden="true">
        <AppIcon size={52} />
      </span>
      {/* on a Mac: before the click, and after it (html[data-arrived]) */}
      <div className="file__text" data-for="mac" role="status">
        <div className="file__idle">
          <b>Tabbit.dmg, {APP_SIZE}</b>
          <span>{REQUIREMENTS}</span>
        </div>
        <div className="file__busy">
          <b>Your download is starting.</b>
          <span>
            Tabbit.dmg, {APP_SIZE}, goes to your Downloads folder. Nothing there? <a href={DOWNLOAD_URL}>Start it again</a>
          </span>
        </div>
      </div>
      <div className="file__text" data-for="touch">
        <b>These steps happen on a Mac.</b>
        <span>Send yourself the link and carry on there.</span>
      </div>
      <div className="file__text" data-for="other">
        <b>Tabbit is a Mac app.</b>
        <span>It does not run on Windows or Linux.</span>
      </div>
      <div className="file__act">
        <GetButton />
      </div>
    </div>
  );
}

const MODELS: [string, string, string][] = [
  [MODEL_SIZE.name, MODEL_SIZE.size, "Recommended. Fast and good on any Apple silicon Mac."],
  [SMALLEST_MODEL.name, SMALLEST_MODEL.size, "The smallest, good for 8 GB Macs. It is in Settings → Models."],
  ["Apple Intelligence", "No download", "On macOS 26 or later, where Apple Intelligence is turned on."],
];

const TROUBLE: [string, ReactNode][] = [
  ["The model is still on its way", <>Suggestions start when it has arrived. Settings → Models shows how far it is.</>],
  [
    "A switch is still off",
    <>Settings → Permissions lists all of them, and has a Restart Tabbit button for when macOS wants a fresh start before they count.</>,
  ],
  [
    "Tabbit stays out of that field",
    <>
      Password fields are always skipped, and terminals are off until you turn them on. The bunny&rsquo;s menu shows whether Tabbit is off for the app
      you are in.
    </>,
  ],
  [
    "The app does not share its text",
    <>
      Choose &ldquo;Not working here?&rdquo; in the bunny&rsquo;s menu. It writes a report with versions, the app&rsquo;s name and a few checks, never
      your text. You copy it or open it as a GitHub issue; Tabbit sends nothing. More on <a href="/apps/#not-working">apps</a>.
    </>,
  ],
];

export function StartPage() {
  useEffect(startHandedOverDownload, []);

  return (
    <>
      <section className="section ground-cream start" aria-labelledby="start-title">
        <div className="wrap start__head">
          <h1 id="start-title" className="display start__title">
            From download to your
            <i className="ghost-caret start__caret" aria-hidden="true" /> <span className="start__ghost">first Tab.</span>
          </h1>
          <p className="lead start__lead">
            Six steps, in the order you meet them. Tabbit walks you through all but the first, so you can also close this page and follow the bunny.
          </p>
          <FileCard />
          <div data-for="touch other" className="start__note">
            <GetNote requirements={false} macOnly={false} />
          </div>
        </div>

        <ol className="wrap steps">
          <Step n={1} title="Drag Tabbit into Applications" picture={<InstallerWindow />}>
            <p>Open Tabbit.dmg from your Downloads folder. In the window that opens, drag the bunny onto the Applications folder.</p>
            {/* a phone cannot run it; the closing section of the home page has it for everyone */}
            <div data-for="mac">
              <p>Homebrew does the same in one line:</p>
              <BrewLine />
            </div>
          </Step>

          <Step
            n={2}
            title="Open it and say hello"
            picture={
              <TourWindow
                crops={[[312, 92, 356, 226]]}
                frames={[
                  { src: welcome, label: "Hello", alt: "Tabbit's welcome window. The bunny says: Hi, I'm Tabbit! I finish your sentences right where you type, in any app." },
                  { src: name, label: "Your name", alt: "The next screen asks: What should I call you? Below is a field for your first name, with Skip and Continue buttons." },
                ]}
              />
            }
          >
            <p>Start Tabbit from Applications. It is signed and notarised by Apple, so it opens like any other Mac app.</p>
            <p>It asks for your first name, for greetings and for the end of your mails. The name stays on your Mac, and you can skip the question.</p>
          </Step>

          <Step
            n={3}
            title="Turn on two switches"
            picture={
              <TourWindow
                crops={CARDS}
                frames={[
                  { src: permissions, label: "Off", alt: "The permissions screen: two cards, Accessibility and Input Monitoring, both switched off, each with an Open System Settings button." },
                  { src: permissionsBoth, label: "Both on", alt: "The same screen with both cards green and switched on. The bunny says: Both on. Thank you!" },
                ]}
              />
            }
          >
            <p>
              macOS asks before an app may see where you type. Press Open System Settings on each card, switch Tabbit on there, and come back. The screen
              notices by itself.
            </p>
            <p>
              On macOS 27.3 or later, Accessibility is called System &amp; App Protection Override. Click +, pick Tabbit, then Override System Protections.
              With Choose Apps, Tabbit can&rsquo;t type the words you accept. A small card next to the window shows each step.
            </p>
            <dl className="why">
              <div>
                <dt>Accessibility</dt>
                <dd>To read the text field you are typing in, find the cursor, and insert the words you accept.</dd>
              </div>
              <div>
                <dt>Input Monitoring</dt>
                <dd>To notice when you type and when you press Tab, in every app.</dd>
              </div>
            </dl>
            <p>
              Tabbit may ask for a quick restart before the switches count. It comes back to the same step. More on <a href="/privacy/">what it reads and keeps</a>.
            </p>
          </Step>

          <Step
            n={4}
            title="Give it a model"
            picture={
              <TourWindow
                crops={[[30, 166, 336, 188]]}
                frames={[
                  { src: brain, label: "Before", alt: "The model screen offers Gemma 4 E2B Base, recommended, 3.4 GB, with a Download button, and Apple Intelligence, built into macOS, with a Use button." },
                  { src: brainDownloading, label: "Downloading", alt: "The same screen while Gemma 4 E2B Base downloads, at 42 percent. The bunny says: Keep going, it finishes in the background." },
                ]}
              />
            }
          >
            <p>
              The model writes the suggestions, and it runs on your Mac. This is the big download: at 100 Mbit/s, {MODEL_SIZE.size} takes a little over four
              minutes. Press Download and carry on; it finishes in the background.
            </p>
            <dl className="sizes">
              {MODELS.map(([m, size, note]) => (
                <div key={m}>
                  <dt>{m}</dt>
                  <dd>
                    <b>{size}</b>
                    <span>{note}</span>
                  </dd>
                </div>
              ))}
            </dl>
            <p>
              Rather another one? Press Skip for now and choose it in Settings → Models. <a href="/models/">All models and their sizes</a>
            </p>
          </Step>

          <Step
            n={5}
            title="Choose what it may learn"
            picture={
              <TourWindow
                crops={CARDS}
                frames={[
                  { src: yours, alt: "The Make it yours screen: two switches, Learn names and acronyms, and Learn my phrases, both on. Below them a third, off: Turn off macOS's own grey suggestions." },
                ]}
              />
            }
          >
            <p>
              Names and acronyms a dictionary does not know, and sentences you type again and again. Both start switched on, and either can go off here or
              later.
            </p>
            <p>What Tabbit learns stays on your Mac. You can see it and delete it in Settings.</p>
            <p>The third switch turns off macOS&rsquo;s own grey suggestions, which show up in the same spot.</p>
          </Step>

          <Step
            n={6}
            title="Press Tab"
            picture={
              <TourWindow
                crops={[[32, 272, 504, 134]]}
                frames={[
                  { src: practice, label: "Before Tab", alt: "The practice field reads: Thanks for the notes! I'll send the, followed by a grey suggestion: final draft by Friday. Below it: Press Tab to take one word." },
                  { src: practiceTaken, label: "After Tab", alt: "The word final is now part of the sentence. The bunny says: Nice! One word at a time. That's the whole trick." },
                ]}
              />
            }
          >
            <p>The tour ends with a practice field for every key. It works while the model is still downloading, and nothing you do there is sent.</p>
            <ul className="keys">
              <li>
                <Keycap size="sm" label="Tab" /> takes the next word
              </li>
              <li>
                <Keycap size="sm" label="`" ariaLabel="Backtick" /> takes the rest
              </li>
              <li>
                <Keycap size="sm" label="Esc" /> takes it back
              </li>
            </ul>
            <p>
              Backtick is left of 1 on US keyboards. On ISO keyboards, such as Swiss German, it is the <code>&lt;</code> key next to the left Shift.
            </p>
          </Step>
        </ol>
      </section>

      <section className="section ground-paper after" aria-labelledby="after-title">
        <div className="wrap after__grid">
          <div className="after__text">
            <h2 id="after-title" className="h2">
              Now write <span className="tone-2">somewhere real.</span>
            </h2>
            <p className="lead">Open a mail, a note or a chat and start a sentence. When Tabbit is sure enough, the next words show up in grey.</p>
            <p className="after__p">
              The bunny lives in the menu bar. Click it to pause, to switch Tabbit off for one app or website, or to open its settings.
            </p>
            <ul className="after__links">
              <li>
                <a href="/shortcuts/">
                  All keys and shortcuts <ArrowGlyph />
                </a>
              </li>
              <li>
                <a href="/privacy/">
                  What Tabbit reads, keeps and sends <ArrowGlyph />
                </a>
              </li>
              <li>
                <a href="/#faq">
                  Questions and answers <ArrowGlyph />
                </a>
              </li>
            </ul>
          </div>
          <TourWindow
            crops={[[398, 22, 300, 402]]}
            frames={[
              { src: done, alt: "The tour's end: You're all set. Tab takes the next word, backtick the rest of the line, Esc undoes, Option and backtick says the selection another way. The bunny points at its icon in the menu bar." },
            ]}
          />
        </div>
      </section>

      <section className="section ground-cream trouble" aria-labelledby="trouble-title">
        <div className="wrap">
          <h2 id="trouble-title" className="h2">
            No grey words?
          </h2>
          <dl className="trouble__grid">
            {TROUBLE.map(([q, a]) => (
              <div key={q}>
                <dt>{q}</dt>
                <dd>{a}</dd>
              </div>
            ))}
          </dl>
          <p className="trouble__end">
            To see the tour again, open Settings → About and press Show Welcome Tour. The pictures on this page are that tour.
          </p>
        </div>
      </section>
    </>
  );
}
