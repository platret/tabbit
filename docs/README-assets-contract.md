# README assets contract

Every image the root `README.md` uses, with the size and content it expects. Paths are relative to the repo root. GitHub serves SVGs from the repo as images, so CSS animation inside an SVG plays, but scripts and external fonts do not: outline text or use system fonts, and keep every asset self-contained.

| Path | Used in | Expected size | Content |
|---|---|---|---|
| `docs/readme/banner-light.svg` | Top banner (`<img>`, light mode and fallback) | 1280 x ~420, shown at 100% width | Logo, wordmark and one-line pitch on cream `#f3efe2`. May animate (ghost text, ear clap). |
| `docs/readme/banner-dark.svg` | Top banner (`<source media="(prefers-color-scheme: dark)">`) | Same as light | Same layout for GitHub dark (`#0d1117` page); warm ink background. |
| `docs/readme/demo.gif` | Demo under the quick links, 88% width | 960 x 444 (about 2.16:1), under 10 MB | Typing in a real-looking text field: ghost text appears, Tab accepts word by word. If no GIF exists, the README must point at `docs/readme/demo.svg` instead. |
| `docs/readme/feature-keys.svg` | Features grid, row 1 left | 800 x 450 (16:9) | Ghost text at the caret with Tab / ` key hints. |
| `docs/readme/feature-typo.svg` | Features grid, row 1 right | 800 x 450 | Typo fix: wrong letters struck out, right ones in green. |
| `docs/readme/feature-bubble.svg` | Features grid, row 2 left | 800 x 450 | Mid-line suggestion in a small bubble. |
| `docs/readme/feature-rewrite.svg` | Features grid, row 2 right | 800 x 450 | ⌥` rewrite panel with tones. |
| `docs/readme/feature-privacy.svg` | Features grid, row 3 left | 800 x 450 | Everything stays on the Mac. |
| `docs/readme/feature-stats.svg` | Features grid, row 3 right | 800 x 450 | Counts-only statistics with heatmap. |
| `docs/readme/icon-256.png` | Footer, shown at 72 px | 256 x 256 PNG | App icon (from `Design/logo/final/renders/icon-1024.png`). |

Shields.io badges are remote. The architecture diagram is a mermaid block that GitHub renders itself; it uses the brand orange for lines and borders and no background fill, so it reads on both light and dark pages. Neither needs a file.

To check the README with the real assets, render it with `gh api -X POST /markdown` (mode `gfm`) into a page with GitHub-like CSS in light and dark, and screenshot it at 1012 px wide.

Rules for all assets:

- Brand colours only: carrot `#F26419` (icon tile gradient `#FF7A30` to `#EC5A12`), cream `#f3efe2`, paper `#fbfaf6`, warm ink `#1d1c1a`.
- The bunny is drawn exactly as in `Design/logo/final/` (upright stem left ear, right ear tilted forward 30°, round head, two vertical pill eyes).
- Feature cards must read on both GitHub light (`#ffffff`) and dark (`#0d1117`) pages, so give them their own rounded background.
- No third-party product names, logos or screenshots. Nothing from `website/research/`.
- Any text shown in a demo is made up. No real names, emails or private text.

`docs/readme/social-preview.png` also lives in that folder. The README does not use it: it is uploaded by hand as the repository social preview in GitHub Settings.
