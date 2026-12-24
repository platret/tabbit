import { defineConfig } from 'vite'

// Serves dist/ for the browser tests. As on Cloudflare, an address without a file answers 404. The normal `npm run
// preview` answers it with the home page and 200, and a broken link would go unnoticed.
export default defineConfig({ appType: 'mpa' })
