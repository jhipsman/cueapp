// The nightly polish walk of the web app: signs in to a throwaway Cue, turns
// on demo mode (made-up titles and channels), and goes through Watch, the
// streaming side, on a desktop and a phone, with video recording on. Each move is marked in
// marks.json with its time in the video, so a reviewer can cut out each
// transition. Console errors and page crashes go to errors.json.
//
//   node tools/polish/web-walk.mjs http://localhost:8264 out/web
//
// Needs Playwright (require('playwright')) and a Cue with an admin
// "polish" / $POLISH_PASSWORD.
import { mkdirSync, writeFileSync, renameSync } from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'

const require = createRequire(import.meta.url)
const { chromium } = require('playwright')

const base = process.argv[2] ?? 'http://localhost:8264'
const out = path.resolve(process.argv[3] ?? 'polish-out/web')
const password = process.env.POLISH_PASSWORD ?? 'polish-walk-2026'
mkdirSync(out, { recursive: true })

// go moves to a Watch page the way a person does: by its link on screen
// (the menu, a card), so the recording shows Cue's own page change. A page
// whose link isn't showing (Live TV, My List, Ask Cue are in the More menu)
// is opened inside the app all the same (the router follows the address:
// no reload), so the recording still shows Cue's change, not a fresh load.
async function go(page, href) {
  const link = page.locator(`a[href="${href}"]:visible`).first()
  if (await link.count()) await link.click()
  else await inApp(page, href)
}

// inApp changes the address from inside the page and tells the router,
// which shows the page as a link would.
async function inApp(page, href) {
  await page.evaluate((to) => {
    window.history.pushState({}, '', to)
    window.dispatchEvent(new PopStateEvent('popstate'))
  }, href)
}

// clickFirst clicks the first visible element matching the selector (a
// title's card, a service), else opens the fallback address in the app. A
// step that had to is noted in errors.json (kind "walk"), so a walk that no
// longer finds what it clicks shows up in the morning review.
async function clickFirst(page, selector, fallback) {
  const link = page.locator(selector).filter({ visible: true }).first()
  if (await link.count()) await link.click()
  else {
    walkNotes.push(`nothing to click for ${selector}: opened ${fallback}`)
    await inApp(page, fallback)
  }
}
const walkNotes = []

// Where to go, in order: [name, how]. A string is a path (loaded); a
// function acts on the page. The walk is Watch, the streaming side people
// use every day: Home, Movies and Shows, a title and back, Live TV, Browse
// and a service, My List, Search, Ask Cue, Settings, and a menu. (Demo mode
// fills it with made-up titles and channels: src/demo.ts.)
const STEPS = [
  ['home', '/watch'],
  ['close-the-tour', async (page) => {
    const skip = page.getByRole('button', { name: /^skip$/i }).first()
    if (await skip.count()) await skip.click()
  }],
  ['movies', (page) => go(page, '/watch/movies')],
  ['shows', (page) => go(page, '/watch/shows')],
  // Watch's title cards are buttons (.wx-card), each opening its title's page.
  ['open-a-title', (page) => clickFirst(page, '.wx-card, a[href^="/watch/movie/"], a[href^="/watch/tv/"]', '/watch/movie/9302')],
  ['back', async (page) => page.goBack()],
  ['live-tv', (page) => go(page, '/watch/live')],
  ['browse', (page) => go(page, '/watch/browse')],
  ['a-service', (page) => clickFirst(page, 'a[href^="/watch/browse/service/"]', '/watch/browse/service/netflix')],
  ['my-list', (page) => go(page, '/watch/list')],
  ['search', async (page) => {
    await go(page, '/watch/search')
    const box = page.locator('input[type="search"], input[type="text"]').first()
    if (await box.count()) await box.pressSequentially('harbor', { delay: 60 })
  }],
  ['ask-cue', (page) => go(page, '/watch/ask')],
  ['settings', (page) => go(page, '/watch/settings/playback')],
  ['open-a-menu', async (page) => {
    const more = page.getByRole('button', { name: /more|menu|account|profile/i }).first()
    if (await more.count()) await more.click()
  }],
]

const VIEWPORTS = [
  ['desktop', { width: 1440, height: 900 }],
  ['phone', { width: 390, height: 844 }],
]

const errors = []
const marks = {}
const browser = await chromium.launch()
for (const [vpName, viewport] of VIEWPORTS) {
  const dir = path.join(out, vpName)
  mkdirSync(dir, { recursive: true })
  const context = await browser.newContext({ viewport, deviceScaleFactor: 1, recordVideo: { dir, size: viewport }, colorScheme: 'dark' })
  const res = await context.request.post(base + '/api/auth/login', { data: { username: 'polish', password } })
  if (!res.ok()) throw new Error(`sign-in failed: ${res.status()} ${await res.text()}`)
  await context.addInitScript(() => {
    try {
      localStorage.setItem('cue-demo', '1')
    } catch {}
  })
  const page = await context.newPage()
  page.on('console', (m) => {
    if (m.type() === 'error') errors.push({ viewport: vpName, url: page.url(), kind: 'console', text: m.text().slice(0, 2000) })
  })
  // A request the server failed (5xx): its address, which the console's
  // "Failed to load resource" doesn't say.
  page.on('response', (r) => {
    if (r.status() >= 500) errors.push({ viewport: vpName, url: page.url(), kind: 'http', text: `${r.status()} ${r.request().method()} ${r.url().replace(base, '')}` })
  })
  page.on('pageerror', (e) => errors.push({ viewport: vpName, url: page.url(), kind: 'crash', text: `${e.name}: ${e.message}\n${e.stack ?? ''}`.slice(0, 4000) }))

  const t0 = Date.now()
  marks[vpName] = []
  for (const [name, how] of STEPS) {
    const at = (Date.now() - t0) / 1000
    try {
      if (typeof how === 'string') await page.goto(base + how, { waitUntil: 'domcontentloaded' })
      else await how(page)
      await page.waitForLoadState('networkidle', { timeout: 8000 }).catch(() => {})
    } catch (e) {
      errors.push({ viewport: vpName, url: page.url(), kind: 'step', text: `${name}: ${e.message}` })
    }
    for (const note of walkNotes.splice(0)) errors.push({ viewport: vpName, url: page.url(), kind: 'walk', text: `${name}: ${note}` })
    // Let the motion play out, then keep a still of where it settled.
    await page.waitForTimeout(1600)
    await page.screenshot({ path: path.join(dir, `${String(marks[vpName].length + 1).padStart(2, '0')}-${name}.png`) })
    marks[vpName].push({ step: name, start: at, end: (Date.now() - t0) / 1000, url: page.url().replace(base, '') })
  }
  const video = page.video()
  await context.close()
  if (video) renameSync(await video.path(), path.join(dir, 'walk.webm'))
}
await browser.close()
writeFileSync(path.join(out, 'marks.json'), JSON.stringify(marks, null, 2))
writeFileSync(path.join(out, 'errors.json'), JSON.stringify(errors, null, 2))
console.log(`web walk: ${Object.values(marks).flat().length} steps, ${errors.length} errors -> ${out}`)
