import { useEffect, useRef, useState } from 'react'
import { createPortal } from 'react-dom'
import { useLocation } from 'react-router-dom'
import { api, type WatchCard } from '../api'
import { epCode, TitleMark, useExtras, useTint } from './parts'
import { useSuspendPreviews } from './previewPolicy'

// Screensaver: left alone on Watch for a few minutes, Cue drifts through the
// household's own titles full screen, each picture slowly moving, with its
// logo, a line about it (a new episode, where you stopped, what's on your
// list) and a clock. Any key, click or move brings Watch back where it was.
// Never while something plays: on a player's page it comes once the video
// has been paused and left (over the full-screen player too). Not on phones
// (they lock themselves).

const IDLE_MS = 3 * 60_000
const SLIDE_MS = 9000

interface Slide {
  card: WatchCard
  line: string
  detail: string
}

// Yours (where you stopped, new episodes, your list) and ones you haven't
// watched (trending, "because you watched", the rest of Home), taken in
// turn, a new one first; the new ones shuffled each time.
function slidesFrom(rows: { key: string; title: string; items: WatchCard[] }[]): Slide[] {
  const mine: Slide[] = []
  const fresh: Slide[] = []
  const seen = new Set<string>()
  const add = (to: Slide[], c: WatchCard, line: string, detail: string) => {
    const k = `${c.kind}-${c.tmdbId}`
    // Horror, anime and adult titles never show here by themselves.
    if (!c.backdropUrl || c.quiet || seen.has(k)) return
    seen.add(k)
    to.push({ card: c, line, detail })
  }
  const yours = new Set(['continue', 'new-episodes', 'my-list'])
  const facts = (c: WatchCard) => [c.year, c.kind === 'tv' ? 'Series' : 'Movie'].filter(Boolean).join(' · ')
  for (const r of rows.filter((r) => yours.has(r.key))) {
    for (const c of r.items.slice(0, 8)) {
      if (r.key === 'new-episodes') add(mine, c, 'New episode', [epCode(c.season, c.episode), c.episodeTitle].filter(Boolean).join(' · '))
      else if (r.key === 'continue')
        add(mine, c, 'You stopped here', c.episode ? [epCode(c.season, c.episode), c.episodeTitle].filter(Boolean).join(' · ') : `${Math.round((c.progress ?? 0) * 100)}% watched`)
      else add(mine, c, 'On your list', facts(c))
    }
  }
  for (const r of rows.filter((r) => !yours.has(r.key))) {
    for (const c of r.items.slice(0, 10)) add(fresh, c, r.key.startsWith('trending') ? 'Trending this week' : r.title, facts(c))
  }
  for (let i = fresh.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1))
    ;[fresh[i], fresh[j]] = [fresh[j], fresh[i]]
  }
  const out: Slide[] = []
  for (let i = 0; out.length < 20 && (i < fresh.length || i < mine.length); i++) {
    if (i < fresh.length) out.push(fresh[i])
    if (i < mine.length && out.length < 20) out.push(mine[i])
  }
  return out
}

function allowedHere(): boolean {
  return matchMedia('(hover: hover)').matches
}

// A player's page (a title, a recording, a channel): the screensaver comes
// there only once the video has been left paused, never while it plays.
function playerPage(path: string): boolean {
  return /\/(play|recording)\//.test(path) || path.includes('/live/play/')
}
function videoPlaying(): boolean {
  return Array.from(document.querySelectorAll('video')).some((v) => !v.paused && !v.ended)
}

export default function Screensaver() {
  const { pathname } = useLocation()
  const [on, setOn] = useState(false)
  useSuspendPreviews(on)
  const [slides, setSlides] = useState<Slide[]>([])
  const [index, setIndex] = useState(0)
  // Where it shows: over the page, or inside the full-screen player (nothing
  // outside a full-screen element can be seen).
  const [host, setHost] = useState<Element | null>(null)
  const timer = useRef(0)

  // Watching for the household to leave the screen alone.
  useEffect(() => {
    if (!allowedHere()) return
    const player = playerPage(pathname) || pathname === '/watch/live'
    let generation = 0
    const busy = () => !!document.fullscreenElement && !player ||
      player && (videoPlaying() || !document.querySelector('video'))
    const arm = () => {
      const requested = ++generation
      window.clearTimeout(timer.current)
      if (document.hidden) return
      timer.current = window.setTimeout(() => {
        if (busy()) return arm()
        api
          .watchHome()
          .then((h) => {
            // A keypress, resumed playback or a route change while the
            // catalog was loading makes this idle check obsolete.
            if (requested !== generation || document.hidden) return
            if (busy()) return arm()
            const s = slidesFrom(h.rows)
            if (s.length < 2) return
            setSlides(s)
            setIndex(0)
            setHost(document.fullscreenElement)
            setOn(true)
          })
          .catch(() => undefined)
      }, IDLE_MS)
    }
    const events = ['pointermove', 'pointerdown', 'keydown', 'wheel', 'touchstart', 'scroll'] as const
    const reset = () => {
      setOn(false)
      arm()
    }
    events.forEach((e) => window.addEventListener(e, arm, { passive: true }))
    document.addEventListener('visibilitychange', reset)
    reset()
    return () => {
      generation++
      document.removeEventListener('visibilitychange', reset)
      window.clearTimeout(timer.current)
      events.forEach((e) => window.removeEventListener(e, arm))
    }
  }, [pathname])

  // Any key, click or move ends it (a short grace period, so the move that
  // was already happening as it started doesn't end it at once).
  useEffect(() => {
    if (!on) return
    const started = Date.now()
    const wake = () => {
      if (Date.now() - started > 800) setOn(false)
    }
    const events = ['pointermove', 'pointerdown', 'keydown', 'wheel', 'touchstart'] as const
    events.forEach((e) => window.addEventListener(e, wake, { passive: true }))
    // The video playing again (a watch party, a remote) ends it too.
    const played = () => setOn(false)
    document.addEventListener('play', played, true)
    const next = window.setInterval(() => setIndex((i) => i + 1), SLIDE_MS)
    return () => {
      events.forEach((e) => window.removeEventListener(e, wake))
      document.removeEventListener('play', played, true)
      window.clearInterval(next)
    }
  }, [on])

  if (!on || slides.length === 0) return null
  const show = <Show slides={slides} index={index} />
  return host && host.isConnected ? createPortal(show, host) : show
}

function Show({ slides, index }: { slides: Slide[]; index: number }) {
  const at = index % slides.length
  const now = slides[at]
  const ex = useExtras(now.card)
  useTint(ex?.colour)
  // The next picture loads while this one shows.
  const after = slides[(at + 1) % slides.length]
  const [clock, setClock] = useState(() => new Date())
  useEffect(() => {
    const t = window.setInterval(() => setClock(new Date()), 15_000)
    return () => window.clearInterval(t)
  }, [])
  return (
    <div className="wx-saver" role="dialog" aria-label="Screensaver: press any key to come back">
      {slides.map((s, i) => (
        <div
          key={`${s.card.kind}-${s.card.tmdbId}`}
          className={`wx-saver-pic${i === at ? ' show' : ''}`}
          style={{ backgroundImage: i === at || s === after ? `url(${s.card.backdropUrl})` : undefined }}
        />
      ))}
      <div className="wx-saver-shade" />
      <div className="wx-saver-clock">
        <b>{clock.toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' })}</b>
        <span>{clock.toLocaleDateString([], { weekday: 'long', month: 'long', day: 'numeric' })}</span>
      </div>
      <div className="wx-saver-caption" key={at}>
        <TitleMark title={now.card.title} logo={ex === undefined ? undefined : (ex?.logo ?? '')} />
        <p>
          <i />
          <b>{now.line}</b>
          {now.detail && <span>{now.detail}</span>}
        </p>
      </div>
      <p className="wx-saver-hint">Move the mouse or press a key to come back</p>
    </div>
  )
}
