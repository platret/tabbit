// Vite plugin: adds one caching rule per file to dist/_headers (copied from public/_headers) for the hashed bundles in
// dist/assets/ and the app icons in dist/app-icons/.
//
// One rule per file and not /assets/*: Cloudflare applies a rule to its 404 answers too. Just after a deploy a server
// can answer 404 for a new file, and with /assets/* a browser would keep that 404 for a year. A server that does not
// have the file yet does not have its rule either, so that 404 is asked for again.
import { appendFileSync, readFileSync, readdirSync } from 'node:fs'
import { join, resolve } from 'node:path'
import type { Plugin } from 'vite'

/** Cloudflare reads this many rules and no more (https://developers.cloudflare.com/workers/static-assets/headers/). */
const MAX_RULES = 100

/** The folders whose files get a rule each. The bundles never change under the same name, the icons might. */
const FOLDERS = [
  { dir: 'assets', cache: 'public, max-age=31536000, immutable' },
  { dir: 'app-icons', cache: 'public, max-age=604800' },
]

export function headers(): Plugin {
  let outDir = 'dist'
  let isServerBuild = false
  return {
    name: 'tabbit-headers',
    apply: 'build',
    configResolved(config) {
      outDir = resolve(config.root, config.build.outDir)
      isServerBuild = Boolean(config.build.ssr)
    },
    writeBundle() {
      // the prerender's server build has no public files, so no _headers either
      if (isServerBuild) return
      const file = join(outDir, '_headers')
      const written = readFileSync(file, 'utf8').match(/^(\/|https:)/gm)?.length ?? 0
      const rules = FOLDERS.flatMap(({ dir, cache }) =>
        readdirSync(join(outDir, dir))
          .sort()
          .map((name) => `/${dir}/${name}\n  Cache-Control: ${cache}\n`),
      )
      if (written + rules.length > MAX_RULES) {
        throw new Error(`dist/_headers would hold ${written + rules.length} rules, and Cloudflare reads only ${MAX_RULES}`)
      }
      appendFileSync(file, `\n# One rule per file, written by scripts/headers.ts\n${rules.join('')}`)
    },
  }
}
