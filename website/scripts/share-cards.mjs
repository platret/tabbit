// Draws the share pictures in src/site/shareCards.ts into public/ (npm run share-cards). Run it by hand after changing a
// card and commit the PNGs. It needs Node 22.18 or later (it reads the TypeScript list) and Playwright's Chromium:
//   npx playwright install --only-shell chromium
import { chromium } from "@playwright/test";
import { mkdir, readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { SHARE_CARDS } from "../src/site/shareCards.ts";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const read = (file) => readFile(path.join(root, file), "utf8");
const font = async (file) => `data:font/woff2;base64,${(await readFile(path.join(root, "node_modules", file))).toString("base64")}`;

// the icon file keeps the empty margin of a macOS icon; the card shows the tile alone, as components/Brand.tsx does
const icon = (await read("src/assets/brand/icon.svg")).replace(/viewBox="[^"]*"/, 'viewBox="100 100 824 824"');
const badge = (await read("src/assets/brand/badge.svg")).trim();
const tokens = await read("src/styles/tokens.css");
const figtree = await font("@fontsource-variable/figtree/files/figtree-latin-wght-normal.woff2");
const mono = await font("@fontsource/jetbrains-mono/files/jetbrains-mono-latin-500-normal.woff2");

const esc = (s) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;");

const css = `
${tokens}
@font-face { font-family: "Figtree Variable"; src: url(${figtree}); font-weight: 300 900; }
@font-face { font-family: "JetBrains Mono"; src: url(${mono}); font-weight: 500; }
* { box-sizing: border-box; margin: 0; }
body {
  position: relative; width: 1200px; height: 630px; overflow: hidden; padding: 77px 84px 0;
  background:
    radial-gradient(circle 350px at 1020px 60px, rgba(255, 122, 48, 0.42), rgba(255, 122, 48, 0) 100%),
    radial-gradient(circle 330px at 90px 640px, rgba(255, 150, 60, 0.3), rgba(255, 150, 60, 0) 100%),
    var(--cream);
  color: var(--ink); font-family: var(--font-sans); -webkit-font-smoothing: antialiased;
}
header { display: flex; align-items: center; gap: 18px; height: 62px; }
header .icon svg { display: block; width: 62px; height: 62px; }
header b { font-size: 41px; font-weight: 700; letter-spacing: -0.03em; }
header span:last-child { margin-left: auto; font: 500 19px var(--font-mono); color: var(--ink-2); }
h1 { margin-top: 62px; font-size: 90px; line-height: 88px; font-weight: 700; letter-spacing: -0.035em; }
h1 i { display: inline-block; width: 7px; height: 78px; margin: 0 6px 0 0; border-radius: 4px; background: var(--orange); vertical-align: -15px; }
h1 span { color: #a29e92; }
.show { position: absolute; left: 84px; right: 84px; bottom: 70px; min-height: 92px; }
.field {
  display: flex; align-items: center; height: 92px; padding: 0 32px; border-radius: 24px; background: #fff;
  box-shadow: 0 0 0 1px var(--line), 0 2px 6px rgba(60, 40, 10, 0.06), 0 24px 50px -12px rgba(120, 70, 20, 0.22);
  font-size: 31px; letter-spacing: -0.012em; white-space: pre;
}
.field svg { width: 32px; height: 32px; margin-right: 15px; }
.field span { color: var(--ink-3); }
.field kbd { margin-left: 22px; padding: 7px 11px; border: 2px solid #cfc9bb; border-radius: 9px; font: 500 17px var(--font-mono); line-height: 1.2; color: var(--ink-3); }
.names { display: flex; align-items: center; justify-content: space-between; padding: 0; }
.names li {
  display: flex; align-items: center; height: 66px; padding: 0 26px; border-radius: 99px; background: #fff; list-style: none;
  box-shadow: 0 0 0 1px var(--line), 0 12px 28px -10px rgba(120, 70, 20, 0.22); font-size: 27px; font-weight: 500; white-space: nowrap;
}
.keys { display: flex; justify-content: space-between; padding: 0; }
.keys li { display: flex; align-items: center; gap: 18px; list-style: none; font-size: 25px; color: var(--ink-2); }
.keys kbd {
  display: grid; place-items: center; min-width: 78px; height: 78px; padding: 0 20px; border-radius: 17px;
  background: linear-gradient(180deg, #fffdf7, #f4efe2); box-shadow: var(--shadow-key); font: 500 26px var(--font-mono); color: var(--ink); white-space: pre;
}
`;

function show(card) {
  if ("field" in card.show) {
    const [typed, ghost] = card.show.field;
    return `<div class="field">${badge}${esc(typed)}<span>${esc(ghost)}</span><kbd>tab</kbd></div>`;
  }
  if ("names" in card.show) return `<ul class="names">${card.show.names.map((n) => `<li>${esc(n)}</li>`).join("")}</ul>`;
  return `<ul class="keys">${card.show.keys.map(([key, does]) => `<li><kbd>${esc(key)}</kbd>${esc(does)}</li>`).join("")}</ul>`;
}

// The home headline breaks inside its first part, as on the page; the others break at the caret.
function headline([ink, ghost]) {
  const words = ink.split(" ");
  const caret = `<i></i><span>${esc(ghost)}</span>`;
  if (ink.length > 18) return `${esc(words.slice(0, -1).join(" "))}<br>${esc(words.at(-1))} ${caret}`;
  return `${esc(ink)}<br>${caret}`;
}

const browser = await chromium.launch();
const page = await browser.newPage({ viewport: { width: 1200, height: 630 } });
for (const card of SHARE_CARDS) {
  await page.setContent(`<!doctype html><style>${css}</style>
    <header><span class="icon">${icon}</span><b>Tabbit</b><span>free · open source · on-device</span></header>
    <h1>${headline(card.title)}</h1><div class="show">${show(card)}</div>`);
  await page.evaluate(() => document.fonts.ready);
  const file = path.join(root, "public", card.image);
  await mkdir(path.dirname(file), { recursive: true });
  await page.screenshot({ path: file });
  console.log(`drew public${card.image}`);
}
await browser.close();
