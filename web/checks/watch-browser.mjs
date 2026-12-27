// Exercise the built Watch UI with no Cue instance, account or provider.
// Every request stays in Playwright, including the bundled LG test movie.
import assert from 'node:assert/strict'
import { fileURLToPath } from 'node:url'
import { chromium } from 'playwright'

const origin = 'http://localhost:18264'
const sample = fileURLToPath(new URL('../../lgtv/test/walk.webm', import.meta.url))
const dist = new URL('../dist/', import.meta.url)
const cards = Array.from({ length: 12 }, (_, i) => ({
  kind: 'movie', tmdbId: 7000 + i, title: 'Movie ' + i, year: 2020,
  backdropUrl: '/landing/hero.jpg', posterUrl: '/landing/title.jpg',
}))
// The same titles in two positions catch restores by title alone.
const rows = ['popular', 'originals'].map(key => ({ key, title: key, items: cards }))
const data = {
  '/api/onboarding/status': { firstRunNeeded: false, streamingOnly: true },
  '/api/auth/me': { id: 1, username: 'Viewer', role: 'member' },
  '/api/modules': { streamingOnly: true },
  '/api/profiles': { profiles: [{ id: 1, name: 'Viewer', main: true, avatar: 'teal' }], active: 1 },
  '/api/me/prefs': { tourSeen: '1' },
  '/api/settings/streaming/setup': { movieInfo: true, streams: true, liveTV: false },
  '/api/watch/home': { hero: cards[0], rows },
  '/api/watch/browse': { services: [{ key: 'test', name: 'Test channel' }], collections: [], franchises: [] },
  '/api/watch/browse/service/test': { key: 'test', name: 'Test channel', rows },
  '/api/watch/ask': { ready: true },
  '/api/watch/trailers': { mixes: [
    { key: 'for-you', title: 'For you', from: '#E50914', to: '#7A0BC0' },
    { key: 'documentary', title: 'Documentary', from: '#11998E', to: '#38EF7D' },
  ] },
  '/api/watch/trailers/for-you': { items: cards.slice(0, 4).map((c, i) => ({ ...c, trailer: 'yt' + i })) },
  '/api/watch/trailers/documentary': { items: cards.slice(4, 6).map((c, i) => ({ ...c, trailer: 'doc' + i })) },
}
const errors = []
const browser = await chromium.launch()
async function open(path, options = {}, { stream = false, overrides = {} } = {}) {
  const context = await browser.newContext({ viewport: { width: 1280, height: 720 }, ...options })
  const page = await context.newPage()
  page.setDefaultTimeout(8000)
  page.on('pageerror', e => errors.push(e.message))
  page.on('console', e => {
    if (e.text().includes('Cue: a page failed to draw')) errors.push(e.text())
  })
  // A two-core CI runner otherwise selects Light mode on the desktop.
  if (!path.includes('device=webos')) {
    await page.addInitScript(() => localStorage.setItem('cue-lite', 'off'))
  }
  const previews = []
  const youtube = []
  if (stream) {
    // Playwright route.fulfill buffers a complete response. Hold the second
    // record here so the test can interact with Home before it arrives.
    await page.addInitScript(({ home }) => {
      const real = window.fetch.bind(window)
      window.homeRequests = 0
      window.fetch = async (input, init) => {
        if (input !== '/api/watch/home?progressive=1') return real(input, init)
        window.homeRequests++
        window.homeSignal = init.signal
        const encode = value => new TextEncoder().encode(JSON.stringify(value) + '\n')
        return new Response(new ReadableStream({
          start(controller) {
            const row = home.rows[0]
            const resume = { key: 'continue', title: 'Continue watching', items: [{ ...row.items[1], progress: 0.5, quiet: true }] }
            controller.enqueue(encode({ partial: true, rows: [resume] }))
            window.addShelf = () => controller.enqueue(encode({
              partial: true, hero: home.hero, rows: [resume, { ...row, items: row.items.slice(0, 6) }],
            }))
            window.finishHome = () => {
              controller.enqueue(encode({ ...home, rows: [resume, ...home.rows] }))
              controller.close()
            }
            window.dropHome = () => controller.error(new TypeError('connection closed'))
          },
        }), { headers: { 'Content-Type': 'application/x-ndjson' } })
      }
    }, { home: data['/api/watch/home'] })
  }
  await context.route('**/*', async route => {
    const url = new URL(route.request().url())
    const p = url.pathname
    // The trailer feed's YouTube players: a blank page stands in.
    if (url.origin === 'https://www.youtube-nocookie.com') {
      youtube.push(p)
      return route.fulfill({ contentType: 'text/html', body: '<html><body style="background:#111"></body></html>' })
    }
    if (url.origin !== origin) {
      errors.push('Unexpected origin ' + url.origin)
      return route.abort()
    }
    if (p === '/sample.webm') return route.fulfill({ path: sample, contentType: 'video/webm' })
    if (p.startsWith('/api/')) {
      if (p === '/api/auth/me' && overrides[p] === null) return route.fulfill({ status: 401, json: { error: 'Sign in required' } })
      let json = overrides[p] ?? data[p] ?? []
      if (p === '/api/watch/ask' && route.request().method() === 'POST') json = { reply: 'Try these', cards: cards.slice(0, 3) }
      if (p.startsWith('/api/watch/providers/')) json = { free: [], subscription: [] }
      if (p.startsWith('/api/watch/movie/')) {
        const card = cards.find(c => p.endsWith('/' + c.tmdbId))
        json = { ...card, more: [], cast: [], genres: [] }
      }
      if (p.startsWith('/api/watch/preview/')) {
        previews.push(p)
        json = { url: '/sample.webm' }
      }
      if (p.startsWith('/api/play/versions/')) {
        json = { title: 'Test movie (2020)', versions: [
          { option: 1, id: 'aaa111', release: 'Test.Movie.2020.2160p.WEB-DL.DDP5.1.Atmos.DV.HEVC-GRP', sizeBytes: 18.4 * 2 ** 30, source: 'Comet', resolution: '4K', hdr: 'Dolby Vision', audio: 'DD+ Atmos 5.1', video: 'HEVC', kind: 'WEB-DL' },
          { option: 2, id: 'bbb222', release: 'Test.Movie.2020.1080p.BluRay.x264.DTS-HD.MA.5.1-GRP', sizeBytes: 12.1 * 2 ** 30, source: 'Cue', resolution: '1080p', audio: 'DTS-HD MA 5.1', video: 'H.264', kind: 'BluRay' },
        ] }
      }
      if (p.startsWith('/api/play/tmdb/')) {
        json = { title: 'Test movie', option: 1, options: 1, url: '/sample.webm', fileName: 'sample.webm', thumbs: 'sample' }
      }
      return route.fulfill({ json })
    }
    const file = route.request().isNavigationRequest() ? 'index.html' : p.slice(1)
    return route.fulfill({ path: fileURLToPath(new URL(file, dist)) })
  })
  await page.goto(origin + path)
  return { page, previews, youtube }
}

async function focused(page, selector) {
  await page.locator(selector + ':focus').waitFor()
}

async function checkEntryRoutes() {
  const loadedManager = page => page.evaluate(() =>
    performance.getEntriesByType('resource').some(e => e.name.includes('/assets/ManagerRoutes-')))
  const { page: guest } = await open('/', {}, { overrides: { '/api/auth/me': null } })
  await guest.getByRole('link', { name: 'Sign in', exact: true }).click()
  await guest.locator('form.auth-card input[autocomplete="username"]').waitFor()
  assert.equal(guest.url(), origin + '/login')
  assert.equal(await loadedManager(guest), false)
  await guest.context().close()

  const manager = {
    '/api/onboarding/status': { firstRunNeeded: false, streamingOnly: false },
    '/api/auth/me': { id: 1, username: 'Viewer', role: 'admin' },
    '/api/modules': { streamingOnly: false },
    '/api/settings': { onboardingDone: true },
    '/api/library/import/active': { jobs: [], batches: [] },
    '/api/system/stats': { app: {}, disks: [] },
    '/api/system/problems': { counts: { unreadErrors24h: 0 } },
    '/api/dashboard': {
      library: {
        movies: { total: 0, downloaded: 0, missing: 0, downloading: 0 },
        series: { total: 0, episodes: 0, episodesDownloaded: 0, episodesMissing: 0 },
        wanted: { movies: 0, episodes: 0 }, sizeBytes: 0, qualities: [],
      },
      folders: [], active: [], recentlyAdded: [], recentDownloads: [], upcoming: [], health: [],
      setup: { indexers: 0, usenetServers: 0, vpnConnected: false, torrentsReady: false, mediaServers: 0 },
    },
  }
  const { page: dashboard } = await open('/', {}, { overrides: manager })
  await dashboard.locator('.app-shell .dashboard h1').filter({ hasText: 'Viewer' }).waitFor()
  assert.equal(dashboard.url(), origin + '/')
  assert.equal(await loadedManager(dashboard), true)
  await dashboard.context().close()

  const { page: member } = await open('/settings/system')
  const username = member.locator('.profile-cols input[autocomplete="username"]')
  await username.waitFor()
  assert.equal(await username.inputValue(), 'Viewer')
  assert.equal(member.url(), origin + '/settings/profile')
  assert.equal(await member.locator('a[href="/settings/system"]').count(), 0)
  await member.context().close()

  // Even an administrator must be on the main profile to open the manager.
  const { page: other } = await open('/settings/system', {}, { overrides: {
    ...manager,
    '/api/profiles': {
      profiles: [...data['/api/profiles'].profiles, { id: 2, name: 'Guest', main: false, avatar: 'blue' }],
      active: 2,
    },
  } })
  await other.locator('.wx-hero .wx-btn.play').waitFor()
  assert.equal(other.url(), origin + '/watch')
  assert.equal(await loadedManager(other), false)
  await other.context().close()
  console.log('Signed-out entry, manager dashboard, member redirect and main profile guard passed')
}

async function returnToCard(page, tv) {
  const service = '.wx-network[href="/watch/browse/service/test"]'
  const target = '[data-tv-row="originals"] [data-tv-focus="/watch/movie/7009"]'
  if (!tv) {
    await page.locator(service).waitFor()
    await page.keyboard.press('Tab')
  }
  await page.locator(service).press('Enter')
  await page.locator('[data-tv-row="originals"] .wx-card').first().focus()
  if (tv) {
    for (let i = 0; i < 9; i++) await page.keyboard.press('ArrowRight')
    await focused(page, target)
  } else await page.locator(target).focus()
  await page.keyboard.press('Enter')
  await page.locator('.wx-titlepage .wx-btn.play').waitFor()
  const back = () => tv ? page.keyboard.press('Escape') : page.goBack()
  await back()
  await focused(page, target)
  await page.waitForFunction(selector => {
    const r = document.querySelector(selector)?.getBoundingClientRect()
    return r && r.left >= 0 && r.right <= innerWidth && r.bottom > 0 && r.top < innerHeight
  }, target)
  await back()
  await focused(page, service)
}

try {
  const { page: home } = await open('/login', {}, { stream: true })
  const resumeCard = '[data-tv-row="continue"] .wx-card'
  await home.locator(resumeCard).focus()
  assert.equal(await home.locator('.wx-hero .wx-btn.play').count(), 0)
  await home.evaluate(() => window.addShelf())
  await home.locator('.wx-hero .wx-btn.play').waitFor()
  await focused(home, resumeCard)
  const firstRow = '[data-tv-row="popular"] .wx-card'
  const moreRows = '[data-tv-row="originals"] .wx-card'
  assert.equal(await home.locator(firstRow).count(), 6)
  assert.equal(await home.locator(moreRows).count(), 0)
  await home.locator(firstRow).first().focus()
  await home.evaluate(() => window.finishHome())
  await home.locator(moreRows).first().waitFor()
  await focused(home, firstRow)
  assert.equal(await home.locator(firstRow).count(), cards.length)
  assert.equal(await home.evaluate(() => window.homeRequests), 1)
  assert(!await home.evaluate(() => performance.getEntriesByType('resource').some(e => /assets\/(ManagerRoutes|demo)-/.test(e.name))))
  await home.context().close()

  const { page: interrupted } = await open('/', {}, { stream: true })
  await interrupted.locator(resumeCard).waitFor()
  await interrupted.evaluate(() => window.dropHome())
  await interrupted.getByText(/Some rows couldn/).waitFor()
  await interrupted.locator(resumeCard).click()
  await interrupted.locator('.wx-titlepage .wx-btn.play').waitFor()
  await interrupted.waitForFunction(() => window.homeSignal.aborted)
  await interrupted.context().close()
  const { page: leaving } = await open('/watch', {}, { stream: true })
  await leaving.locator(resumeCard).click()
  await leaving.waitForFunction(() => window.homeSignal.aborted)
  await leaving.evaluate(() => window.finishHome())
  await leaving.locator('.wx-titlepage .wx-btn.play').waitFor()
  assert.equal(await leaving.locator(moreRows).count(), 0)
  await leaving.context().close()
  console.log('Early Home titles, delayed rows, focus, interrupted responses and navigation passed')

  const { page: tv, previews } = await open('/watch/browse?device=webos')
  await focused(tv, '.wx-browse-quick-tile.soon')
  await returnToCard(tv, true)
  await tv.locator('.wx-more').press('Enter')
  await focused(tv, '.wx-allmenu button')
  await tv.keyboard.press('ArrowRight')
  await focused(tv, '.wx-allmenu button')
  await tv.goBack()
  await focused(tv, '.wx-more')
  await tv.locator('.wx-menu-button').press('Enter')
  await focused(tv, '.wx-menu-list button')
  await tv.keyboard.press('Escape')
  await focused(tv, '.wx-menu-button')
  await tv.locator('.wx-ask-btn').press('Enter')
  await focused(tv, '.wx-ask-ideas button:first-child')
  await tv.keyboard.press('Enter')
  const pick = '.wx-ask [data-tv-focus="/watch/movie/7001"]'
  await tv.locator(pick).press('Enter')
  await focused(tv, '.wx-titlepage .play')
  await tv.keyboard.press('Escape')
  await focused(tv, pick)
  await tv.keyboard.press('Escape')
  await focused(tv, '.wx-ask-btn')
  await tv.locator('.wx-brand').press('Enter')
  await focused(tv, '.wx-hero .wx-btn.play')
  assert(await tv.locator('html').evaluate(el => el.classList.contains('lite')))
  await tv.waitForTimeout(700) // past the banner preview delay
  assert.deepEqual(previews, [])
  // The LG remote can send only a numeric code, without Escape.
  const hardwareBack = () => tv.evaluate(() => document.activeElement.dispatchEvent(
    new KeyboardEvent('keydown', { keyCode: 461, bubbles: true, cancelable: true }),
  ))
  await tv.keyboard.press('Enter')
  const speedButton = '.vx-pop-wrap button[aria-label="Playback speed"]'
  await tv.locator(speedButton).press('Enter')
  await focused(tv, '.vx-pop [aria-checked="true"]')
  assert.equal(await hardwareBack(), false, 'the player menu must consume remote Back')
  await focused(tv, speedButton)
  assert.equal(await hardwareBack(), false, 'the next Back leaves the player')
  await focused(tv, '.wx-hero .wx-btn.play')
  await tv.context().close()
  console.log('TV focus, menu Back, Ask Cue and Light mode passed')

  const { page } = await open('/watch/browse')
  await returnToCard(page, false)
  await page.locator('.wx-brand').click()
  const trailer = page.locator('.wx-hero-trailer video')
  await trailer.waitFor()
  const old = await trailer.elementHandle()
  await page.locator('.wx-more').click()
  await trailer.waitFor({ state: 'detached' })
  assert(await old.evaluate(v => v.paused && !v.hasAttribute('src')))
  await page.keyboard.press('Escape')
  await focused(page, '.wx-more')
  await trailer.waitFor()
  // Hold progress until a stream is ready. A quick metadata event mustn't
  // consume an empty resume position while that request is still pending.
  let release, pending = false
  const progress = new Promise(resolve => { release = resolve })
  await page.route('**/api/watch/progress/movie/7000**', async route => {
    pending = true
    await progress
    await route.fulfill({ json: { finished: false, position: 0, duration: 12 } })
  })
  const stream = page.waitForResponse(r => r.url().includes('/api/play/tmdb/'))
  await page.locator('.wx-hero .wx-btn.play').click()
  await stream
  const video = page.locator('.wx-player video')
  await page.locator('.wx-player').waitFor()
  assert(pending)
  assert.equal(await video.count(), 0)
  release()
  await video.waitFor()
  await page.waitForFunction(() => document.querySelector('.wx-player video')?.currentTime > 0)
  for (const [key, paused] of [['MediaPause', true], ['MediaPause', true], ['MediaPlay', false], ['MediaPlay', false]]) {
    // media keys below use DOM names even when Chromium has no key mapping
    await page.evaluate(key => window.dispatchEvent(new KeyboardEvent('keydown', { key, cancelable: true })), key)
    assert.equal(await video.evaluate(v => v.paused), paused)
  }
  const speed = '.vx-pop-wrap button[aria-label="Playback speed"]'
  await page.locator(speed).press('Enter')
  await focused(page, '.vx-pop [aria-checked="true"]')
  await page.keyboard.press('ArrowDown')
  await focused(page, '.vx-pop [aria-checked="false"]')
  await page.keyboard.press('Escape')
  await focused(page, speed)
  assert.equal(await page.locator('.vx-pop').count(), 0)
  assert(await video.isVisible())
  const frames = []
  await page.route('**/api/thumb?*', route => {
    frames.push(new URL(route.request().url()).searchParams.get('t'))
    return route.fulfill({ path: fileURLToPath(new URL('landing/title.jpg', dist)) })
  })
  // Cross a ten-second boundary while scrubbing. Only the last frame
  // should reach the server. The timestamp moves on every pointer event.
  await page.locator('.vx-bar').evaluate(async bar => {
    const { left, width } = bar.getBoundingClientRect()
    for (const fraction of [0.2, 0.94]) {
      bar.dispatchEvent(new PointerEvent('pointermove', { bubbles: true, clientX: left + width * fraction }))
      await new Promise(requestAnimationFrame)
    }
  })
  await page.locator('.vx-tip img[src]').waitFor()
  await page.waitForFunction(() => document.querySelector('.vx-tip img')?.naturalWidth > 0)
  assert.deepEqual(frames, ['10'])
  // Drop the progress response altogether on the next start. Playback
  // should still become available within the browser test's time limit.
  await page.locator('.vx-icon[aria-label="Back"]').click()
  await page.locator('.wx-hero .wx-btn.play').waitFor()
  let stuck
  await page.route('**/api/watch/progress/movie/7000**', route => { stuck = route })
  await page.locator('.wx-hero .wx-btn.play').click()
  await video.waitFor()
  assert(stuck)
  await stuck.abort()
  await page.waitForFunction(() => document.querySelector('.wx-player video')?.currentTime > 0)
  await page.context().close()
  console.log('Desktop keyboard return, preview cleanup, progress, media keys and speed menu passed')

  const { page: phone } = await open('/watch', { viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true })
  await phone.locator('.wx-tabs button').tap()
  await phone.locator('.wx-allmenu.sheet').getByRole('button', { name: /^Browse/ }).tap()
  await phone.locator('.wx-browse').waitFor()
  assert.equal(await phone.locator('.wx-allmenu').count(), 0)
  assert(await phone.evaluate(() => document.documentElement.scrollWidth <= innerWidth))
  await phone.context().close()
  console.log('Phone sheet, navigation and page width passed')

  // The trailer feed: this trailer and the next load (the next one ahead of
  // time), ↓ flips, the place is kept, Not interested drops the title.
  const { page: feed, youtube } = await open('/watch/trailers')
  await feed.getByText('1 of 4').waitFor()
  await feed.waitForFunction(() => document.querySelectorAll('.wx-trailers-stage iframe').length === 2)
  assert(youtube.some(p => p.endsWith('/embed/yt0')) && youtube.some(p => p.endsWith('/embed/yt1')))
  await feed.keyboard.press('ArrowDown')
  await feed.getByText('2 of 4').waitFor()
  assert.equal(await feed.evaluate(() => localStorage.getItem('cue-trailers-at-for-you')), 'movie-7001')
  const thumbs = []
  await feed.route('**/api/watch/thumb/**', route => { thumbs.push(route.request().postDataJSON()); return route.fulfill({ json: { thumb: 'down' } }) })
  await feed.getByRole('button', { name: 'Not interested' }).click()
  await feed.getByText('2 of 3').waitFor()
  assert.deepEqual(thumbs, [{ thumb: 'down' }])
  await feed.getByRole('button', { name: 'Documentary' }).click()
  await feed.getByText('1 of 2').waitFor()
  if (process.env.CUE_SHOTS) await feed.screenshot({ path: process.env.CUE_SHOTS + '/web-trailers.png' })
  await feed.context().close()
  console.log('Trailer feed flips, keeps its place, drops Not interested and switches mix')

  // The version list: ?choose=1 (a title page's Choose a version) opens on
  // it, and the one picked is the one asked for.
  const chooser = await open('/watch/play/movie/7000?choose=1')
  const asked = []
  chooser.page.on('request', r => { if (r.url().includes('/api/play/tmdb/')) asked.push(new URL(r.url()).search) })
  await chooser.page.locator('.wx-versions .wx-version').nth(1).waitFor()
  assert.equal(await chooser.page.locator('.wx-versions .wx-version').count(), 2)
  assert.equal(asked.length, 0, 'nothing plays before a version is picked')
  if (process.env.CUE_SHOTS) await chooser.page.screenshot({ path: process.env.CUE_SHOTS + '/web-versions.png' })
  await chooser.page.locator('.wx-version[data-option="2"]').click()
  await chooser.page.locator('.wx-player video').waitFor()
  assert(asked.some(q => q.includes('option=2') && q.includes('pick=bbb222')), asked.join(' '))
  await chooser.page.context().close()
  console.log('Version list opens first and plays the one picked')

  await checkEntryRoutes()
  assert.deepEqual(errors, [])
} finally {
  await browser.close()
}
