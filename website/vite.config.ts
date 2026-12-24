import { execFileSync } from 'node:child_process'
import { readFileSync, readdirSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import react from '@vitejs/plugin-react'
import { defineConfig, type Plugin } from 'vite'
import { preloadFonts } from './scripts/fonts.ts'
import { headers } from './scripts/headers.ts'

/**
 * The site's public address, used for the canonical links, the absolute og:image / og:url that link previews need,
 * the sitemap and llms.txt (as __SITE_ORIGIN__, read by src/site/pages.ts). Set SITE_URL when you build for a real
 * domain, e.g. `SITE_URL=https://tabbit.example npm run build`. The default is the production domain (also set by
 * .github/workflows/website.yml).
 */
const SITE_URL = (process.env.SITE_URL || 'https://tabbit.alexplatret.com').replace(/\/+$/, '')

/** The repository root (website/..), for the cask, the release notes and git history. */
const REPO = fileURLToPath(new URL('..', import.meta.url))

/**
 * The version people can download now. The in-repo cask is bumped only after the GitHub release is published
 * (docs/RELEASING.md steps 5-7), so the site never names a version whose DMG isn't out yet. Not project.yml:
 * that is raised for the *next* release ahead of time.
 */
function publishedVersion(): string {
  const m = /^\s*version "(\d+\.\d+\.\d+)"$/m.exec(readFileSync(`${REPO}packaging/homebrew-tap/Casks/tabbit.rb`, 'utf8'))
  if (!m) throw new Error('no version "x.y.z" in packaging/homebrew-tap/Casks/tabbit.rb')
  return m[1]
}
const VERSION = publishedVersion()

const parts = (v: string) => v.split('.').map(Number)
/** Sort comparator, newest version first. */
const newerFirst = (a: string, b: string) => {
  const x = parts(a)
  const y = parts(b)
  for (let i = 0; i < 3; i++) if (x[i] !== y[i]) return y[i] - x[i]
  return 0
}
const git = (args: string[]) => execFileSync('git', args, { cwd: REPO, encoding: 'utf8' }).trim()

/**
 * The day the cask first named this version, i.e. the day it was published. Needs full history (CI: fetch-depth 0);
 * with a shallow clone every file looks new, so the date is left out rather than guessed.
 */
function releaseDate(v: string): string | null {
  try {
    if (git(['rev-parse', '--is-shallow-repository']) !== 'false') return null
    const days = git(['log', '--format=%cs', `-Sversion "${v}"`, '--', 'packaging/homebrew-tap/Casks/tabbit.rb']).split('\n').filter(Boolean)
    return days.at(-1) ?? null
  } catch {
    return null
  }
}

/**
 * `virtual:release-notes`: scripts/release/notes/<v>.html for every published version, newest first (RELEASES), and
 * just their versions (PUBLISHED_VERSIONS, for the changelog's sitemap lastmod in src/site/pages.ts).
 */
function releaseNotes(): Plugin {
  const id = 'virtual:release-notes'
  return {
    name: 'tabbit-release-notes',
    resolveId: (source) => (source === id ? '\0' + id : null),
    load(resolved) {
      if (resolved !== '\0' + id) return null
      const dir = `${REPO}scripts/release/notes`
      const releases = readdirSync(dir)
        .filter((f) => /^\d+\.\d+\.\d+\.html$/.test(f))
        .map((f) => f.slice(0, -'.html'.length))
        .filter((v) => newerFirst(v, VERSION) >= 0)
        .sort(newerFirst)
        .map((version) => ({ version, date: releaseDate(version), html: readFileSync(`${dir}/${version}.html`, 'utf8') }))
      return `export const RELEASES = ${JSON.stringify(releases)};\nexport const PUBLISHED_VERSIONS = ${JSON.stringify(releases.map((r) => r.version))};`
    },
  }
}

// https://vite.dev/config/
export default defineConfig({
  plugins: [react(), releaseNotes(), preloadFonts(), headers()],
  define: {
    __SITE_ORIGIN__: JSON.stringify(SITE_URL),
    __TABBIT_VERSION__: JSON.stringify(VERSION),
  },
})
