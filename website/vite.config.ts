import react from '@vitejs/plugin-react'
import { defineConfig, type Plugin } from 'vite'

/**
 * The site's public address, used for the canonical link and the absolute og:image / og:url that link previews
 * need. Set SITE_URL when you build for a real domain, e.g. `SITE_URL=https://tabbit.example npm run build`.
 * The default is the production domain (also set by .github/workflows/website.yml).
 */
const SITE_URL = (process.env.SITE_URL || 'https://tabbit.alexplatret.com').replace(/\/+$/, '')

function siteUrl(): Plugin {
  return {
    name: 'tabbit-site-url',
    transformIndexHtml: {
      order: 'pre',
      handler: (html) => html.replaceAll('__SITE_URL__', SITE_URL),
    },
  }
}

// https://vite.dev/config/
export default defineConfig({
  plugins: [react(), siteUrl()],
})
