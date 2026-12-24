// Vite plugin: preloads Figtree, the font nearly all text on the site is set in. Without it the browser learns about the
// file only after the CSS, so on a slow connection the page is drawn in a system font first and jumps when Figtree comes.
// JetBrains Mono is left out on purpose: it sets only small labels, and loading it early held back the first paint.
import type { Plugin } from 'vite'

/** Latin letters only. The extended set loads by itself when a page needs it. */
const FIGTREE = /figtree-latin-wght-normal-[\w-]+\.woff2$/

export function preloadFonts(): Plugin {
  return {
    name: 'tabbit-preload-fonts',
    apply: 'build',
    transformIndexHtml: {
      order: 'post',
      handler(_html, { bundle }) {
        const file = Object.keys(bundle ?? {}).find((f) => FIGTREE.test(f))
        if (!file) throw new Error('no built file matches Figtree, so it cannot be preloaded (scripts/fonts.ts)')
        // fonts are always fetched in CORS mode; without crossorigin the browser would load the file twice
        return [{ tag: 'link', attrs: { rel: 'preload', href: `/${file}`, as: 'font', type: 'font/woff2', crossorigin: '' }, injectTo: 'head' }]
      },
    },
  }
}
