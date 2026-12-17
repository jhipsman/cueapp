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
}
const errors = []
const browser = await chromium.launch()
async function open(path, options = {}) {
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
  await context.route('**/*', async route => {
    const url = new URL(route.request().url())
    const p = url.pathname
    if (url.origin !== origin) {
      errors.push('Unexpected origin ' + url.origin)
      return route.abort()
    }
    if (p === '/sample.webm') return route.fulfill({ path: sample, contentType: 'video/webm' })
    if (p.startsWith('/api/')) {
      let json = data[p] ?? []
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
      if (p.startsWith('/api/play/tmdb/')) {
        json = { title: 'Test movie', option: 1, options: 1, url: '/sample.webm', fileName: 'sample.webm', thumbs: 'sample' }
      }
      return route.fulfill({ json })
    }
    const file = route.request().isNavigationRequest() ? 'index.html' : p.slice(1)
    return route.fulfill({ path: fileURLToPath(new URL(file, dist)) })
  })
  await page.goto(origin + path)
  return { page, previews }
}

async function focused(page, selector) {
  await page.locator(selector + ':focus').waitFor()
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
  assert.deepEqual(errors, [])
  console.log('Phone sheet, navigation and page width passed')
} finally {
  await browser.close()
}
