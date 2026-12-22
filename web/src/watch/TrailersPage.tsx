import { useCallback, useEffect, useRef, useState } from 'react'
import { Link, useNavigate } from 'react-router-dom'
import { api, type TrailerItem, type TrailerMix } from '../api'
import Icon from '../components/Icon'

// The trailer feed: one official trailer after another, in a mix (For you,
// Comedy, Documentary…). ↑ and ↓ (or a swipe, or the buttons) flip; a
// trailer that ends moves on. Watch opens the title, ＋ saves it to My List,
// 👎 means Not interested (gone from every mix and Home). The mix and the
// trailer you were on are kept on this device, so it opens where you left
// it. The trailer after this one loads, muted and hidden, while this one
// plays, so a flip starts at once.

const ORIGIN = 'https://www.youtube-nocookie.com'
const placeKey = (mix: string) => `cue-trailers-at-${mix}`
const place = (it: TrailerItem) => `${it.kind}-${it.tmdbId}`

function embed(id: string) {
  const q = new URLSearchParams({
    autoplay: '1',
    mute: '1',
    controls: '0',
    rel: '0',
    playsinline: '1',
    iv_load_policy: '3',
    enablejsapi: '1',
    origin: window.location.origin,
  })
  return `${ORIGIN}/embed/${encodeURIComponent(id)}?${q}`
}

export default function TrailersPage() {
  const navigate = useNavigate()
  const [mixes, setMixes] = useState<TrailerMix[]>([])
  const [mix, setMix] = useState(() => localStorage.getItem('cue-trailers-mix') || 'for-you')
  const [items, setItems] = useState<TrailerItem[]>([])
  const [at, setAt] = useState(0)
  const [problem, setProblem] = useState('')
  const [loading, setLoading] = useState(true)
  const [muted, setMuted] = useState(() => matchMedia('(hover: none)').matches) // phones start quiet
  const [note, setNote] = useState('')
  const [bad, setBad] = useState<ReadonlySet<string>>(new Set())
  const frames = useRef<Record<string, HTMLIFrameElement | null>>({})

  useEffect(() => {
    api.trailerMixes().then((m) => setMixes(m.mixes)).catch(() => {})
  }, [])
  useEffect(() => {
    let live = true
    localStorage.setItem('cue-trailers-mix', mix)
    api
      .trailerFeed(mix)
      .then((f) => {
        if (!live) return
        setItems(f.items)
        const saved = localStorage.getItem(placeKey(mix))
        setAt(Math.max(0, f.items.findIndex((it) => place(it) === saved)))
        if (f.items.length === 0) setProblem('No trailers in this mix right now.')
      })
      .catch((e) => live && setProblem(e instanceof Error ? e.message : String(e)))
      .finally(() => live && setLoading(false))
    return () => {
      live = false
    }
  }, [mix])

  const current = items[at]
  const currentId = useRef<string | undefined>(undefined)
  const mutedRef = useRef(muted)
  useEffect(() => {
    currentId.current = current?.trailer
    mutedRef.current = muted
  })
  const nextIndex = useCallback(
    (from: number, by: number) => {
      let i = from
      for (let n = 0; n < items.length; n++) {
        i = (i + by + items.length) % items.length
        if (!bad.has(items[i].trailer || '')) return i
      }
      return from
    },
    [items, bad],
  )
  const flip = useCallback((by: number) => setAt((i) => (items.length ? nextIndex(i, by) : i)), [items, nextIndex])
  const next = items.length > 1 ? items[nextIndex(at, 1)] : undefined

  useEffect(() => {
    if (current) localStorage.setItem(placeKey(mix), place(current))
  }, [current, mix])

  // YouTube's player says when a trailer ends or can't play here.
  useEffect(() => {
    const onMsg = (e: MessageEvent) => {
      if (e.origin !== ORIGIN || typeof e.data !== 'string' || !current?.trailer) return
      if (e.source !== frames.current[current.trailer]?.contentWindow) return
      let m: { event?: string; info?: unknown }
      try {
        m = JSON.parse(e.data)
      } catch {
        return
      }
      const ended = (m.event === 'onStateChange' && m.info === 0) ||
        (m.event === 'infoDelivery' && typeof m.info === 'object' && m.info !== null && (m.info as { playerState?: number }).playerState === 0)
      if (m.event === 'onError') {
        const id = current.trailer
        setBad((b) => new Set(b).add(id))
        flip(1)
      } else if (ended) flip(1)
    }
    window.addEventListener('message', onMsg)
    return () => window.removeEventListener('message', onMsg)
  }, [current, flip])

  // The one on screen plays with sound (unless muted); the next waits, muted.
  const command = (id: string | undefined, func: string, args: unknown[] = []) => {
    const w = id ? frames.current[id]?.contentWindow : null
    w?.postMessage(JSON.stringify({ event: 'command', func, args }), ORIGIN)
  }
  useEffect(() => {
    if (!current?.trailer) return
    const id = current.trailer
    command(id, 'seekTo', [0, true])
    command(id, muted ? 'mute' : 'unMute')
    command(id, 'playVideo')
  }, [current, muted])
  useEffect(() => {
    if (next?.trailer && next.trailer !== current?.trailer) {
      command(next.trailer, 'mute')
      command(next.trailer, 'pauseVideo')
    }
  }, [next, current])

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.target instanceof HTMLInputElement) return
      if (e.key === 'ArrowDown' || e.key === 'j') {
        e.preventDefault()
        flip(1)
      } else if (e.key === 'ArrowUp' || e.key === 'k') {
        e.preventDefault()
        flip(-1)
      } else if (e.key === 'm') setMuted((v) => !v)
    }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [flip])

  // A swipe up or down on a phone.
  const touch = useRef<number | null>(null)
  const listen = (id: string) => {
    const w = frames.current[id]?.contentWindow
    for (const ms of [0, 500, 1500]) setTimeout(() => w?.postMessage(JSON.stringify({ event: 'listening', id: 1, channel: 'widget' }), ORIGIN), ms)
  }

  useEffect(() => {
    if (!note) return
    const t = setTimeout(() => setNote(''), 2200)
    return () => clearTimeout(t)
  }, [note])

  const toggleList = async () => {
    if (!current) return
    const on = !current.inList
    setItems((list) => list.map((it, i) => (i === at ? { ...it, inList: on } : it)))
    setNote(on ? 'Added to My List' : 'Taken off My List')
    try {
      await (on ? api.addToWatchList(current.kind, current.tmdbId) : api.removeFromWatchList(current.kind, current.tmdbId))
    } catch {
      setNote("Couldn't save that")
    }
  }
  const notInterested = () => {
    if (!current) return
    api.setThumb(current.kind, current.tmdbId, 'down').catch(() => {})
    setNote(`You won't see ${current.title} again`)
    setItems((list) => list.filter((_, i) => i !== at))
    setAt((i) => (items.length > 1 ? i % (items.length - 1) : 0))
  }

  const thisMix = mixes.find((m) => m.key === mix)
  // The players: this one and the next (kept by id, so the next one's
  // already loaded when it comes forward).
  const shown = [current, next].filter((it): it is TrailerItem => !!it?.trailer)

  return (
    <div
      className="wx-trailers"
      onTouchStart={(e) => (touch.current = e.touches[0].clientY)}
      onTouchEnd={(e) => {
        if (touch.current === null) return
        const dy = e.changedTouches[0].clientY - touch.current
        touch.current = null
        if (Math.abs(dy) > 60) flip(dy < 0 ? 1 : -1)
      }}
    >
      <div className="wx-trailers-stage">
        {current?.backdropUrl && <img className="wx-trailers-still" src={current.backdropUrl} alt="" />}
        {shown.map((it) => (
          <iframe
            key={it.trailer}
            ref={(el) => {
              frames.current[it.trailer!] = el
            }}
            className={it.trailer === current?.trailer ? 'on' : ''}
            // Always loaded muted (so it may start by itself); the one on screen
            // is then given its sound.
            src={embed(it.trailer!)}
            title={it.title}
            allow="autoplay; encrypted-media"
            referrerPolicy="strict-origin-when-cross-origin"
            onLoad={() => {
              listen(it.trailer!)
              // The player takes commands a moment after the page loads.
              for (const ms of [300, 1200]) {
                setTimeout(() => {
                  if (it.trailer !== currentId.current) command(it.trailer, 'pauseVideo')
                  else if (!mutedRef.current) command(it.trailer, 'unMute')
                }, ms)
              }
            }}
          />
        ))}
        <div className="wx-trailers-shade" />
      </div>
      <div className="wx-trailers-mixes">
        <button className="wx-round" onClick={() => navigate(-1)} aria-label="Back">
          <Icon name="arrow-left" size={18} />
        </button>
        {mixes.map((m) => (
          <button
            key={m.key}
            className={`wx-trailers-mix${m.key === mix ? ' on' : ''}`}
            style={m.key === mix ? { background: `linear-gradient(135deg, ${m.from}, ${m.to})` } : undefined}
            onClick={() => {
              if (m.key === mix) return
              setLoading(true)
              setProblem('')
              setMix(m.key)
            }}
          >
            {m.title}
          </button>
        ))}
      </div>
      {loading && <p className="wx-trailers-msg">Loading trailers…</p>}
      {!loading && problem && <p className="wx-trailers-msg">{problem}</p>}
      {current && (
        <div className="wx-trailers-info">
          <span className="wx-dim">
            {thisMix?.title ?? 'Trailers'} · {at + 1} of {items.length}
          </span>
          <h2>{current.title}</h2>
          <p className="wx-trailers-facts">
            {current.rating ? `★ ${current.rating.toFixed(1)}` : ''} {current.year ?? ''} {current.kind === 'tv' ? 'Series' : 'Film'}
          </p>
          {current.overview && <p className="wx-trailers-overview">{current.overview}</p>}
          <div className="wx-trailers-actions">
            <Link className="wx-btn primary" to={`/watch/${current.kind}/${current.tmdbId}`}>
              <Icon name="play" size={16} /> Watch
            </Link>
            <button className="wx-round" onClick={toggleList} aria-label={current.inList ? 'On My List' : 'Add to My List'} title={current.inList ? 'On My List' : 'Add to My List'}>
              <Icon name={current.inList ? 'check' : 'plus'} size={18} />
            </button>
            <button className="wx-round" onClick={notInterested} aria-label="Not interested" title="Not interested">
              <Icon name="thumbs-down" size={18} />
            </button>
            <button className="wx-round" onClick={() => setMuted((v) => !v)} aria-label={muted ? 'Sound on' : 'Mute'} title={muted ? 'Sound on' : 'Mute'}>
              <Icon name={muted ? 'volume-x' : 'volume'} size={18} />
            </button>
            <span className="wx-trailers-flip">
              <button className="wx-round" onClick={() => flip(-1)} aria-label="Previous trailer">
                <Icon name="chevron-up" size={18} />
              </button>
              <button className="wx-round" onClick={() => flip(1)} aria-label="Next trailer">
                <Icon name="chevron-down" size={18} />
              </button>
            </span>
          </div>
        </div>
      )}
      {note && <div className="wx-trailers-note">{note}</div>}
    </div>
  )
}
