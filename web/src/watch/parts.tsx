import { createContext, useContext, useEffect, useRef, useState, type PointerEvent } from 'react'
import { useNavigate } from 'react-router-dom'
import { api, type WatchCard, type WatchExtras, type WatchRatings } from '../api'
import Icon from '../components/Icon'
import { CardPreview, trailersAllowed } from './living'
import { tvRemote } from './tv'

// Building blocks shared by the Watch pages.

export function titleHref(c: { kind: string; tmdbId: number }): string {
  return `/watch/${c.kind}/${c.tmdbId}`
}

// ordinal is "1st", "2nd", "3rd", "4th", "11th", "22nd"...
export function ordinal(n: number): string {
  const t = n % 100
  const s = t >= 11 && t <= 13 ? 'th' : ({ 1: 'st', 2: 'nd', 3: 'rd' } as Record<number, string>)[n % 10] ?? 'th'
  return `${n}${s}`
}

const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December']

// shortDate is "March 4th" (or "March 4th, 2027" in another year).
export function shortDate(day: string): string {
  const m = /^(\d{4})-(\d{2})-(\d{2})/.exec(day)
  if (!m) return day
  const [y, mo, d] = [Number(m[1]), Number(m[2]), Number(m[3])]
  const s = `${MONTHS[mo - 1]} ${ordinal(d)}`
  return y === new Date().getFullYear() ? s : `${s}, ${y}`
}

export function playHref(kind: string, tmdbId: number, season?: number, episode?: number): string {
  return kind === 'tv' ? `/watch/play/tv/${tmdbId}/${season ?? 1}/${episode ?? 1}` : `/watch/play/movie/${tmdbId}`
}

// warmed: titles whose stream was looked up ahead already (this visit).
const warmed = new Set<string>()

// warm looks a Continue Watching card's stream up when it's pointed at
// (hovered, or the TV's highlight lands on it), so Play starts at once.
function warm(card: WatchCard) {
  const plays = card.progress !== undefined || !!card.episode
  if (!plays) return
  const key = `${card.kind}:${card.tmdbId}:${card.season ?? 0}:${card.episode ?? 0}`
  if (warmed.has(key)) return
  warmed.add(key)
  void api.prefetchPlay(card.kind, card.tmdbId, card.season ?? 0, card.episode ?? 0).catch(() => undefined)
}

// warmClip starts making a title's preview clip once the pointer or the
// highlight has rested on its card a moment, so it's often ready by the
// time the title is opened (nothing plays on the card itself).
const clipWarmed = new Set<string>()
function warmClip(card: WatchCard) {
  if (!trailersAllowed()) return
  const key = `${card.kind}:${card.tmdbId}:${card.season ?? 0}:${card.episode ?? 0}`
  if (clipWarmed.has(key)) return
  clipWarmed.add(key)
  void api.watchPreview(card.kind, card.tmdbId, card.season, card.episode).catch(() => undefined)
}

export function epCode(season?: number, episode?: number): string {
  return `S${season ?? 0}:E${episode ?? 0}`
}

// SpotlightContext: on the TV's Home, a card the highlight lands on is
// shown big in the banner (see Home).
export const SpotlightContext = createContext<((c: WatchCard) => void) | null>(null)

// Card is a poster, or (wide) a landscape picture with the episode's code
// on it, as on Continue Watching; its name sits underneath, as in the TV
// apps. Highlighted, the picture lifts with a shadow and a light sweeps
// across it once (watch.css).
export function Card({ card, wide }: { card: WatchCard; wide?: boolean }) {
  const navigate = useNavigate()
  const spotlight = useContext(SpotlightContext)
  let img = wide ? card.backdropUrl || card.posterUrl : card.posterUrl
  // A TV's posters are small: a smaller picture loads and draws faster.
  if (img && tvRemote()) img = img.replace('/t/p/w500/', '/t/p/w342/').replace('/t/p/w1280/', '/t/p/w780/')
  // A card opens its page, Continue Watching and new episodes too: Resume
  // (or Play) is there, with the episodes, so nothing starts by surprise.
  const open = () => navigate(titleHref(card))
  const code = card.episode ? epCode(card.season, card.episode) : ''
  // Pointed at, a wide card's logo floats in front of its picture, and
  // once the mouse rests a moment the card plays the title's trailer.
  const [hot, setHot] = useState(false)
  const [resting, setResting] = useState(false)
  const restTimer = useRef(0)
  const ex = useExtras(hot ? card : null)
  useEffect(() => () => window.clearTimeout(restTimer.current), [])
  // The picture tilts toward the pointer, its glare following it (a mouse
  // only: touch screens have no pointer resting on a card).
  const tilt = (e: PointerEvent<HTMLButtonElement>) => {
    if (e.pointerType !== 'mouse') return
    const r = e.currentTarget.querySelector('.wx-card-art')?.getBoundingClientRect()
    if (!r) return
    const x = (e.clientX - r.left) / r.width - 0.5
    const y = (e.clientY - r.top) / r.height - 0.5
    e.currentTarget.style.setProperty('--px', x.toFixed(3))
    e.currentTarget.style.setProperty('--py', y.toFixed(3))
  }
  return (
    <button
      className={`wx-card${wide ? ' wide' : ''}`}
      onClick={open}
      title={card.title}
      onMouseEnter={() => {
        warm(card)
        setHot(true)
        window.clearTimeout(restTimer.current)
        restTimer.current = window.setTimeout(() => {
          setResting(true)
          warmClip(card)
        }, 1000)
      }}
      onPointerMove={tilt}
      onPointerLeave={(e) => {
        e.currentTarget.style.removeProperty('--px')
        e.currentTarget.style.removeProperty('--py')
        window.clearTimeout(restTimer.current)
        setResting(false)
      }}
      onFocus={() => {
        warm(card)
        setHot(true)
        spotlight?.(card)
        window.clearTimeout(restTimer.current)
        restTimer.current = window.setTimeout(() => warmClip(card), 1000)
      }}
      onBlur={() => window.clearTimeout(restTimer.current)}
    >
      <span className="wx-card-art">
        {img ? <img src={img} alt="" loading="lazy" /> : <span className="wx-card-fallback">{card.title}</span>}
        {resting && wide && <CardPreview of={card} />}
        {wide && ex?.logo && <img className="wx-card-logo" src={ex.logo} alt="" />}
        {wide && code && <span className="wx-chip">{code}</span>}
        {card.new && <span className="wx-card-new">New episode</span>}
        {card.outNow && <span className="wx-card-new">Out now</span>}
        {card.inTheaters && <span className="wx-card-new wx-card-theaters">In theaters</span>}
        {card.soon && <span className="wx-card-new wx-card-soon">{card.outDate ? `Streaming ${shortDate(card.outDate)}` : 'Coming soon'}</span>}
        {/* The Top 10 (the server's mark), when nothing else is up there; a very well rated title's score (docs/DESIGN.md, Badges). */}
        {card.top10 && !card.new && !card.outNow && !card.inTheaters && !card.soon && <span className="wx-card-new">Top 10</span>}
        {!wide && card.rating !== undefined && card.rating >= 8 && <span className="wx-card-score">★ {card.rating.toFixed(1)}</span>}
        {card.progress !== undefined && card.progress > 0 && (
          <span className="wx-card-progress">
            <span style={{ width: `${Math.round(card.progress * 100)}%` }} />
          </span>
        )}
        {hot && !wide && !tvRemote() && <QuickActions card={card} />}
      </span>
      <span className="wx-card-name">{card.title}</span>
      {wide && card.episodeTitle && <span className="wx-card-sub">{card.episodeTitle}</span>}
      {wide && card.recap && (
        <span className="wx-card-recap" title={card.recap}>
          <b>Previously:</b> {card.recap}
        </span>
      )}
    </button>
  )
}

// QuickActions: pointed at with a mouse, a poster shows Play, My List, a
// thumb and More info along its foot (fading in after a moment, watch.css),
// so a title can be started or saved without opening its page. They're
// inside the card's button, so they're spans that stop the press from
// opening the page too; a keyboard opens the page, where they all are.
function QuickActions({ card }: { card: WatchCard }) {
  const navigate = useNavigate()
  const [listed, setListed] = useState(false)
  const [liked, setLiked] = useState(false)
  const [note, setNote] = useState('')
  const act = (e: { stopPropagation: () => void; preventDefault: () => void }, f: () => void) => {
    e.stopPropagation()
    e.preventDefault()
    f()
  }
  const flash = (s: string) => {
    setNote(s)
    window.setTimeout(() => setNote(''), 1600)
  }
  const resumes = card.progress !== undefined || !!card.episode
  const items: { key: string; label: string; icon: 'play' | 'plus' | 'check' | 'thumbs-up' | 'chevron-down'; on?: boolean; run: () => void }[] = [
    {
      key: 'play',
      label: resumes ? 'Resume' : 'Play',
      icon: 'play',
      run: () => navigate(resumes ? playHref(card.kind, card.tmdbId, card.season, card.episode) : playHref(card.kind, card.tmdbId, 1, 1)),
    },
    {
      key: 'list',
      label: listed ? 'Remove from My List' : 'Add to My List',
      icon: listed ? 'check' : 'plus',
      on: listed,
      run: () => {
        const next = !listed
        setListed(next)
        flash(next ? 'On My List' : 'Off My List')
        void (next ? api.addToWatchList(card.kind, card.tmdbId) : api.removeFromWatchList(card.kind, card.tmdbId)).catch(() => setListed(!next))
      },
    },
    {
      key: 'like',
      label: liked ? 'Remove the thumb' : 'I like this',
      icon: 'thumbs-up',
      on: liked,
      run: () => {
        const next = !liked
        setLiked(next)
        flash(next ? 'More like this' : 'Thumb removed')
        void api.setThumb(card.kind, card.tmdbId, next ? 'up' : '').catch(() => setLiked(!next))
      },
    },
    { key: 'info', label: 'More info', icon: 'chevron-down', run: () => navigate(titleHref(card)) },
  ]
  return (
    <span className="wx-quick">
      {note && <span className="wx-quick-note">{note}</span>}
      {items.map((it) => (
        <span
          key={it.key}
          role="button"
          tabIndex={-1}
          title={it.label}
          aria-label={it.label}
          className={`wx-quick-b ${it.key}${it.on ? ' on' : ''}`}
          onClick={(e) => act(e, it.run)}
          onKeyDown={(e) => e.key === 'Enter' && act(e, it.run)}
        >
          <Icon name={it.icon} size={it.key === 'play' ? 16 : 15} fill={it.key === 'play' || (it.key === 'like' && it.on) ? 'currentColor' : 'none'} />
        </span>
      ))}
    </span>
  )
}

// Ambient is a picture drawn huge, blurred and dark behind a page, so the
// page takes on its colours (as Apple's TV app does). It cross-fades when
// the picture changes.
export function Ambient({ url }: { url: string }) {
  const small = url.replace(/\/t\/p\/w\d+\//, '/t/p/w300/')
  return (
    <div className="wx-ambient" aria-hidden="true">
      <div key={small} style={{ backgroundImage: `url(${small})` }} />
    </div>
  )
}

// A title's logo, colour and trailer (WatchExtras), looked up once per title
// and shared by every page.
const extrasCache = new Map<string, WatchExtras | null>()
const extrasWaiting = new Map<string, Promise<WatchExtras | null>>()

function loadExtras(kind: WatchCard['kind'], tmdbId: number): Promise<WatchExtras | null> {
  const key = `${kind}-${tmdbId}`
  const had = extrasWaiting.get(key)
  if (had) return had
  const p = api
    .watchExtras(kind, tmdbId)
    .then((x) => x)
    .catch(() => null)
    .then((x) => {
      extrasCache.set(key, x)
      return x
    })
  extrasWaiting.set(key, p)
  return p
}

// useExtras gives a title's extras once they're known (undefined until
// then, null when they couldn't be had). Pass null to ask for nothing.
export function useExtras(card: { kind: WatchCard['kind']; tmdbId: number } | null | undefined): WatchExtras | null | undefined {
  const key = card ? `${card.kind}-${card.tmdbId}` : ''
  const [, bump] = useState(0)
  useEffect(() => {
    if (!card || extrasCache.has(key)) return
    let live = true
    void loadExtras(card.kind, card.tmdbId).then(() => live && bump((n) => n + 1))
    return () => {
      live = false
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [key])
  return card ? extrasCache.get(key) : undefined
}

export function useLogo(card: { kind: WatchCard['kind']; tmdbId: number; logoUrl?: string } | null | undefined): string | undefined {
  const known = card?.logoUrl
  const ex = useExtras(known !== undefined ? null : card)
  if (!card) return undefined
  if (known !== undefined) return known
  return ex === undefined ? undefined : (ex?.logo ?? '')
}

// useTint colours Watch after a picture: the glow behind the page, the
// highlight's halo and the progress bars take its main colour.
export function useTint(colour: string | undefined) {
  useEffect(() => {
    if (!colour) return
    const root = document.querySelector<HTMLElement>('.wx')
    root?.style.setProperty('--wx-tint', colour)
  }, [colour])
}

// TitleMark is a title's name as its logo artwork, or in big letters when
// it has none. Until the lookup answers, a quiet space of the same height,
// so the name doesn't flash before the logo replaces it.
export function TitleMark({ title, logo }: { title: string; logo: string | undefined }) {
  if (logo === undefined) return <div className="wx-logo-wait" aria-label={title} />
  if (logo) return <img className="wx-logo" src={logo} alt={title} />
  return <h1>{title}</h1>
}

// Row is a titled strip that scrolls sideways, with arrows on hover.
export function Row({ title, items, wide, rowKey }: { title: string; items: WatchCard[]; wide?: boolean; rowKey?: string }) {
  const strip = useRef<HTMLDivElement>(null)
  const scroll = (dir: number) => {
    const el = strip.current
    if (el) el.scrollBy({ left: dir * el.clientWidth * 0.85, behavior: 'smooth' })
  }
  if (items.length === 0) return null
  return (
    <section className="wx-row" data-row={rowKey}>
      <h2>{title}</h2>
      <div className="wx-row-strip">
        <button className="wx-row-arrow left" onClick={() => scroll(-1)} aria-label={`Scroll ${title} left`}>
          ‹
        </button>
        <div className="wx-row-scroll" ref={strip}>
          {items.map((c) => (
            <Card key={`${c.kind}-${c.tmdbId}-${c.season ?? 0}-${c.episode ?? 0}`} card={c} wide={wide} />
          ))}
        </div>
        <button className="wx-row-arrow right" onClick={() => scroll(1)} aria-label={`Scroll ${title} right`}>
          ›
        </button>
      </div>
    </section>
  )
}

// Scores is the line of ratings: IMDb, Rotten Tomatoes and TMDB.
export function Scores({ ratings, tmdb }: { ratings?: WatchRatings; tmdb?: number }) {
  return (
    <>
      {ratings?.imdb && (
        <span className="wx-score" title={ratings.imdbVotes ? `${ratings.imdbVotes} votes on IMDb` : 'IMDb'}>
          <span className="wx-badge-imdb">IMDb</span> {ratings.imdb}
        </span>
      )}
      {ratings?.rottenTomatoes && (
        <span className="wx-score" title="Rotten Tomatoes critics">
          <span className="wx-badge-rt">RT</span> {ratings.rottenTomatoes}
        </span>
      )}
      {ratings?.metacritic && (
        <span className="wx-score" title="Metacritic critics">
          <span className="wx-badge-mc">MC</span> {ratings.metacritic}
        </span>
      )}
      {!ratings?.imdb && tmdb ? (
        <span className="wx-score" title="TMDB users' score">
          <span className="wx-badge-tmdb">TMDB</span> {tmdb.toFixed(1)}
        </span>
      ) : null}
    </>
  )
}

export function minutes(n?: number): string {
  if (!n) return ''
  const h = Math.floor(n / 60)
  const m = n % 60
  return h ? `${h}h ${m}m` : `${m}m`
}

export function Spinner({ label }: { label: string }) {
  return (
    <div className="wx-player-center">
      <div className="wx-spinner" />
      <div>{label}</div>
    </div>
  )
}

export function PlayIcon() {
  return <Icon name="play" size={20} />
}
