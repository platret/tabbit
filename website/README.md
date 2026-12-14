# Tabbit website

The homepage for [Tabbit](https://github.com/platret/tabbit), autocomplete for your whole Mac.
It is one static page built with Vite, React and TypeScript, styled with plain CSS. It uses no UI kit and loads no
fonts from a CDN: Figtree and JetBrains Mono ship from `@fontsource`.

## Develop

```sh
npm install
npm run dev        # http://localhost:5173 with hot reload
npm run lint       # oxlint
```

Where things live:

| Path | What |
| --- | --- |
| `src/App.tsx` | Section order |
| `src/sections/` | One component and one stylesheet per section (Hero, AppWall, Features, RewriteBelt, Privacy, Faq, Download, Footer) |
| `src/components/` | Shared pieces (Nav, GhostDemo, Keycap, MacWindow, brand marks, icons) |
| `components/design/` | Three licensed third-party blocks (WetPaint footer paint, FileHatch download button, ActivityHeatmap). Not in the public repo, see below |
| `src/styles/tokens.css` | Colours, type scale, spacing, radii, shadows, motion. Use these variables and never add a new hex in a section |
| `src/lib/links.ts` | Every outbound URL (download, GitHub, issues and so on) |
| `public/` | Favicons, app icons, `og.png`, `site.webmanifest` |

`components/design/` is git-ignored: its three files come from a design library whose terms allow using them in this
site but not republishing their source. In a fresh clone, run `../.github/scripts/design-components.sh` once before
`npm run dev` or `npm run build`. Without the files it writes placeholders with the same exports, so the page builds
and runs with an empty footer background, download button and heatmap. CI restores the real files from a secret
(`docs/DEPLOY.md`).

App logos in the "Works where you already write" wall come from the npm package `simple-icons` (CC0). Logos that
simple-icons does not carry, or carries in one colour only, are drawn as inline SVG in `src/sections/AppWall.tsx`.

## Build

```sh
npm run build      # type-check, client build, server render, prerender into dist/index.html
npm run preview    # serve dist/ locally on http://localhost:4173
```

`dist/` is the whole site: plain HTML, CSS, JS, fonts and images. The page is prerendered, so its content shows
before JavaScript loads and without it.

### Site address

The canonical link, `og:url` and the absolute `og:image` / `twitter:image` URLs are filled in at build time from
`SITE_URL`. Link previews on Slack, LinkedIn, X and others need these to be absolute.

```sh
SITE_URL=https://your-domain.example npm run build
```

Without `SITE_URL` the build uses the production domain, `https://tabbit.alexplatret.com`. If you deploy somewhere
else, set it to that address. `public/robots.txt` and `public/sitemap.xml` name the production domain too.

## Deploy

The output is static, so any static host works. Build with `npm run build` and publish `dist/`.

### Cloudflare (what production uses)

`wrangler.jsonc` serves `dist/` as static assets on `tabbit.alexplatret.com`, and
`.github/workflows/website.yml` builds and deploys on every push to `main` (pull requests get a preview). The
secrets it needs and the one-time setup are in `docs/DEPLOY.md` at the repository root. By hand:

```sh
npm run build && npx wrangler deploy
```

### Vercel

1. Import the repository in Vercel. If the site is not at the repository root, set **Root Directory** to the
   website folder.
2. Vercel detects Vite. Keep **Build Command** `npm run build` and **Output Directory** `dist`.
3. Under **Environment Variables**, add `SITE_URL` with your production domain, for example `https://tabbit.example`.

From the command line, `npx vercel --prod` inside the website folder does the same.

### Netlify

Add a `netlify.toml` next to `package.json`:

```toml
[build]
  command = "npm run build"
  publish = "dist"

[build.environment]
  SITE_URL = "https://tabbit.example"
```

Or set the same values under **Site configuration → Build & deploy** in the Netlify UI.

### GitHub Pages

The page links its assets from the root (`/assets/…`, `/og.png`), so serve it from the root of a domain. That can be
a custom domain on any repository, or a `<org>.github.io` repository. A project path such as
`<org>.github.io/tabbit/` would also need Vite's `base` option set to `/tabbit/`.

A workflow at `.github/workflows/pages.yml`:

```yaml
name: Deploy website
on:
  push:
    branches: [main]
permissions:
  contents: read
  pages: write
  id-token: write
jobs:
  deploy:
    runs-on: ubuntu-latest
    environment:
      name: github-pages
      url: ${{ steps.deployment.outputs.page_url }}
    defaults:
      run:
        working-directory: website
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-node@v4
        with:
          node-version: 22
          cache: npm
          cache-dependency-path: website/package-lock.json
      - run: npm ci
      - run: npm run build
        env:
          SITE_URL: https://tabbit.example
      - uses: actions/upload-pages-artifact@v3
        with:
          path: website/dist
      - id: deployment
        uses: actions/deploy-pages@v4
```

Then go to **Settings → Pages**, set the source to **GitHub Actions**, and add your custom domain there if you use one.

## Checks before shipping

- `npm run build` passes with no type errors.
- The page has no sideways scroll from 320px to 1440px wide.
- With reduced motion turned on, nothing animates and every section still shows its finished state.
- Every download link points at `https://github.com/platret/tabbit/releases/latest/download/Tabbit.dmg` and opens in place (no new tab).
