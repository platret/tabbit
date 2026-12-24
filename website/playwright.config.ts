import { defineConfig } from '@playwright/test'

/** Browser tests against the built site in dist/ (`npm run build` first, then `npm test`). Chromium only. */
const PORT = Number(process.env.TEST_PORT ?? 4477)

export default defineConfig({
  testDir: 'tests',
  testMatch: '*.spec.ts',
  outputDir: 'node_modules/.tmp/playwright',
  fullyParallel: true,
  forbidOnly: Boolean(process.env.CI),
  // once more in CI only, so a slow machine does not stop a deploy; a test that needs it is reported as flaky
  retries: process.env.CI ? 1 : 0,
  timeout: 15_000,
  reporter: process.env.CI ? [['list'], ['github']] : 'list',
  use: { baseURL: `http://localhost:${PORT}`, browserName: 'chromium' },
  webServer: {
    command: `npx vite preview --config tests/preview.config.ts --port ${PORT} --strictPort`,
    url: `http://localhost:${PORT}/`,
    timeout: 20_000,
  },
})
