# Deploys and CI

Two GitHub Actions workflows run on [platret/tabbit](https://github.com/platret/tabbit). Each one only starts when its
own files change.

| Workflow | File | Runs when | What it does |
|---|---|---|---|
| **Website** | `.github/workflows/website.yml` | `website/**`, the cask (`packaging/homebrew-tap/Casks/tabbit.rb`), the release notes (`scripts/release/notes/**`) or the workflow changes | Builds the site and deploys it to Cloudflare |
| **App** | `.github/workflows/app.yml` | `Tabbit/**`, `TabbitTests/**`, `Packages/**`, `project.yml`, `Makefile` or the workflow changes | Builds the macOS app and runs the unit tests |

Both workflows have a **Run workflow** button (`workflow_dispatch`) under the Actions tab.
Dependabot (`.github/dependabot.yml`) opens grouped pull requests every Monday for GitHub Actions and for the website's
npm packages.

## Website → https://tabbit.alexplatret.com

The site in `website/` (Vite + React) is served by a Cloudflare Worker named `tabbit` from the static files in
`website/dist` ([`website/wrangler.jsonc`](../website/wrangler.jsonc)). A small script runs first for `/video/*` only, so
the film answers byte ranges.

- **Pages.** Every page in `website/src/site/pages.ts` (home, `/privacy/`, `/models/`, `/shortcuts/`, `/changelog/`) is
  prerendered into its own `dist/<path>/index.html`, with its own title, description, canonical and social tags
  (`website/scripts/prerender.mjs`). The same script writes `dist/sitemap.xml` and `dist/llms.txt` from that list.
- **Real 404s.** Unknown URLs get `dist/404.html` (noindex) with status 404 (`"not_found_handling": "404-page"`).
- **Version and release notes.** The version the site shows is read at build time from
  `packaging/homebrew-tap/Casks/tabbit.rb`, the version people can download now. "What's new" is built from
  `scripts/release/notes/<version>.html`; its dates and the sitemap's `lastmod` come from git history, so CI checks
  out with `fetch-depth: 0`. The same notes are written as an Atom feed to `/changelog/feed.xml`
  (`website/src/site/feed.ts`).
- **Share pictures.** Each page has its own `og:image` in `website/public/`. They are drawn from
  `website/src/site/shareCards.ts` with `npm run share-cards` and committed. A new page needs an entry there, or the
  browser tests fail.
- **Headers.** `website/public/_headers` sets security headers, and `noindex` on the `workers.dev` pull request
  previews. The build adds the caching rules, one per file in `/assets/` and `/app-icons/` (`website/scripts/headers.ts`):
  a wildcard would also match missing files, and browsers would keep those 404s for a year.
- **Structured data.** The home page's JSON-LD (`website/src/site/structuredData.ts`) has no rating or review, so the
  Rich Results Test and Search Console's "Software apps" report show "Either aggregateRating or review should be
  specified". That is expected. Never fix it with a rating or review: Tabbit has none to show.
- **`/404`.** Cloudflare maps `/404` to `dist/404.html` with status 200 (and `/404.html` redirects there). The page is
  noindex and nothing links to it, so it is left that way; every other unknown URL gets a real 404.

Three interactive components in `website/components/design/` (`ActivityHeatmap.tsx`, `FileHatch.tsx`, `WetPaint.tsx`)
come from a licensed third-party design library whose terms allow using them in the site but not republishing their
source. They are git-ignored, so the public repo never contains them. CI restores them from the repo secret
`DESIGN_COMPONENTS` ([`.github/scripts/design-components.sh`](../.github/scripts/design-components.sh)); without the
secret (forks, or before it is set) the `check` job builds with small placeholder components instead, and `deploy`
skips with a notice. The deployed site only ever contains the compiled bundle.

**`check` job** (every push and pull request, forks included, no secrets needed):

1. `npm ci`, then restores the design components (or writes placeholders, see above)
2. `npm run typecheck`, if that script exists (today `npm run build` runs `tsc -b` itself)
3. `node --test tests/trykeys.test.ts`: the practice field in the hero, its keys and every suggestion in it, then
   `npm run build` with `SITE_URL=https://tabbit.alexplatret.com`, so the canonical link, `og:url` and `og:image`
   point at the real domain
4. checks that every page, the 404, `llms.txt`, `_headers`, `robots.txt` and `sitemap.xml` are in `dist/`, that no
   page has an unfilled marker (`<!--app-->`, `<!--head:start-->`, `__SITE_URL__`), that the home page has its
   structured data, that the 404 is noindex, that the sitemap lists the six pages, and that every entry of the release
   feed has a date
5. `npm test`: browser tests on the built site in Chromium ([`website/tests/site.spec.ts`](../website/tests/site.spec.ts)).
   Every page at desktop and phone size without console errors or sideways scroll, the blurred menu bar, every link inside
   the site, one h1, title and share picture per page, and "What's new" starting with the version in the cask
6. `wrangler deploy --dry-run`, which validates `wrangler.jsonc` and the assets without logging in
7. uploads `dist/` as the `website-dist` artifact (kept 7 days)

**`deploy` job** (waits for `check`):

| Event | Result |
|---|---|
| Push to `main` | `wrangler deploy` → https://tabbit.alexplatret.com (GitHub environment `production`) |
| Pull request from a branch of this repo | `wrangler preview --name pr-<n>` → `https://pr-<n>-tabbit.<your-subdomain>.workers.dev` (environment `preview`) |
| Pull request from a fork | no deploy (forks never get the secrets) |
| Pull request closed or merged | `wrangler preview delete --name pr-<n>` removes that preview |
| **Run workflow** on `main` | same as a push to `main`. On any other branch, nothing is deployed |

**Before the secrets exist**, the deploy job prints the notice "Cloudflare deploy skipped" (or "Design components
missing") and stays green, so the first push does not fail.

Wrangler is pinned to `4.151.3` in the workflow (the check job, both deploy steps and the preview cleanup). Update
them together.

## App

Runs on the GitHub-hosted runner label `xcode-27` (Apple silicon, macOS 27, Xcode 27.x; GitHub now names macOS images
after the Xcode major version). `maxim-lobanov/setup-xcode` picks the newest stable Xcode on the image. Tabbit needs
Xcode 26 or later because of FoundationModels.

1. `brew install xcodegen`
2. restores the Swift package cache (`build/DerivedData/SourcePackages`, which includes the llama.cpp XCFramework)
3. `make build`
4. the same `xcodebuild … test` as `make test`, with `-skip-testing:TabbitTests/InferenceBenchmarkTests`. Those tests
   need the real Gemma GGUF model, which CI does not download.
5. if a test fails, the `.xcresult` bundle is uploaded as an artifact

Signing is ad hoc (`CODE_SIGN_IDENTITY "-"`), so no certificates or secrets are needed. Signed and notarised
release builds are not automated yet.

When Xcode 28 ships, change `runs-on: xcode-27` to the new label (see
[actions/runner-images](https://github.com/actions/runner-images)).

## One-time setup (Alex)

### 1. Create a Cloudflare API token

Cloudflare dashboard → **My Profile → API Tokens → Create Token → Custom token**. Give it these permissions:

| Scope | Permission | Access | Why |
|---|---|---|---|
| Account | **Workers Scripts** | Edit | upload the Worker and its assets, create previews |
| Account | **Account Settings** | Read | Wrangler reads the account and its `workers.dev` subdomain |
| Zone | **Zone** | Read | find the `alexplatret.com` zone |
| Zone | **Workers Routes** | Edit | attach and list the Worker's routes on the zone |
| Zone | **DNS** | Edit | the custom domain creates the DNS record for `tabbit.alexplatret.com` |
| Zone | **SSL and Certificates** | Edit | the custom domain issues the edge certificate |

- **Account Resources:** Include → the account that holds the `alexplatret.com` zone.
- **Zone Resources:** Include → Specific zone → `alexplatret.com`.

### 2. Add the two repo secrets

```sh
gh secret set CLOUDFLARE_API_TOKEN -R platret/tabbit      # paste the token when asked
gh secret set CLOUDFLARE_ACCOUNT_ID -R platret/tabbit     # the account ID (dashboard → Workers & Pages, right column)
```

The account ID is on the Workers & Pages overview page. Typing the value at the prompt keeps it out of your shell
history.

### 3. Add the design components secret

Run this from the repo root on the Mac that has the files. It packs the three components (about 25 KB, under GitHub's
48 KB secret limit) and stores them as one secret:

```sh
tar -cf - -C website components/design | xz -9e | base64 | gh secret set DESIGN_COMPONENTS -R platret/tabbit
```

Run it again whenever one of those files changes. If the packed size ever passes 48 KB, keep the files in a private
repo instead and check that out in the workflow.

### 4. Allow production deploys from `main` only

Settings → **Environments → production → Deployment branches and tags** → **Selected branches and tags** → add `main`.
The workflow already refuses manual runs from other branches; this rule makes GitHub refuse them too.

### 5. Turn on private vulnerability reporting

`SECURITY.md`, the Code of Conduct and the issue templates link to
`https://github.com/platret/tabbit/security/advisories/new`. That page is a 404 for everyone else until this is on:

```sh
gh api -X PUT repos/platret/tabbit/private-vulnerability-reporting
```

(or Settings → **Code security → Private vulnerability reporting → Enable**).

### 6. Deploy

Push a change under `website/` to `main`, or start **Actions → Website → Run workflow**. On the first deploy:

- Cloudflare creates the Worker `tabbit`,
- adds the **custom domain** `tabbit.alexplatret.com`, which creates the DNS record (proxied) and the certificate.
  Wait a minute or two for the certificate.

If `tabbit.alexplatret.com` already has a **CNAME record** in the `alexplatret.com` zone, delete it first. Cloudflare
will not attach a custom domain to a hostname that has one.

Pull request previews work after this first deploy, because a preview needs the Worker to exist.

## Checking a deploy

- **Actions tab:** every run, with the notice when the secrets are missing.
- **Environments** (repo sidebar → Deployments): `production` links to https://tabbit.alexplatret.com.
- **Cloudflare dashboard → Workers & Pages → tabbit:** versions, the custom domain and the previews.
- Locally, from `website/`: `npm run build && npx --yes wrangler@4.151.3 deploy --dry-run --outdir /tmp/tabbit-dry`.

## Rolling back

Cloudflare dashboard → Workers & Pages → **tabbit → Deployments** → pick the earlier version → **Rollback**, or run
`npx wrangler rollback` in `website/` while logged in. Then revert the commit on `main`, so the next push does not
deploy the same change again.
