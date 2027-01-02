/**
 * The site as a visitor gets it, checked on the built files before every deploy (.github/workflows/website.yml). The list
 * of pages comes from the built sitemap, so a new page is covered without a change here.
 */
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { expect, test, type Page } from '@playwright/test'

const read = (path: string) => readFileSync(fileURLToPath(new URL(path, import.meta.url)), 'utf8')

const SITEMAP = [...read('../dist/sitemap.xml').matchAll(/<loc>([^<]+)<\/loc>/g)].map((m) => new URL(m[1]))
const ORIGIN = SITEMAP[0].origin
const PATHS = SITEMAP.map((url) => url.pathname)
/** The version people can download now. The notes of a later one may already be in the repo. */
const PUBLISHED = /^\s*version "([^"]+)"/m.exec(read('../../packaging/homebrew-tap/Casks/tabbit.rb'))![1]

const SIZES = {
  desktop: { viewport: { width: 1440, height: 900 } },
  phone: { viewport: { width: 390, height: 844 }, hasTouch: true, isMobile: true, deviceScaleFactor: 2 },
}

/** Nothing leaves the machine: other hosts (the visit counter) get an empty answer. Returns what went wrong so far. */
async function watch(page: Page, baseURL: string): Promise<string[]> {
  const problems: string[] = []
  await page.route((url) => url.origin !== baseURL, (route) => route.fulfill({ status: 200, body: '' }))
  page.on('console', (m) => m.type() === 'error' && problems.push(m.text()))
  page.on('pageerror', (e) => problems.push(String(e)))
  page.on('response', (r) => r.status() >= 400 && problems.push(`${r.status()} ${r.url()}`))
  return problems
}

for (const [size, use] of Object.entries(SIZES)) {
  test.describe(size, () => {
    test.use(use)

    for (const path of PATHS) {
      test(`${path} loads without errors and does not scroll sideways`, async ({ page, baseURL }) => {
        const problems = await watch(page, baseURL!)
        await page.goto(path)
        // to the end and back in steps, so everything that waits for its turn loads as well
        await page.evaluate(async () => {
          for (let y = 0; y < document.documentElement.scrollHeight; y += innerHeight) {
            scrollTo({ top: y, behavior: 'instant' })
            await new Promise((done) => setTimeout(done, 40))
          }
        })
        await page.waitForLoadState('networkidle')
        expect(problems).toEqual([])
        expect(await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth)).toBe(0)
      })
    }

    test('the menu bar blurs the text that scrolls behind it', async ({ page, baseURL }) => {
      await watch(page, baseURL!)
      await page.goto('/')
      // until the page's JavaScript listens, a scroll goes unnoticed, so keep scrolling
      await expect(async () => {
        await page.mouse.wheel(0, 300)
        await expect(page.locator('.nav.is-scrolled')).toBeVisible({ timeout: 300 })
      }).toPass()
      const blur = await page.locator('.nav__bar').evaluate((bar) => getComputedStyle(bar).backdropFilter)
      expect(blur).toMatch(/blur\([1-9]/)
    })
  })
}

test('the small-screen menu closes when the keyboard moves on into the page', async ({ page, baseURL }) => {
  await watch(page, baseURL!)
  await page.setViewportSize({ width: 640, height: 400 })
  await page.goto('/start/')
  const menu = page.locator('#nav-menu')
  await expect(async () => {
    await page.locator('.nav__menu').click()
    await expect(menu).toBeVisible({ timeout: 300 })
  }).toPass()
  await menu.getByRole('link').last().focus()
  await expect(menu).toBeVisible()
  await page.keyboard.press('Tab')
  await expect(menu).toBeHidden()
  await expect(page.locator('main :focus')).toHaveCount(1)
})

test('no table is cut at the edge of a small phone', async ({ page, baseURL }) => {
  await watch(page, baseURL!)
  await page.setViewportSize({ width: 320, height: 640 })
  for (const path of ['/models/', '/privacy/', '/shortcuts/']) {
    await page.goto(path)
    const hidden = await page.locator('.doc__table').evaluateAll((all) => all.map((box) => box.scrollWidth - box.clientWidth))
    expect(hidden.length, path).toBeGreaterThan(0)
    expect(Math.max(...hidden), path).toBe(0)
  }
})

test.describe('without JavaScript', () => {
  test.use({ javaScriptEnabled: false })
  test('the menu bar has its background', async ({ page, baseURL }) => {
    await watch(page, baseURL!)
    await page.goto('/')
    await expect(page.locator('.nav__bar')).toHaveCSS('background-color', 'rgba(251, 250, 246, 0.92)')
  })
})

test('every page has one h1, a title and a description of its own', async ({ page, request }) => {
  const titles = new Set<string>()
  const descriptions = new Set<string>()
  for (const path of [...PATHS, '/404.html']) {
    // the HTML as it is served, before any JavaScript
    await page.setContent(await (await request.get(path)).text(), { waitUntil: 'commit' })
    expect(await page.locator('h1').count(), `h1 on ${path}`).toBe(1)
    expect((await page.locator('h1').textContent())?.trim(), `h1 on ${path}`).toBeTruthy()
    titles.add(await page.title())
    descriptions.add((await page.locator('meta[name="description"]').getAttribute('content')) ?? '')
  }
  expect([...titles, ...descriptions]).not.toContain('')
  expect(titles.size).toBe(PATHS.length + 1)
  expect(descriptions.size).toBe(PATHS.length + 1)
})

test('every link and file inside the site answers, and every #place exists', async ({ request }) => {
  const pages = new Map<string, string>()
  for (const path of PATHS) pages.set(path, await (await request.get(path)).text())
  const broken: string[] = []
  const seen = new Set<string>()
  for (const [path, html] of pages) {
    for (const [, value] of html.matchAll(/\s(?:href|src|srcset|poster)="([^"]+)"/gi)) {
      const url = new URL(value.replaceAll('&amp;', '&'), ORIGIN + path)
      if (url.origin !== ORIGIN || seen.has(url.href)) continue
      seen.add(url.href)
      const target = pages.get(url.pathname)
      if (!target) {
        const status = (await request.head(url.pathname)).status()
        if (status !== 200) broken.push(`${path} → ${value}: ${status}`)
      } else if (url.hash && !target.includes(`id="${decodeURIComponent(url.hash.slice(1))}"`)) {
        broken.push(`${path} → ${value}: no such place on the page`)
      }
    }
  }
  expect(broken).toEqual([])
  expect(seen.size).toBeGreaterThan(PATHS.length)
  // the check above is worth nothing on a server that answers everything
  expect((await request.get('/no-such-page/')).status()).toBe(404)
})

test("What's new starts with the published version and names no later one", async ({ page, baseURL }) => {
  await watch(page, baseURL!)
  await page.goto('/changelog/')
  const versions = await page.locator('article[id^="v"]').evaluateAll((all) => all.map((a) => a.id.slice(1)))
  expect(versions[0]).toBe(PUBLISHED)
  const newestFirst = [...versions].sort((a, b) => b.localeCompare(a, 'en', { numeric: true }))
  expect(versions).toEqual(newestFirst)
  await expect(page.locator(`article[id="v${PUBLISHED}"]`)).toContainText(PUBLISHED)
})

test('the release feed is valid XML with the same versions, and the pages point to it', async ({ page, request, baseURL }) => {
  await watch(page, baseURL!)
  await page.goto('/changelog/')
  const versions = await page.locator('article[id^="v"]').evaluateAll((all) => all.map((a) => a.id))
  const address = await page.locator('link[rel="alternate"][type="application/atom+xml"]').getAttribute('href')
  const feed = await (await request.get(new URL(address!).pathname)).text()
  const { error, ids } = await page.evaluate((xml) => {
    const doc = new DOMParser().parseFromString(xml, 'application/xml')
    return {
      error: doc.querySelector('parsererror')?.textContent ?? null,
      ids: [...doc.querySelectorAll('entry > id')].map((id) => id.textContent!.split('#')[1]),
    }
  }, feed)
  expect(error).toBeNull()
  expect(ids).toEqual(versions)
})

test('every page has its own share picture, 1200 by 630, at a full address', async ({ request }) => {
  const pictures = new Set<string>()
  for (const path of PATHS) {
    const html = await (await request.get(path)).text()
    const address = /<meta property="og:image" content="([^"]+)"/.exec(html)?.[1] ?? ''
    expect(address, `og:image of ${path}`).toMatch(/^https:\/\//)
    expect(html).toContain(`<meta name="twitter:image" content="${address}"`)
    const picture = await request.get(new URL(address).pathname)
    expect(picture.status(), address).toBe(200)
    // a PNG holds its width and height in bytes 16 to 23
    const png = await picture.body()
    expect([png.readUInt32BE(16), png.readUInt32BE(20)], address).toEqual([1200, 630])
    pictures.add(address)
  }
  expect(pictures.size).toBe(PATHS.length)
})

for (const width of [1280, 375]) {
  test(`nothing invisible lies over the links around the download button at ${width} px`, async ({ page, baseURL }) => {
    await watch(page, baseURL!)
    await page.emulateMedia({ reducedMotion: 'reduce' })
    await page.setViewportSize({ width, height: 900 })
    await page.goto('/')
    const links = page.locator('#download a:visible')
    expect(await links.count()).toBeGreaterThan(3)
    // a trial click does everything but press: it fails when another element would get the click
    for (const link of await links.all()) await link.click({ trial: true, timeout: 3000 })
  })
}

test('the pause button stops everything that plays by itself, and starts it again', async ({ page, baseURL }) => {
  test.slow() // it waits at four demos to see that nothing moves
  await watch(page, baseURL!)
  await page.goto('/')
  const loops = () =>
    page.evaluate(() => document.getAnimations().filter((a) => a.playState === 'running' && a.effect!.getComputedTiming().iterations === Infinity).length)
  const typed = page.locator('.hero .gd-field').first()
  const pause = page.getByRole('button', { name: 'Pause animations' })
  await pause.scrollIntoViewIfNeeded()
  const before = await typed.innerHTML()
  await expect.poll(() => typed.innerHTML()).not.toBe(before)
  expect(await loops()).toBeGreaterThan(0)

  await pause.click()
  const play = page.getByRole('button', { name: 'Play animations' })
  await expect(play).toBeFocused()
  const moving = ['.hero .gd-field', '#features', '#rewrite', '#privacy']
  for (const part of moving) {
    const here = page.locator(part).first()
    await here.scrollIntoViewIfNeeded()
    await page.waitForTimeout(900) // entrances end
    const still = await here.innerText()
    await page.waitForTimeout(2800) // longer than any step of the demos
    expect(await here.innerText(), part).toBe(still)
    expect(await loops(), part).toBe(0)
  }

  await play.click()
  const held = await typed.innerHTML()
  await expect.poll(() => typed.innerHTML()).not.toBe(held)
})
