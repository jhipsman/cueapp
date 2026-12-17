// Cue on a TV: the Fire TV / Google TV app shows Watch in a web view and
// adds window.CueTV. There, the remote's arrows move between buttons and
// cards (spatial navigation), OK presses, and Play hands the video to the
// app's own player, which plays every format (MKV, HEVC, Dolby, DTS).

export interface CueTVBridge {
  play(json: string): void
  changeServer(): void
}

declare global {
  interface Window {
    CueTV?: CueTVBridge
    cueTvPlayerDone?: (r: TVPlayerResult) => void
  }
}

export interface TVPlayerResult {
  reason: 'ended' | 'next' | 'error' | 'back' | 'channel-up' | 'channel-down' | 'other' | 'nosound' | 'channel'
  position: number // seconds
  duration: number // seconds
  message?: string
}

export function onTV(): boolean {
  return typeof window !== 'undefined' && !!window.CueTV
}

// onLG: Cue's LG TV app (webOS), which opens Watch in the TV's own web
// engine with ?device=webos (kept for the visit), or any webOS browser.
// There's no Cue player there: videos play in the page, as on a computer.
let lgVisit = false
let checkedSearch: string | undefined
export function onLG(): boolean {
  if (typeof window === 'undefined') return false
  // Every card checks the layout. Read the launch hint once, without
  // synchronously writing session storage for every poster in the catalog.
  if (lgVisit) return true
  const search = window.location.search
  if (checkedSearch === search) return false
  checkedSearch = search
  const launched = new URLSearchParams(search).get('device') === 'webos'
  lgVisit = launched || /Web0S|webOS/i.test(navigator.userAgent)
  try {
    if (launched) sessionStorage.setItem('cue-device', 'webos')
    else if (!lgVisit) lgVisit = sessionStorage.getItem('cue-device') === 'webos'
  } catch {
    // Keep the hint in memory if the TV has disabled storage.
  }
  return lgVisit
}

// tvRemote: on a TV, worked with a remote (the TV app's web view, or the
// LG app): arrows move between buttons, layouts are the TV's.
export function tvRemote(): boolean {
  return onTV() || onLG()
}

const FOCUSABLE = 'a[href], button:not([disabled]), input:not([disabled]), select:not([disabled]), textarea:not([disabled]), [tabindex]:not([tabindex="-1"])'
const OVERLAY = 'dialog[open], [aria-modal="true"], [data-tv-menu], .vx-pop'
const ROW = '.wx-row-scroll, .wx-chips, .wx-ask-ideas, .wx-network-row'

export function reducedMotion(): boolean {
  return document.documentElement.classList.contains('lite') || !!window.matchMedia?.('(prefers-reduced-motion: reduce)').matches
}

export function backKey(e: KeyboardEvent): boolean {
  return e.key === 'Escape' || (tvRemote() && (e.key === 'GoBack' || e.key === 'BrowserBack' || e.keyCode === 461))
}

// Keep D-pad movement inside the front dialog, including when a portal
// mounts over a page that still has its own focusable cards.
function scope(): ParentNode {
  const dialogs = Array.from(document.querySelectorAll<HTMLElement>(OVERLAY))
  return dialogs.reverse().find(visible) ?? document
}

function visible(el: HTMLElement): boolean {
  return usable(el, el.getBoundingClientRect())
}

function usable(el: HTMLElement, r: DOMRect): boolean {
  if (el.matches(':disabled, [tabindex="-1"], .wx-skeleton') || el.closest('[hidden], [inert], [aria-disabled="true"]')) return false
  if (r.width === 0 || r.height === 0) return false
  const st = getComputedStyle(el)
  return st.visibility !== 'hidden' && st.display !== 'none' && el.closest('[aria-hidden="true"]') === null
}

type Dir = 'up' | 'down' | 'left' | 'right'

// best finds the element to move to from `from` in direction dir: the
// nearest one that lies that way, preferring ones in line with it.
function best(from: HTMLElement, dir: Dir, root: ParentNode): HTMLElement | null {
  const a = from.getBoundingClientRect()
  const ax = a.left + a.width / 2
  const ay = a.top + a.height / 2
  let pick: HTMLElement | null = null
  let pickScore = Infinity
  for (const el of Array.from(root.querySelectorAll<HTMLElement>(FOCUSABLE))) {
    if (el === from) continue
    const b = el.getBoundingClientRect()
    const bx = b.left + b.width / 2
    const by = b.top + b.height / 2
    let main: number
    let cross: number
    switch (dir) {
      case 'up':
        main = a.top - b.bottom
        cross = Math.abs(bx - ax)
        if (by >= ay - 1) continue
        break
      case 'down':
        main = b.top - a.bottom
        cross = Math.abs(bx - ax)
        if (by <= ay + 1) continue
        break
      case 'left':
        main = a.left - b.right
        cross = Math.abs(by - ay)
        if (bx >= ax - 1) continue
        break
      default:
        main = b.left - a.right
        cross = Math.abs(by - ay)
        if (bx <= ax + 1) continue
    }
    // Overlapping in the direction of travel counts as right next to it.
    const score = Math.max(main, 0) + cross * 2
    if (score < pickScore && usable(el, b)) {
      pickScore = score
      pick = el
    }
  }
  return pick
}

function firstFocusable(root: ParentNode = scope(), fallback = true): HTMLElement | null {
  // The main thing on the page, in this order: Play, a profile, the channel
  // playing (or the first) in the TV guide, a poster, an episode, a button.
  const order = ['.wx-hero .wx-btn.play', '.wx-who-tile', '.wx-guide-row.playing .wx-guide-chan-play', '.wx-guide-chan-play', '.wx-browse-quick-tile', '.wx-card', '.wx-ask-ideas button', '.wx-ep', '.wx-set-nav a.on', '.wx-set-nav a', '.wx-btn']
  for (const sel of order) {
    const main = Array.from(root.querySelectorAll<HTMLElement>(sel)).find((el) => el.matches(FOCUSABLE) && visible(el))
    if (main) return main
  }
  // Avoid jumping to the permanent navigation bar while a slow page loads.
  if (root === document) {
    const view = document.querySelector('.wx-view')
    if (view) {
      const content = Array.from(view.querySelectorAll<HTMLElement>(FOCUSABLE)).find(visible)
      if (content || !fallback) return content ?? null
    }
  }
  return Array.from(root.querySelectorAll<HTMLElement>(FOCUSABLE)).find(visible) ?? null
}

// scrollBoxes brings el into view inside the boxes around it that scroll
// up and down by themselves (Live TV's group menu, the guide), and says
// whether there were any.
function scrollBoxes(el: HTMLElement, behavior: ScrollBehavior): boolean {
  let any = false
  for (let p = el.parentElement; p && p !== document.body && p !== document.documentElement; p = p.parentElement) {
    if (!/(auto|scroll)/.test(getComputedStyle(p).overflowY) || p.scrollHeight <= p.clientHeight + 1) continue
    any = true
    const pr = p.getBoundingClientRect()
    const er = el.getBoundingClientRect()
    const pad = 24
    if (er.top < pr.top + pad) p.scrollBy({ top: er.top - pr.top - pad, behavior })
    else if (er.bottom > pr.bottom - pad) p.scrollBy({ top: er.bottom - pr.bottom + pad, behavior })
  }
  return any
}

// Where the highlight was on each page, to put it back there when coming
// back (Back from a title to the row it was opened from).
const lastFocus = new Map<string, { id: string; row: string | null }>()
function rememberFocus(el: HTMLElement) {
  if (el.closest(OVERLAY) || el.matches('input[type="password"]')) return
  // A browser focuses the persistent search box before its onFocus route
  // change. Remembering it on Home would navigate straight back to Search.
  if (el.matches('.wx-search input') && !window.location.pathname.endsWith('/search')) return
  const page = here()
  const description = describe(el)
  if (!description) return
  lastFocus.delete(page)
  lastFocus.set(page, { id: description, row: rowKey(el) })
  if (lastFocus.size > 80) lastFocus.delete(lastFocus.keys().next().value!)
}
let restoreTimer: number | undefined
let keyboard = false
const here = () => window.history.state?.key ?? window.location.pathname + window.location.search
const rowKey = (el: Element) => el.closest('[data-tv-row]')?.getAttribute('data-tv-row') ?? null

function describe(el: Element): string {
  return el.getAttribute('data-tv-focus') || el.getAttribute('href') || el.getAttribute('title') || el.getAttribute('aria-label') || (el.textContent ?? '').trim().slice(0, 80)
}

function remembered(): HTMLElement | null {
  const want = lastFocus.get(here())
  if (!want) return null
  return Array.from(document.querySelectorAll<HTMLElement>(FOCUSABLE)).find((el) => describe(el) === want.id && rowKey(el) === want.row && visible(el)) ?? null
}

function focus(el: HTMLElement) {
  el.focus({ preventScroll: true })
  if (document.activeElement !== el) return
  const behavior = reducedMotion() ? 'instant' : 'smooth'
  if (el.closest(OVERLAY)) {
    el.scrollIntoView({ block: 'nearest', inline: 'nearest', behavior })
    return
  }
  // Inside the TV guide (its own scroll box): just bring the show into view.
  if (el.closest('.wx-guide')) {
    el.scrollIntoView({ block: 'nearest', inline: 'nearest', behavior })
    return
  }
  // Inside another box that scrolls by itself, like Live TV's group menu.
  if (!el.closest(ROW) && scrollBoxes(el, behavior)) return
  // In a row of posters: the row slides so the focused one sits near the
  // left, the way TV apps do, rather than jumping to the middle.
  const row = el.closest<HTMLElement>(ROW)
  if (row) {
    const rr = row.getBoundingClientRect()
    const er = el.getBoundingClientRect()
    const pad = 48
    if (er.left < rr.left + pad || er.right > rr.right - pad) {
      row.scrollBy({ left: er.left - rr.left - pad, behavior })
    }
  }
  // The page: the top bar and the banner show the top.
  const r = el.getBoundingClientRect()
  if (el.closest('.wx-nav, .wx-hero')) {
    window.scrollTo({ top: 0, behavior })
    return
  }
  // Home on a TV: the highlighted row comes up right under the banner,
  // which stays put.
  const banner = document.querySelector('.wx-tvhome .wx-hero')
  const section = el.closest<HTMLElement>('.wx-row, .wx-setup')
  if (banner && section) {
    const top = section.getBoundingClientRect().top - banner.getBoundingClientRect().bottom
    if (Math.abs(top) > 2) window.scrollBy({ top, behavior })
    return
  }
  // Anything else sits a third of the way down the screen.
  if (r.top < 60 || r.bottom > window.innerHeight - 40) {
    window.scrollBy({ top: r.top - window.innerHeight * 0.32, behavior })
  }
}

const KEYS: Record<string, Dir> = { ArrowUp: 'up', ArrowDown: 'down', ArrowLeft: 'left', ArrowRight: 'right' }

// Only the TV gets spatial navigation. In a browser the keyboard keeps its
// native behavior and Back restores the card from which a title was opened.
export function installTVNavigation(): () => void {
  const tv = tvRemote()
  // TVs give a web view a 960-pixel-wide page, which makes everything huge.
  // Laid out 1280 wide (a 720p screen) and scaled to fit, Cue looks the
  // size a TV app should.
  const meta = tv ? document.querySelector<HTMLMetaElement>('meta[name="viewport"]') : null
  const oldViewport = meta?.content
  if (tv) document.documentElement.classList.add('tv-mode')
  if (meta) meta.content = 'width=1280, user-scalable=no'
  const onKey = (e: KeyboardEvent) => {
    if (e.defaultPrevented || e.isComposing || e.ctrlKey || e.altKey || e.metaKey) return
    keyboard = true
    if (!tv) return
    // VideoControls handles LG playback keys itself when mounted.
    if (e.keyCode === 415 || e.keyCode === 19 || e.keyCode === 413) {
      if (document.querySelector('.vx')) return
      const v = document.querySelector('video')
      if (v) {
        e.preventDefault()
        if (e.keyCode === 415) void v.play()
        else v.pause()
      }
      return
    }
    const dir = KEYS[e.key]
    if (!dir) return
    const active = document.activeElement as HTMLElement | null
    const root = scope()
    if (root === document && (dir === 'up' || dir === 'down') && document.querySelector('.wx-live-preview.is-full')) return
    if (!active || active === document.body || !root.contains(active) || !visible(active)) {
      e.preventDefault()
      const first = firstFocusable(root)
      if (first) focus(first)
      return
    }
    // Typing in a box: left and right move the cursor, up and down leave it.
    if (active.isContentEditable || active.tagName === 'SELECT') return
    if (dir === 'left' || dir === 'right') {
      if (active.matches('.vx-bar, textarea, input') && !(active.matches('.wx-search input') && !(active as HTMLInputElement).value)) return
    }
    e.preventDefault()
    // The common case is holding Left/Right along one carousel. Only
    // search the page at a row boundary, or when moving between rows.
    const row = dir === 'left' || dir === 'right' ? active.closest<HTMLElement>(ROW) : null
    const within = row && root.contains(row) ? best(active, dir, row) : null
    const next = within ?? best(active, dir, root)
    if (next) focus(next)
  }
  // Let controls and dialogs that handle a key themselves go first.
  window.addEventListener('keydown', onKey)
  const onFocusIn = (e: FocusEvent) => {
    window.clearTimeout(restoreTimer)
    if ((tv || keyboard) && e.target instanceof HTMLElement && e.target !== document.body) rememberFocus(e.target)
  }
  const onPointer = () => {
    keyboard = false
    window.clearTimeout(restoreTimer)
  }
  document.addEventListener('focusin', onFocusIn)
  document.addEventListener('pointerdown', onPointer, true)
  return () => {
    window.removeEventListener('keydown', onKey)
    document.removeEventListener('focusin', onFocusIn)
    document.removeEventListener('pointerdown', onPointer, true)
    window.clearTimeout(restoreTimer)
    lastFocus.clear()
    keyboard = false
    if (tv) document.documentElement.classList.remove('tv-mode')
    if (meta) meta.content = oldViewport ?? ''
  }
}

// refocusSoon puts the focus on the page's main button after a page change,
// when nothing on the new page has it.
export function refocusSoon(back = false) {
  window.clearTimeout(restoreTimer)
  const tv = tvRemote()
  const page = here()
  if (!tv && !(back && keyboard && lastFocus.has(page))) return
  // Activating one of the persistent navigation links must enter its page.
  // A subsequent key or pointer movement cancels this handoff via focusin.
  const source = document.activeElement
  const fromBar = source?.closest('.wx-nav') && !source.matches('input')
  // The page may still be loading its rows: tried a few times.
  let tries = 0
  const attempt = () => {
    if (here() !== page || scope() !== document) return
    tries++
    const a = document.activeElement as HTMLElement | null
    const lost = !a || a === document.body || !document.body.contains(a) || !visible(a)
    if (!lost && !(fromBar && a === source)) return
    const previous = remembered()
    if (previous) {
      if (tv) focus(previous)
      else {
        previous.focus({ preventScroll: true })
        previous.scrollIntoView({ behavior: 'instant', block: 'nearest', inline: 'center' })
      }
      return
    }
    const pending = document.querySelector('.wx-view [data-tv-pending], .wx-view .wx-skeleton')
    const wait = tries < 20 && (pending || (tries < 5 && lastFocus.has(page)))
    const first = tv && !wait ? firstFocusable(document, tries >= 20) : null
    if (first) focus(first)
    else if (tries < 20) restoreTimer = window.setTimeout(attempt, 150)
  }
  restoreTimer = window.setTimeout(attempt, 80)
}
