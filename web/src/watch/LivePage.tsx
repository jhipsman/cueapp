import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { Link, useNavigate, useSearchParams } from 'react-router-dom'
import { api, profileToken, type LiveChannel, type LiveChannels, type LivePlay, type LiveProgramme } from '../api'
import Icon from '../components/Icon'
import { useDocumentTitle } from '../documentTitle'
import LiveHero, { ChannelSpotlight } from './LiveHero'
import { ChannelTools, ListEditor, LivePicks } from './LiveTools'
import ChannelLogo from './ChannelLogo'
import { PeekInfo, peekStore } from './GuidePeek'
import { joinTimeshift } from './liveSession'
import { recentChannels, rememberChannel, useLiveStream } from './liveStream'
import { useReminders } from './reminders'
import Planner from './Planner'
import { useRecordings } from './recordings'
import { Spinner } from './parts'
import { useProfiles } from './profiles'
import { savedTheme } from './theme'
import { backKey, onTV, reducedMotion, type TVPlayerResult, tvRemote } from './tv'
import VideoControls from './VideoControls'
import Multiview from './Multiview'

// How the guide is drawn: pixels per minute, how far ahead it reaches, and
// how many channels are drawn at a time (more as you scroll).
const PPM = 5
const HOURS = 6
const PAGE = 40

// The channel list order for a group: "fav" is the profile's favourites,
// "recent" the channels last watched on this device, "all" everything, and
// anything else a provider group id.
export function channelsIn(data: LiveChannels | null, cat: string): LiveChannel[] {
  const every = data?.channels ?? []
  // Hidden channels leave every list and wait under Hidden.
  if (cat === 'hidden') return every.filter((c) => c.hidden && !c.divider)
  const all = every.filter((c) => !c.hidden)
  if (cat === 'fav') {
    // In the profile's own order (Move up / Move down); the rest after, as listed.
    const place = (c: LiveChannel) => (c.favPos && c.favPos > 0 ? c.favPos : Number.MAX_SAFE_INTEGER)
    return all.filter((c) => c.favorite).sort((a, b) => place(a) - place(b))
  }
  if (cat === 'recent') {
    const byId = new Map(all.map((c) => [c.id, c]))
    return recentChannels()
      .map((id) => byId.get(id))
      .filter((c): c is LiveChannel => !!c)
  }
  // One of your own lists, in its order.
  if (cat.startsWith('list:')) {
    const l = data?.lists?.find((x) => `list:${x.id}` === cat)
    const byId = new Map(all.map((c) => [c.id, c]))
    return (l?.items ?? []).map((id) => byId.get(id)).filter((c): c is LiveChannel => !!c)
  }
  // Everything else: channels only, one of each (no dividers, no copies).
  const real = all.filter((c) => !c.divider && !c.copyOf)
  if (cat === 'all' || !cat) return real
  return real.filter((c) => c.category === cat)
}

// The country picked in All channels, kept per device.
function stored(key: string): string | null {
  try {
    return localStorage.getItem(key)
  } catch {
    return null
  }
}
function store(key: string, v: string) {
  try {
    localStorage.setItem(key, v)
  } catch {
    // Not kept: fine.
  }
}

// liveHref opens a channel full screen (from search, for one).
export function liveHref(id: string, cat: string): string {
  return `/watch/live?cat=${encodeURIComponent(cat)}&ch=${encodeURIComponent(id)}&full=1`
}

const hhmm = (d: Date | string) => new Date(d).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' })

// when says the day and time of a show: "Today 7:30 PM", "Tomorrow 1:00 PM".
function when(iso: string): string {
  const d = new Date(iso)
  const days = Math.round((new Date(d).setHours(0, 0, 0, 0) - new Date().setHours(0, 0, 0, 0)) / 86_400_000)
  const day = days === 0 ? 'Today' : days === 1 ? 'Tomorrow' : days === -1 ? 'Yesterday' : d.toLocaleDateString([], { weekday: 'long' })
  return `${day} ${hhmm(d)}`
}

// dayStart is midnight of t's day (local time).
function dayStart(t: number): number {
  const d = new Date(t)
  d.setHours(0, 0, 0, 0)
  return d.getTime()
}

// canCatchup says a show that has started can be played from its start: the
// provider keeps the channel, and the show is recent enough.
function canCatchup(c: LiveChannel, show: LiveProgramme): boolean {
  const days = c.catchupDays ?? 0
  const s = Date.parse(show.start)
  return days > 0 && s <= Date.now() && s > Date.now() - days * 86_400_000
}

// Live TV, laid out like a TV box's guide:
//
//   the channel playing (a window at the top left) | what's on it now and next
//   the groups (a side menu)                         | the guide
//
// Picking a channel in the guide tunes the window to it, so you can flip
// through channels without leaving the guide; picking the one playing (or
// Full screen) fills the screen, and Back returns to the guide with it still
// playing. On a TV, full screen is the app's own player.
export default function LivePage() {
  const navigate = useNavigate()
  const { main, active } = useProfiles()
  const [params, setParams] = useSearchParams()
  const [data, setData] = useState<LiveChannels | null>(null)
  const [error, setError] = useState('')
  const [shown, setShown] = useState(PAGE)
  const [find, setFind] = useState('')
  // How the channels show: "guide", the grid of what's on through the
  // evening under the highlighted show (the default, like a TV box), or
  // "now", a card each with what's on. Kept per device.
  const [view, setView] = useState<'now' | 'guide'>(() => {
    try {
      return localStorage.getItem('cue-live-view2') === 'now' ? 'now' : 'guide'
    } catch {
      return 'guide'
    }
  })
  // The show the pointer (or the remote) is on in the guide, for the top.
  const [peek] = useState(peekStore)
  // "top": the big networks first, the 24/7 loops and events last (the
  // server's rank), those with something in the guide before those
  // without, then by number.
  const [sort, setSort] = useState<'top' | 'az' | 'num'>('top')
  // All channels sorts by Cue's catalog: a country ("" is every country) and a topic ("" is all).
  const [country, setCountryState] = useState<string | null>(() => stored('cue-live-country'))
  const [topic, setTopic] = useState('')
  // A language ("" is any), kept per device.
  const [lang, setLangState] = useState(() => stored('cue-live-lang') ?? '')
  const setLang = (l: string) => {
    setLangState(l)
    setTopic('')
    store('cue-live-lang', l)
  }
  const [editingList, setEditingList] = useState(false)
  const setCountry = (c: string) => {
    setCountryState(c)
    setTopic('')
    store('cue-live-country', c)
  }
  const chooseView = (v: 'now' | 'guide') => {
    setView(v)
    try {
      localStorage.setItem('cue-live-view2', v)
    } catch {
      // Not kept: fine.
    }
  }
  const [guide, setGuide] = useState<Record<string, LiveProgramme[]>>({})
  const asked = useRef(new Set<string>())
  const [now, setNow] = useState(() => Date.now())
  const scroller = useRef<HTMLDivElement>(null)
  const more = useRef<HTMLDivElement>(null)

  // What's playing: the channel (?ch=) and whether it fills the screen.
  const ch = params.get('ch') ?? ''
  const full = params.get('full') === '1'
  // Catch-up: a show that has aired, from its start (?at= and ?end=, ms).
  const at = Number(params.get('at') ?? 0)
  const atEnd = Number(params.get('end') ?? 0)
  const catchup = at > 0 && atEnd > at
  // Where in the catch-up show the stream starts, in seconds (moved by
  // scrubbing: providers start a catch-up stream at a whole minute).
  const [cuOffset, setCuOffset] = useState(0)
  const atRef = useRef(at)
  const atEndRef = useRef(atEnd)
  const cuOffsetRef = useRef(cuOffset)
  atRef.current = at
  atEndRef.current = atEnd
  cuOffsetRef.current = cuOffset
  // A show picked that hasn't started: its details, with Remind me.
  const [picked, setPicked] = useState<{ channel: LiveChannel; show: LiveProgramme } | null>(null)
  // How far the guide is moved back or on, in 3-hour steps.
  const [shift, setShift] = useState(0)
  const reminders = useReminders()
  const recs = useRecordings()
  // recordButton is Record for a show, or what's happening to it.
  const recordButton = (channelId: string, show: LiveProgramme, primary = false) => {
    const r = recs.find(channelId, show.start)
    return (
      <button
        className={`wx-btn small${primary ? ' play' : ''}${r ? ' wx-rec-on' : ''}`}
        onClick={() => void (r ? recs.remove(r.id) : recs.record(channelId, show).catch((e) => window.alert(e instanceof Error ? e.message : String(e))))}
        aria-pressed={!!r}
      >
        <i className="wx-rec-dot" aria-hidden="true" />
        {r ? (r.status === 'recording' ? 'Recording · Stop' : r.status === 'done' ? 'Recorded' : 'Recording set') : 'Record'}
      </button>
    )
  }
  // Keep the last picture during a seek in this show, never across tunes.
  const [retry, setRetry] = useState(0)
  const tune = JSON.stringify([ch, at, atEnd, retry])
  const [loaded, setLoaded] = useState<{ tune: string; play: LivePlay } | null>(null)
  const play = loaded?.tune === tune ? loaded.play : null
  const [playError, setPlayError] = useState('')
  const [videoEl, setVideoEl] = useState<HTMLVideoElement | null>(null)
  const videoRef = useCallback((el: HTMLVideoElement | null) => setVideoEl(el), [])
  // On a TV, while the app's own player has the channel, the window rests
  // (one connection at a time).
  const [onTVPlayer, setOnTVPlayer] = useState(false)
  // Multiview: the channels in it (null: closed). The window's own player
  // rests meanwhile (each channel is a connection to the provider).
  const [multi, setMulti] = useState<string[] | null>(null)
  const nativeNext = useRef(false)

  // The guide starts on the half hour just gone, and moves on with it.
  const start = useMemo(() => {
    const d = new Date(now)
    d.setMinutes(d.getMinutes() < 30 ? 0 : 30, 0, 0)
    return d.getTime() + shift * 3 * 3_600_000
    // Moves only on the half hour, so the grid doesn't jump.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [Math.floor(now / 1_800_000), shift])
  const end = start + HOURS * 3_600_000
  const x = (t: number) => ((Math.max(t, start) - start) / 60_000) * PPM
  // A day of the week in the guide: today is now; another day opens at its
  // evening (6 pm), in steps of the guide's three hours.
  const base = start - shift * 3 * 3_600_000
  const shiftToDay = (d: number) => (d === 0 ? 0 : Math.round((dayStart(Date.now()) + d * 86_400_000 + 18 * 3_600_000 - base) / (3 * 3_600_000)))

  const load = useCallback(() => {
    api
      .liveChannels()
      .then((d) => {
        setData(d)
        setError('')
      })
      .catch((e) => setError(e instanceof Error ? e.message : String(e)))
  }, [])
  useEffect(load, [load])

  // The clock, and the guide once it has loaded on the server.
  useEffect(() => {
    const t = setInterval(() => setNow(Date.now()), 30_000)
    return () => clearInterval(t)
  }, [])
  useEffect(() => {
    if (!data?.configured || data.guideReady) return
    const t = setTimeout(load, 8000)
    return () => clearTimeout(t)
  }, [data, load])

  const favCount = data?.channels?.filter((c) => c.favorite && !c.hidden).length ?? 0
  const hiddenCount = data?.channels?.filter((c) => c.hidden && !c.divider).length ?? 0
  const recentCount = useMemo(() => channelsIn(data, 'recent').length, [data, ch]) // eslint-disable-line react-hooks/exhaustive-deps
  const cat = params.get('cat') ?? (favCount > 0 ? 'fav' : 'all')
  const place = country ?? data?.homeCountry ?? ''
  const inGroup = useMemo(() => channelsIn(data, cat), [data, cat])
  const inPlace = useMemo(() => {
    let l = cat === 'all' && place ? inGroup.filter((c) => c.country === place || !c.country) : inGroup
    if (cat === 'all' && lang) l = l.filter((c) => c.language === lang || !c.language)
    return l
  }, [inGroup, cat, place, lang])
  // The topics this country has, for the chips.
  const topicCounts = useMemo(() => {
    const m = new Map<string, number>()
    for (const c of inPlace) if (c.topic) m.set(c.topic, (m.get(c.topic) ?? 0) + 1)
    return m
  }, [inPlace])
  const list = useMemo(() => (cat === 'all' && topic ? inPlace.filter((c) => c.topic === topic) : inPlace), [inPlace, cat, topic])
  // What shows: the group, narrowed by the search box, in the chosen order.
  const findText = find.trim().toLowerCase()
  const shownList = useMemo(() => {
    const found = findText
      ? list.filter((c) => c.name.toLowerCase().includes(findText) || (c.now?.title ?? '').toLowerCase().includes(findText))
      : list
    if (cat === 'recent' || cat === 'fav' || cat.startsWith('list:')) return found // their own order
    const byNum = (a: LiveChannel, b: LiveChannel) => (Number(a.num) || 1e9) - (Number(b.num) || 1e9)
    return [...found].sort((a, b) =>
      sort === 'num' ? byNum(a, b) : sort === 'top' ? (a.rank ?? 1) - (b.rank ?? 1) || Number(!a.now) - Number(!b.now) || byNum(a, b) : a.name.localeCompare(b.name),
    )
  }, [list, findText, sort, cat])
  const visible = shownList.slice(0, shown)
  // The biggest channels on now in the picked country (the server's rank),
  // for the top of the page when there are no games.
  const topNow = useMemo(
    () =>
      [...inPlace]
        .filter((c) => c.now && (c.rank ?? 1) < 2)
        .sort((a, b) => (a.rank ?? 1) - (b.rank ?? 1) || (Number(a.num) || 1e9) - (Number(b.num) || 1e9))
        .slice(0, 12),
    [inPlace],
  )

  // A channel picked from elsewhere (the game up top, Sports, a search):
  // the list shows it, scrolled to and marked as playing. Its country and
  // all topics, if the ones picked don't have it; enough of the list drawn
  // to reach it.
  const shownCh = useRef('')
  useEffect(() => {
    if (!ch || !data?.channels || shownCh.current === ch) return
    const c = data.channels.find((x) => x.id === ch)
    if (!c) return
    if (cat === 'all' && !list.some((x) => x.id === ch)) {
      setTopic('')
      if (place && c.country && c.country !== place) setCountryState(c.country)
      else if (place && !c.country) setCountryState('')
      return // again once the list has it
    }
    const i = shownList.findIndex((x) => x.id === ch)
    if (i < 0) return
    if (i >= shown) {
      setShown(i + PAGE)
      return
    }
    const frame = requestAnimationFrame(() => {
      shownCh.current = ch
      document.querySelector(`[data-ch="${CSS.escape(ch)}"]`)?.scrollIntoView({ block: 'center', behavior: reducedMotion() ? 'instant' : 'smooth' })
    })
    return () => cancelAnimationFrame(frame)
  }, [ch, data, cat, list, place, shownList, shown])
  const channel = data?.channels?.find((c) => c.id === ch)
  useDocumentTitle(channel ? channel.name : 'Live TV')

  useEffect(() => {
    setShown(PAGE)
    scroller.current?.scrollTo({ top: 0 })
  }, [cat, findText, sort, place, topic])

  // Tune: look the channel's address up, and remember it as recent. Moving
  // within a catch-up show (cuOffset) asks again from there, without
  // clearing the picture first.
  useEffect(() => {
    setLoaded((previous) => previous?.tune === tune ? previous : null)
    setPlayError('')
    if (!ch) return
    rememberChannel(ch)
    const controller = new AbortController()
    const { signal } = controller
    const request = catchup ? api.liveCatchup(ch, at + cuOffset * 1000, atEnd, signal) : api.livePlay(ch, signal)
    request
      .then((play) => !signal.aborted && setLoaded({ tune, play }))
      .catch((e) => !signal.aborted && setPlayError(e instanceof Error ? e.message : String(e)))
    return () => controller.abort()
  }, [ch, catchup, at, atEnd, cuOffset, tune])

  // Pausing and going back: the server's copy of the channel, when it
  // keeps one ('' while asking, null when it doesn't: the usual addresses).
  const shiftPath = !multi && !onTVPlayer && !play?.catchup ? play?.timeshift : undefined
  const [copy, setCopy] = useState<{ path: string; url: string | null } | null>(null)
  const shiftUrl = !shiftPath ? null : copy?.path === shiftPath ? copy.url : ''
  const direct = !!shiftPath && shiftUrl === null
  useEffect(() => {
    if (!shiftPath) {
      setCopy(null)
      return
    }
    if (!direct) return joinTimeshift(api, shiftPath, (url) => setCopy({ path: shiftPath, url }))
  }, [shiftPath, direct])

  const openMulti = () => {
    setPlayError('')
    const others = topNow.map((c) => c.id).filter((id) => id !== ch)
    setMulti(ch ? [ch, ...others.slice(0, 1)] : others.slice(0, 2))
  }

  // The stream, in the window (or full screen: the same video, so going
  // full screen and back never restarts it).
  const sources = useMemo(() => {
    if (!play || multi || onTVPlayer || shiftUrl === '') return null
    if (shiftUrl) return [{ kind: 'hls' as const, url: shiftUrl }]
    return play.alts?.length ? play.alts : [{ kind: 'hls' as const, url: play.url }]
  }, [play, multi, onTVPlayer, shiftUrl])
  useLiveStream(videoEl, sources, (problem) => {
    // Stop the copy and its keepalives before falling back to the provider.
    if (shiftPath && shiftUrl) setCopy({ path: shiftPath, url: null })
    else setPlayError(problem)
  })

  const setPlaying = useCallback(
    (id: string, opts: { full?: boolean; push?: boolean; from?: LiveProgramme; range?: { at: number; end: number } } = {}) => {
      // Picking the failed channel again must acquire a fresh source even
      // when its guide address hasn't changed.
      if (id === ch && playError) setRetry((n) => n + 1)
      const next: Record<string, string> = { cat, ch: id }
      if (opts.full) next.full = '1'
      const range = opts.from ? { at: Date.parse(opts.from.start), end: Date.parse(opts.from.stop) } : opts.range
      if (range) {
        next.at = String(range.at)
        next.end = String(range.end)
      }
      // A different show (or live) starts at its beginning.
      if (!range || range.at !== at || id !== ch) setCuOffset(0)
      setPicked(null)
      setParams(next, { replace: !opts.push })
    },
    [cat, setParams, at, ch, playError],
  )

  // Only remove the bridge callback this page owns.
  const nativeDone = useRef<typeof window.cueTvPlayerDone>(undefined)
  useEffect(() => () => {
    if (window.cueTvPlayerDone === nativeDone.current) window.cueTvPlayerDone = undefined
  }, [])

  // On a TV, full screen is the app's player, straight from the provider.
  const openTVPlayer = useCallback(
    (p: LivePlay, c: LiveChannel | undefined) => {
      setOnTVPlayer(true)
      const done = (r: TVPlayerResult) => {
        if (window.cueTvPlayerDone !== done) return
        nativeDone.current = undefined
        window.cueTvPlayerDone = undefined
        setOnTVPlayer(false)
        if (r.reason === 'channel-up' || r.reason === 'channel-down') {
          if (list.length < 2) return
          const i = list.findIndex((x) => x.id === p.id)
          const n = list[((i < 0 ? 0 : i) + (r.reason === 'channel-up' ? 1 : -1) + list.length) % list.length]
          nativeNext.current = true
          setPlaying(n.id)
          return
        }
        if (r.reason === 'channel' && r.message) {
          // Picked in the TV app's channel list.
          nativeNext.current = true
          setPlaying(r.message)
          return
        }
        if (r.reason === 'error') setPlayError(`This channel won't play.${r.message ? ' ' + r.message : ''}`)
      }
      nativeDone.current = done
      window.cueTvPlayerDone = done
      window.CueTV?.play(
        JSON.stringify({
          url: p.direct || new URL(p.url, window.location.href).toString(),
          alts: p.directAlts ?? [],
          title: `${p.num ? p.num + '  ' : ''}${p.name}`,
          subtitle: p.catchup ? 'Catch-up' : c?.now ? `${c.now.title} · until ${hhmm(c.now.stop)}` : '',
          live: !p.catchup,
          catchup: !!p.catchup,
          // Pausing and going back: the TV asks Cue for its copy first.
          timeshift: p.catchup ? '' : (p.timeshift ?? ''),
          // For moving through a catch-up show: the TV asks Cue for the
          // stream from a new minute, like the browser does.
          id: p.id,
          showStart: p.catchup ? atRef.current : 0,
          showStop: p.catchup ? atEndRef.current : 0,
          offsetSec: p.catchup ? cuOffsetRef.current : 0,
          // The channel list the TV app shows over the picture (OK).
          channels: p.catchup
            ? []
            : list.slice(0, 400).map((x) => ({ id: x.id, num: x.num || '', name: x.name, now: x.now?.title ?? '', until: x.now ? hhmm(x.now.stop) : '' })),
          token: profileToken(),
          accent: savedTheme().accent, // the profile's color, for the player
        }),
      )
    },
    [list, setPlaying],
  )
  // After changing channel in the TV's player, it opens again on the new one.
  useEffect(() => {
    if (onTV() && play && nativeNext.current) {
      nativeNext.current = false
      openTVPlayer(play, channel)
    }
  }, [play, channel, openTVPlayer])
  // Opened full screen (from search) on a TV: straight to the app's player.
  useEffect(() => {
    if (onTV() && full && play && !onTVPlayer) {
      setPlaying(play.id)
      openTVPlayer(play, channel)
    }
    // Once per channel.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [play])

  const goFull = useCallback(() => {
    if (!ch) return
    if (onTV()) {
      if (play) openTVPlayer(play, channel)
      return
    }
    setPlaying(ch, { full: true, push: true, range: catchup ? { at, end: atEnd } : undefined })
  }, [ch, play, channel, openTVPlayer, setPlaying, catchup, at, atEnd])

  const exitFull = useCallback(() => {
    if (window.history.state?.idx > 0) navigate(-1)
    else setPlaying(ch)
  }, [navigate, setPlaying, ch])

  // Pick in the guide: a channel, or a show on now, tunes the window (the
  // one playing again: full screen). A show that has aired plays from its
  // start when the provider keeps the channel; one that hasn't started shows
  // its details, with Remind me.
  const pick = (c: LiveChannel, show?: LiveProgramme) => {
    if (show) {
      const s = Date.parse(show.start)
      const e = Date.parse(show.stop)
      if (s > Date.now()) {
        setPicked({ channel: c, show })
        return
      }
      if (e <= Date.now()) {
        if (canCatchup(c, show)) setPlaying(c.id, { from: show })
        return
      }
    }
    if (c.id === ch && play && !catchup && !playError) goFull()
    else setPlaying(c.id)
  }

  const zap = useCallback(
    (step: number) => {
      if (list.length < 2) return
      const i = list.findIndex((c) => c.id === ch)
      const n = list[((i < 0 ? 0 : i) + step + list.length) % list.length]
      setPlaying(n.id, { full })
    },
    [list, ch, full, setPlaying],
  )

  // A channel number typed on the keyboard (or a TV remote's number keys):
  // it builds up for a moment, then that channel plays.
  const [typedNum, setTypedNum] = useState('')
  useEffect(() => {
    if (multi) {
      setTypedNum('')
      return
    }
    if (onTV()) return
    const onKey = (e: KeyboardEvent) => {
      if (e.defaultPrevented || e.isComposing || e.ctrlKey || e.altKey || e.metaKey) return
      const t = e.target as HTMLElement | null
      if (t && (t.tagName === 'INPUT' || t.tagName === 'TEXTAREA' || t.tagName === 'SELECT')) return
      if (!/^[0-9]$/.test(e.key)) return
      setTypedNum((n) => (n + e.key).slice(-4))
    }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [multi])
  useEffect(() => {
    if (multi || !typedNum) return
    const t = window.setTimeout(() => {
      const c = (data?.channels ?? []).find((x) => !x.divider && !x.copyOf && String(x.num) === typedNum)
      setTypedNum('')
      if (c) setPlaying(c.id, { full })
    }, 1300)
    return () => window.clearTimeout(t)
  }, [typedNum, data, full, setPlaying, multi])

  // Full screen in a browser: up and down change channel, Escape leaves.
  useEffect(() => {
    if (!full || onTV() || multi) return
    const onKey = (e: KeyboardEvent) => {
      if (e.defaultPrevented || e.isComposing || e.ctrlKey || e.altKey || e.metaKey) return
      if (document.querySelector('.vx-pop, [aria-modal="true"], [data-tv-menu]')) return
      if (catchup && (e.key === 'ArrowUp' || e.key === 'ArrowDown')) return
      if (backKey(e) && !document.fullscreenElement) {
        e.preventDefault()
        if (!e.repeat) exitFull()
      } else if (e.key === 'ArrowUp' || e.key === 'PageUp' || e.key === 'ChannelUp') {
        e.preventDefault()
        zap(1)
      } else if (e.key === 'ArrowDown' || e.key === 'PageDown' || e.key === 'ChannelDown') {
        e.preventDefault()
        zap(-1)
      }
    }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [full, zap, exitFull, multi, catchup])

  // Fetch the guide for channels as they come into view.
  useEffect(() => {
    if (!data?.guideReady || view !== 'guide') return
    const want = visible.map((c) => c.id).filter((id) => !asked.current.has(id))
    if (want.length === 0) return
    want.forEach((id) => asked.current.add(id))
    api
      .liveGuide(want, start, HOURS)
      .then((g) => setGuide((old) => ({ ...old, ...g.programmes })))
      .catch(() => want.forEach((id) => asked.current.delete(id)))
  }, [visible, data?.guideReady, start, view])
  useEffect(() => {
    asked.current.clear()
    setGuide({})
  }, [start])

  // More rows as the end of the list scrolls into view.
  useEffect(() => {
    const el = more.current
    if (!el) return
    const io = new IntersectionObserver((e) => {
      if (e.some((x) => x.isIntersecting)) setShown((n) => n + PAGE)
    })
    io.observe(el)
    return () => io.disconnect()
  }, [shownList.length, shown, view])

  async function toggleHidden(c: LiveChannel) {
    const on = !c.hidden
    setData((d) => d && { ...d, channels: d.channels?.map((x) => (x.id === c.id ? { ...x, hidden: on } : x)) })
    try {
      await api.setLiveHidden(c.id, on)
    } catch {
      setData((d) => d && { ...d, channels: d.channels?.map((x) => (x.id === c.id ? { ...x, hidden: !on } : x)) })
    }
  }

  // Moves a channel up (-1) or down (1) in Favourites, kept for the profile.
  async function moveFavorite(c: LiveChannel, by: number) {
    const order = channelsIn(data, 'fav')
    const i = order.findIndex((x) => x.id === c.id)
    const j = i + by
    if (i < 0 || j < 0 || j >= order.length) return
    ;[order[i], order[j]] = [order[j], order[i]]
    const pos = new Map(order.map((x, n) => [x.id, n + 1]))
    setData((d) => d && { ...d, channels: d.channels?.map((x) => (pos.has(x.id) ? { ...x, favPos: pos.get(x.id) } : x)) })
    try {
      await api.setLiveFavoriteOrder(order.map((x) => x.id))
    } catch {
      load()
    }
  }

  async function toggleFavorite(c: LiveChannel) {
    const on = !c.favorite
    setData((d) => d && { ...d, channels: d.channels?.map((x) => (x.id === c.id ? { ...x, favorite: on } : x)) })
    try {
      await api.setLiveFavorite(c.id, on)
    } catch {
      setData((d) => d && { ...d, channels: d.channels?.map((x) => (x.id === c.id ? { ...x, favorite: !on } : x)) })
    }
  }

  if (error) {
    return (
      <div className="wx-page">
        <h2 style={{ marginTop: 0 }}>Live TV</h2>
        <p className="wx-error">{error}</p>
        <button className="wx-btn" onClick={load}>
          Try again
        </button>
      </div>
    )
  }
  if (!data) return <Spinner label="Loading the channels…" />
  if (!data.configured) {
    return (
      <div className="wx-page">
        <h2 style={{ marginTop: 0 }}>Live TV</h2>
        <p className="wx-dim">Live TV shows your IPTV provider&apos;s channels and TV guide.</p>
        {main && active?.id === main.id ? (
          <Link className="wx-btn" to="/settings/streaming">
            Add your IPTV login in Settings
          </Link>
        ) : (
          <p className="wx-dim">Ask {main?.name ?? 'the account owner'} to add the IPTV login in Settings.</p>
        )}
      </div>
    )
  }

  if (multi) {
    return (
      <Multiview
        channels={data?.channels ?? []}
        first={multi}
        onClose={() => setMulti(null)}
        onWatch={(id) => {
          setMulti(null)
          if (id) setPlaying(id)
        }}
      />
    )
  }

  const counts = new Map<string, number>()
  let allCount = 0
  let longestCatchup = 0
  for (const c of data.channels ?? []) {
    longestCatchup = Math.max(longestCatchup, c.catchupDays ?? 0)
    if (c.hidden || c.divider || c.copyOf) continue
    allCount++
    counts.set(c.category, (counts.get(c.category) ?? 0) + 1)
  }
  // The provider's own groups, after; not its dividers ("##### UK #####").
  const cats = (data.categories ?? []).filter((c) => counts.has(c.id) && !/[#*=_~•▬-]{3,}/.test(c.name))
  const groups = [
    ...(recentCount > 0 ? [{ id: 'recent', name: 'Recent', count: recentCount, fixed: true }] : []),
    ...(favCount > 0 ? [{ id: 'fav', name: 'Favourites', count: favCount, fixed: true }] : []),
    ...(data.lists ?? []).map((l) => ({ id: `list:${l.id}`, name: l.name, count: l.items.length, fixed: true })),
    { id: 'all', name: 'All channels', count: allCount, fixed: true },
    { id: 'recordings', name: 'Recordings', count: recs.list.length, fixed: true },
    ...cats.map((c) => ({ id: c.id, name: c.name, count: counts.get(c.id) ?? 0, fixed: false })),
    ...(hiddenCount > 0 ? [{ id: 'hidden', name: 'Hidden', count: hiddenCount, fixed: true }] : []),
  ]
  // How far back the guide goes: the longest catch-up of any channel.
  const maxBack = Math.min(3, longestCatchup) * 86_400_000
  const slots: number[] = []
  for (let t = start; t < end; t += 30 * 60_000) slots.push(t)
  const width = HOURS * 60 * PPM
  const last = recentChannels().map((id) => data.channels?.find((c) => c.id === id)).find(Boolean)

  const nowShow = channel?.now
  const catchupShow = catchup ? (guide[ch] ?? []).find((p) => Date.parse(p.start) === at) ?? (nowShow && Date.parse(nowShow.start) === at ? nowShow : undefined) : undefined
  const progress = nowShow ? Math.min(1, Math.max(0, (now - Date.parse(nowShow.start)) / (Date.parse(nowShow.stop) - Date.parse(nowShow.start)))) : 0
  const browserFull = full && !onTV()

  // The guide, first: the highlighted show big at the top, the channel
  // playing in a window beside it, the grid below across the page.
  const guideFirst = view === 'guide' && cat !== 'recordings'
  const playingInfo = channel ? (
            <>
              <div className="wx-live-info-chan">
                <span className="wx-live-info-logo">
                  <ChannelLogo name={channel.name} src={channel.logo} />
                </span>
                <span>
                  <small>{channel.num ? `Channel ${channel.num}` : 'Channel'}</small>
                  <b>{channel.name}</b>
                </span>
                {catchup ? (
                  <span className="wx-live-badge again">
                    <Icon name="refresh" size={11} /> CATCH-UP
                  </span>
                ) : (
                  <span className="wx-live-badge">
                    <i /> LIVE
                  </span>
                )}
              </div>
              {catchup ? (
                <>
                  <h2>{catchupShow?.title ?? 'A past show'}</h2>
                  <div className="wx-live-time">
                    <span>
                      {when(new Date(at).toISOString())} – {hhmm(new Date(atEnd))}
                    </span>
                  </div>
                  {catchupShow?.desc && <p className="wx-live-desc">{catchupShow.desc}</p>}
                </>
              ) : nowShow ? (
                <>
                  <h2>{nowShow.title}</h2>
                  <div className="wx-live-time">
                    <span>{hhmm(nowShow.start)}</span>
                    <div className="wx-live-progress">
                      <div style={{ width: `${progress * 100}%` }} />
                    </div>
                    <span>{hhmm(nowShow.stop)}</span>
                  </div>
                  {nowShow.desc && <p className="wx-live-desc">{nowShow.desc}</p>}
                </>
              ) : (
                <h2>{data.guideReady ? 'No guide for this channel' : 'The TV guide is loading…'}</h2>
              )}
              {!catchup && channel.next && (
                <p className="wx-live-next">
                  <b>Next</b> {hhmm(channel.next.start)} · {channel.next.title}
                </p>
              )}
              <div className="wx-live-actions">
                <button className="wx-btn play small" onClick={goFull} disabled={!play}>
                  <Icon name="maximize" size={16} /> Full screen
                </button>
                {catchup ? (
                  <button className="wx-btn small" onClick={() => setPlaying(channel.id)}>
                    <Icon name="tv" size={16} /> Back to live
                  </button>
                ) : (
                  nowShow &&
                  canCatchup(channel, nowShow) && (
                    <button className="wx-btn small" onClick={() => setPlaying(channel.id, { from: nowShow })}>
                      <Icon name="refresh" size={16} /> From the start
                    </button>
                  )
                )}
                {!catchup && nowShow && recordButton(channel.id, nowShow)}
                <button className="wx-btn small" onClick={() => void toggleFavorite(channel)} aria-pressed={channel.favorite}>
                  <Icon name="star" size={16} /> {channel.favorite ? 'Favourite' : 'Add to Favourites'}
                </button>
                {cat === 'fav' && channel.favorite && (
                  <>
                    <button className="wx-btn small" onClick={() => void moveFavorite(channel, -1)} aria-label={`Move ${channel.name} up in Favourites`}>
                      <Icon name="chevron-up" size={16} /> Move up
                    </button>
                    <button className="wx-btn small" onClick={() => void moveFavorite(channel, 1)} aria-label={`Move ${channel.name} down in Favourites`}>
                      <Icon name="chevron-down" size={16} /> Move down
                    </button>
                  </>
                )}
                <button className="wx-btn small" onClick={() => void toggleHidden(channel)} aria-pressed={!!channel.hidden}>
                  <Icon name={channel.hidden ? 'eye' : 'eye-off'} size={16} /> {channel.hidden ? 'Show again' : 'Hide channel'}
                </button>
              </div>
              <ChannelTools channel={channel} lists={data.lists ?? []} owner={!!main && active?.id === main.id} onChanged={load} />
            </>
  ) : null

  return (
    <div className={`wx-page wx-live${browserFull ? ' is-full' : ''}`}>
      {typedNum && (
        <div className="wx-live-typed" role="status">
          <b>{typedNum}_</b>
          <span>{(data.channels ?? []).find((x) => !x.divider && !x.copyOf && String(x.num) === typedNum)?.name ?? ''}</span>
        </div>
      )}
      {/* Nothing playing: the game that matters most, as an event. */}
      {!ch && !picked && !guideFirst && (
        <LiveHero
          // No games: the biggest channels on now, in the same place.
          fallback={<ChannelSpotlight channels={topNow} onWatch={(id) => setPlaying(id)} />}
          onWatch={(id) => setPlaying(id)}
          onFind={(q) => {
            // Every channel, every country: whatever's on with the team in it.
            setParams({ cat: 'all' }, { replace: true })
            setCountry('')
            setFind(q)
          }}
        />
      )}
      {/* The channel playing, and what's on it. */}
      {(ch || picked || guideFirst) && (
      <section className={`wx-live-top${guideFirst ? ' guide-first' : ''}`} aria-label="Now playing">
        <div className={`wx-live-preview${browserFull ? ' is-full' : ''}${!ch ? ' idle' : ''}`}>
          {ch && !onTVPlayer && !multi && <video ref={videoRef} autoPlay playsInline onClick={() => !browserFull && goFull()} />}
          {!ch && (
            <div className="wx-live-empty">
              <Icon name="tv" size={34} />
              <p>Pick a channel in the guide to watch it here.</p>
              {(last ?? topNow[0]) && (
                <button className="wx-btn small" onClick={() => setPlaying((last ?? topNow[0]).id)}>
                  <Icon name="play" size={14} /> Watch {(last ?? topNow[0]).name}
                </button>
              )}
            </div>
          )}
          {ch && onTVPlayer && (
            <div className="wx-live-empty">
              <p>Playing full screen</p>
            </div>
          )}
          {ch && (!play || shiftUrl === '') && !playError && !onTVPlayer && <div className="wx-live-tuning">Tuning in…</div>}
          {playError && <div className="wx-live-problem">{playError}</div>}
          {ch && play && !browserFull && !onTVPlayer && (
            <>
              <button className="wx-live-expand" onClick={goFull} aria-label="Full screen">
                <Icon name="maximize" size={18} />
              </button>
              {!onTV() && !catchup && (
                <button className="wx-live-expand wx-live-multi" onClick={() => openMulti()} aria-label="Multiview: more channels at once" title="Multiview">
                  <Icon name="grid" size={18} />
                </button>
              )}
            </>
          )}
          {browserFull && play && (
            <VideoControls
              video={videoEl}
              live={!catchup}
              dvr={!catchup && !!shiftUrl}
              timeline={
                catchup
                  ? { offset: cuOffset, duration: (atEnd - at) / 1000, onSeek: (sec) => setCuOffset(Math.max(0, Math.floor(sec / 60) * 60)) }
                  : undefined
              }
              title={catchup && catchupShow ? catchupShow.title : `${play.num ? play.num + '  ' : ''}${play.name}`}
              subtitle={catchup ? `${play.name} · catch-up from ${when(new Date(at).toISOString())}` : nowShow ? `${nowShow.title} · until ${hhmm(nowShow.stop)}` : undefined}
              onBack={exitFull}
              actions={
                <>
                  <ChannelLogo className="wx-live-logo" name={play.name} src={play.logo || channel?.logo} />
                  {!catchup && !onTV() && (
                    <button className="vx-text-btn" onClick={openMulti} aria-label="Multiview">
                      <Icon name="grid" size={22} />
                      <span>Multi</span>
                    </button>
                  )}
                  {list.length > 1 && !catchup && (
                    <>
                      <button className="vx-text-btn" onClick={() => zap(-1)} aria-label="Previous channel">
                        <Icon name="chevron-down" size={22} />
                        <span>Ch</span>
                      </button>
                      <button className="vx-text-btn" onClick={() => zap(1)} aria-label="Next channel">
                        <Icon name="chevron-up" size={22} />
                        <span>Ch</span>
                      </button>
                    </>
                  )}
                </>
              }
            />
          )}
        </div>

        <div className="wx-live-info">
          {picked ? (
            // A show that hasn't started: when, what, and Remind me.
            <>
              <div className="wx-live-info-chan">
                <span className="wx-live-info-logo">
                  <ChannelLogo name={picked.channel.name} src={picked.channel.logo} />
                </span>
                <span>
                  <small>{picked.channel.num ? `Channel ${picked.channel.num}` : 'Channel'}</small>
                  <b>{picked.channel.name}</b>
                </span>
                <span className="wx-live-badge later">COMING UP</span>
              </div>
              <h2>{picked.show.title}</h2>
              <div className="wx-live-time">
                <span>
                  {when(picked.show.start)} – {hhmm(picked.show.stop)}
                </span>
              </div>
              {picked.show.desc && <p className="wx-live-desc">{picked.show.desc}</p>}
              <div className="wx-live-actions">
                <button className="wx-btn play small" autoFocus={tvRemote()} onClick={() => void reminders.toggle(picked.channel.id, picked.show)}>
                  <Icon name={reminders.has(picked.channel.id, picked.show.start) ? 'check' : 'clock'} size={16} />
                  {reminders.has(picked.channel.id, picked.show.start) ? 'Reminder set' : 'Remind me'}
                </button>
                {reminders.has(picked.channel.id, picked.show.start) && (
                  <button
                    className="wx-btn small"
                    aria-pressed={reminders.switches(picked.channel.id, picked.show.start)}
                    onClick={() => void reminders.setSwitch(picked.channel.id, picked.show, !reminders.switches(picked.channel.id, picked.show.start))}
                    title="When it starts, change to the channel by itself (ten seconds to say no)"
                  >
                    <Icon name={reminders.switches(picked.channel.id, picked.show.start) ? 'check' : 'tv'} size={16} />
                    {reminders.switches(picked.channel.id, picked.show.start) ? 'Switches to it' : 'Switch to it'}
                  </button>
                )}
                {recordButton(picked.channel.id, picked.show)}
                <button
                  className="wx-btn small"
                  title="Record it every time it airs, even if it moves channel (see Recordings)"
                  onClick={() =>
                    void api
                      .addRecordingRule({ kind: 'show', title: picked.show.title, channelId: picked.channel.id })
                      .then(() => recs.reload())
                      .catch((e) => window.alert(e instanceof Error ? e.message : String(e)))
                  }
                >
                  <Icon name="refresh" size={16} /> Every episode
                </button>
                <button className="wx-btn small" onClick={() => setPlaying(picked.channel.id)}>
                  <Icon name="play" size={16} /> Watch {picked.channel.name} now
                </button>
                <button className="wx-btn small" onClick={() => setPicked(null)}>
                  Close
                </button>
              </div>
            </>
          ) : guideFirst ? (
            <PeekInfo store={peek} fallback={playingInfo} cycle={topNow.length ? topNow : visible.slice(0, 1)} guideReady={data.guideReady} now={now} />
          ) : playingInfo ? (
            playingInfo
          ) : (
            <>
              <h2>Live TV</h2>
              <p className="wx-dim">
                {allCount} channels. Pick one to watch it here while you browse the guide; pick it again, or Full screen, to fill the screen.
              </p>
              {!data.guideReady && <p className="wx-dim">The TV guide is loading; channels play already.</p>}
            </>
          )}
        </div>
      </section>
      )}

      <div className={`wx-live-body${guideFirst ? ' is-guide' : ''}`}>
        {/* The groups: a side menu (on a phone, a picker). */}
        <nav className="wx-live-side" aria-label="Channel groups">
          <label className="wx-live-search">
            <Icon name="search" size={14} />
            <input value={find} onChange={(e) => setFind(e.target.value)} placeholder="Search channels" aria-label="Search channels" />
          </label>
          <h4>Channels</h4>
          <ul>
            {groups.map((g) => (
                <li key={g.id}>
                  <button
                    className={cat === g.id ? 'active' : ''}
                    aria-current={cat === g.id ? 'true' : undefined}
                    onClick={() => setParams(ch ? { cat: g.id, ch } : { cat: g.id }, { replace: true })}
                  >
                    {g.id === 'fav' && <Icon name="star" size={15} />}
                    {g.id === 'recent' && <Icon name="clock" size={15} />}
                    {g.id === 'recordings' && <i className="wx-rec-dot" aria-hidden="true" />}
                    <span>{g.name}</span>
                    <small>{g.count}</small>
                  </button>
                </li>
              ))}
          </ul>
        </nav>
        <label className="wx-live-select">
          <span className="sr-only">Channel group</span>
          <select value={cat} onChange={(e) => setParams(ch ? { cat: e.target.value, ch } : { cat: e.target.value }, { replace: true })}>
            {groups.map((g) => (
              <option key={g.id} value={g.id}>
                {g.name} ({g.count})
              </option>
            ))}
          </select>
        </label>

        <div className="wx-live-main">
          {cat === 'recordings' && <Planner channels={data.channels ?? []} onChange={recs.reload} />}
          {guideFirst && cat !== 'all' && (
            <div className="wx-live-catalog" role="group" aria-label="Channel group">
              {guideFirst && (
                <label className="wx-live-group">
                  <Icon name="list" size={14} />
                  <span className="sr-only">Channel group</span>
                  <select value={cat} onChange={(e) => setParams(ch ? { cat: e.target.value, ch } : { cat: e.target.value }, { replace: true })}>
                    {groups.map((g) => (
                      <option key={g.id} value={g.id}>
                        {g.name} ({g.count})
                      </option>
                    ))}
                  </select>
                </label>
              )}
            </div>
          )}
          {cat === 'all' && !findText && (
            <LivePicks onWatch={(id) => setPlaying(id)} onShow={(c, show) => (Date.parse(show.start) <= Date.now() ? setPlaying(c.id) : setPicked({ channel: c, show }))} />
          )}
          {cat.startsWith('list:') && (
            <div className="wx-list-bar">
              <button className="wx-btn small" aria-pressed={editingList} onClick={() => setEditingList((e) => !e)}>
                <Icon name="sliders" size={14} /> {editingList ? 'Done' : 'Edit this list'}
              </button>
            </div>
          )}
          {cat.startsWith('list:') && editingList && data.lists?.find((l) => `list:${l.id}` === cat) && (
            <ListEditor
              list={data.lists.find((l) => `list:${l.id}` === cat)!}
              channels={data.channels ?? []}
              onChanged={load}
              onRemoved={() => {
                setEditingList(false)
                setParams({ cat: 'all' }, { replace: true })
                load()
              }}
            />
          )}
          {cat === 'all' && (data.countries?.length ?? 0) > 0 && (
            <div className="wx-live-catalog" role="group" aria-label="Country and topic">
              {guideFirst && (
                <label className="wx-live-group">
                  <Icon name="list" size={14} />
                  <span className="sr-only">Channel group</span>
                  <select value={cat} onChange={(e) => setParams(ch ? { cat: e.target.value, ch } : { cat: e.target.value }, { replace: true })}>
                    {groups.map((g) => (
                      <option key={g.id} value={g.id}>
                        {g.name} ({g.count})
                      </option>
                    ))}
                  </select>
                </label>
              )}
              {(data.languages?.length ?? 0) > 1 && (
                <label className="wx-live-country">
                  <Icon name="chat" size={14} />
                  <span className="sr-only">Language</span>
                  <select value={lang} onChange={(e) => setLang(e.target.value)}>
                    <option value="">Any language</option>
                    {data.languages!.map((l) => (
                      <option key={l.name} value={l.name}>
                        {l.name} ({l.count})
                      </option>
                    ))}
                  </select>
                </label>
              )}
              <label className="wx-live-country">
                <Icon name="globe" size={14} />
                <span className="sr-only">Country</span>
                <select value={place} onChange={(e) => setCountry(e.target.value)}>
                  {data.countries!.map((c) => (
                    <option key={c.code} value={c.code}>
                      {c.name} ({c.count})
                    </option>
                  ))}
                  <option value="">Every country</option>
                </select>
              </label>
              <span className="wx-live-topics">
                <button className={topic === '' ? 'on' : ''} aria-pressed={topic === ''} onClick={() => setTopic('')}>
                  {topic === '' && <Icon name="check" size={12} />} All topics
                </button>
                {(data.topics ?? [])
                  .filter((t) => topicCounts.has(t.key))
                  .map((t) => (
                    <button key={t.key} className={topic === t.key ? 'on' : ''} aria-pressed={topic === t.key} onClick={() => setTopic(t.key)}>
                      {topic === t.key && <Icon name="check" size={12} />} {t.name}
                    </button>
                  ))}
              </span>
            </div>
          )}
          {cat === 'all' && !guideFirst && (data.copies ?? 0) > 0 && (
            <p className="wx-live-folded">
              {(data.channelCount ?? 0).toLocaleString()} channels. {(data.copies ?? 0).toLocaleString()} duplicate copies (HD, FHD, backups) are folded into
              their channel, and used automatically if it won't play.
            </p>
          )}
          {cat !== 'recordings' && list.length === 0 && (
            <p className="wx-dim">{cat === 'all' ? 'No channels here. Try another country or topic.' : 'No channels here. Star a channel to add it to Favourites.'}</p>
          )}
          {cat !== 'recordings' && list.length > 0 && (
            <div className="wx-live-head">
              {guideFirst ? (
                <span className="wx-guide-steps" role="group" aria-label="Guide time">
                  <button onClick={() => setShift((n) => n - 1)} disabled={start - 3 * 3_600_000 < Date.now() - maxBack} aria-label="Earlier">
                    <Icon name="chevron-left" size={16} />
                  </button>
                  <button onClick={() => setShift(0)} disabled={shift === 0}>
                    Now
                  </button>
                  <button onClick={() => setShift((n) => n + 1)} disabled={shift >= 7 * 8} aria-label="Later">
                    <Icon name="chevron-right" size={16} />
                  </button>
                  <label className="wx-guide-day">
                    <span className="sr-only">Day</span>
                    <select value={Math.max(0, Math.round((dayStart(start) - dayStart(Date.now())) / 86_400_000))} onChange={(e) => setShift(shiftToDay(Number(e.target.value)))}>
                      {Array.from({ length: 7 }, (_, d) => (
                        <option key={d} value={d}>
                          {d === 0 ? 'Today' : d === 1 ? 'Tomorrow' : new Date(Date.now() + d * 86_400_000).toLocaleDateString([], { weekday: 'long' })}
                        </option>
                      ))}
                    </select>
                  </label>
                  {shift !== 0 && <small>{when(new Date(start).toISOString())}</small>}
                </span>
              ) : (
                <>
                  <h3>{view === 'now' ? 'On now' : 'Guide'}</h3>
                  <small>
                    {shownList.length} {shownList.length === 1 ? 'channel' : 'channels'}
                    {findText ? ` matching “${find.trim()}”` : view === 'now' ? ' live' : ''}
                  </small>
                </>
              )}
              {guideFirst && (
                <label className="wx-live-search">
                  <Icon name="search" size={14} />
                  <input value={find} onChange={(e) => setFind(e.target.value)} placeholder="Search channels" aria-label="Search channels" />
                </label>
              )}
              <span className="wx-live-head-tools">
                {cat !== 'recent' && (
                  <label className="wx-live-sort">
                    <span className="sr-only">Order</span>
                    <select value={sort} onChange={(e) => setSort(e.target.value as 'top' | 'az' | 'num')}>
                      <option value="top">Top channels</option>
                      <option value="az">Sorted A–Z</option>
                      <option value="num">By channel number</option>
                    </select>
                  </label>
                )}
                <span className="wx-live-views" role="group" aria-label="View">
                  <button className={view === 'now' ? 'on' : ''} onClick={() => chooseView('now')} aria-pressed={view === 'now'}>
                    On now
                  </button>
                  <button className={view === 'guide' ? 'on' : ''} onClick={() => chooseView('guide')} aria-pressed={view === 'guide'}>
                    Guide
                  </button>
                </span>
              </span>
            </div>
          )}
          {cat !== 'recordings' && view === 'now' && visible.length > 0 && (
            <div className="wx-chan-grid">
              {visible.map((c) => {
                const n = c.now
                const s0 = n ? Date.parse(n.start) : 0
                const e0 = n ? Date.parse(n.stop) : 0
                const pct = n ? Math.min(1, Math.max(0, (now - s0) / (e0 - s0))) : 0
                const left = n ? Math.max(0, Math.round((e0 - now) / 60000)) : 0
                return (
                  <div className={`wx-chan-card${c.id === ch ? ' playing' : ''}`} key={c.id} data-ch={c.id}>
                    <button className="wx-chan-card-main" onClick={() => pick(c)} title={c.id === ch ? `${c.name}: full screen` : `Watch ${c.name}`}>
                      <span className="wx-chan-card-logo">
                        <ChannelLogo name={c.name} src={c.logo} />
                      </span>
                      <span className="wx-chan-card-text">
                        <small>
                          <i className="wx-chan-live" aria-hidden="true" />
                          {c.id === ch ? `Playing · ${c.name}` : c.name}
                        </small>
                        <b>{n?.title ?? (data.guideReady ? c.name : 'Loading the guide…')}</b>
                        {n?.desc && <span className="wx-chan-card-desc">{n.desc}</span>}
                        {n && (
                          <span className="wx-chan-card-prog">
                            <span>
                              <i style={{ width: `${pct * 100}%` }} />
                            </span>
                            <small>{left < 60 ? `${left}m left` : `${Math.floor(left / 60)}h ${left % 60}m left`}</small>
                          </span>
                        )}
                      </span>
                    </button>
                    <button
                      className={`wx-chan-star${c.favorite ? ' on' : ''}`}
                      onClick={() => void toggleFavorite(c)}
                      aria-label={c.favorite ? `Remove ${c.name} from Favourites` : `Add ${c.name} to Favourites`}
                      aria-pressed={c.favorite}
                    >
                      <Icon name="star" size={16} />
                    </button>
                  </div>
                )
              })}
              {shown < shownList.length && <div ref={more} style={{ height: 40 }} />}
            </div>
          )}
          {view === 'guide' && !guideFirst && list.length > 0 && (
            <div className="wx-guide-bar">
              <button className="wx-btn small" onClick={() => setShift((n) => n - 1)} disabled={start - 3 * 3_600_000 < Date.now() - maxBack}>
                <Icon name="chevron-left" size={16} /> Earlier
              </button>
              <button className="wx-btn small" onClick={() => setShift(0)} disabled={shift === 0}>
                Now
              </button>
              <button className="wx-btn small" onClick={() => setShift((n) => n + 1)} disabled={shift >= 8}>
                Later <Icon name="chevron-right" size={16} />
              </button>
              <span className="wx-dim">{when(new Date(start).toISOString())}</span>
              {maxBack > 0 && shift === 0 && <span className="wx-dim wx-guide-bar-hint">⟲ shows on channels that keep them can be watched again</span>}
            </div>
          )}
          {view === 'guide' && list.length > 0 && (
            <div className="wx-guide" ref={scroller} onMouseLeave={() => peek.set(null)}>
              <div className="wx-guide-inner" style={{ width: `calc(var(--wx-chan-w) + ${width}px)` }}>
                <div className="wx-guide-times">
                  <div className="wx-guide-corner">{hhmm(new Date(now))}</div>
                  <div className="wx-guide-slots" style={{ width }}>
                    {slots.map((t) => (
                      <span key={t} style={{ left: x(t) }}>
                        {hhmm(new Date(t))}
                      </span>
                    ))}
                  </div>
                </div>
                {visible.map((c) => {
                  const progs = guide[c.id] ?? (c.now ? [c.now, ...(c.next ? [c.next] : [])] : [])
                  const playing = c.id === ch
                  return (
                    <div className={`wx-guide-row${playing ? ' playing' : ''}`} key={c.id} data-ch={c.id}>
                      <div className="wx-guide-chan">
                        <button
                          className="wx-guide-chan-play"
                          onClick={() => pick(c)}
                          onMouseEnter={() => peek.set({ channel: c })}
                          onFocus={() => peek.set({ channel: c })}
                          title={playing ? `${c.name}: full screen` : `Watch ${c.name}`}
                        >
                          <span className="wx-guide-logo">
                            <ChannelLogo name={c.name} src={c.logo} />
                          </span>
                          <span className="wx-guide-name">
                            <small>{playing ? '▶ Playing' : c.num || ''}</small>
                            {c.name}
                          </span>
                        </button>
                        <button
                          className={`wx-guide-star${c.favorite ? ' on' : ''}`}
                          onClick={() => void toggleFavorite(c)}
                          aria-label={c.favorite ? `Remove ${c.name} from Favourites` : `Add ${c.name} to Favourites`}
                          aria-pressed={c.favorite}
                        >
                          <Icon name="star" size={16} />
                        </button>
                      </div>
                      <div className="wx-guide-progs" style={{ width }}>
                        {progs.length === 0 && (
                          <button className="wx-prog none" style={{ left: 0, width }} onClick={() => pick(c)}>
                            <b>{c.name}</b>
                            <small>{data.guideReady ? 'No guide for this channel' : ''}</small>
                          </button>
                        )}
                        {progs.map((p) => {
                          const s = Date.parse(p.start)
                          const e = Date.parse(p.stop)
                          if (e <= start || s >= end) return null
                          const onNow = s <= now && e > now
                          const left = x(s)
                          const w = Math.max(x(Math.min(e, end)) - left, 4)
                          const again = e <= now && canCatchup(c, p)
                          const reminded = s > now && reminders.has(c.id, p.start)
                          const recorded = !!recs.find(c.id, p.start)
                          const isPicked = picked?.channel.id === c.id && picked.show.start === p.start
                          const isCatchupPlaying = catchup && playing && Date.parse(p.start) === at
                          return (
                            <button
                              key={p.start}
                              className={`wx-prog${onNow ? ' now' : ''}${e <= now ? ' past' : ''}${again ? ' again' : ''}${isPicked || isCatchupPlaying ? ' picked' : ''}`}
                              style={{ left, width: w }}
                              title={`${p.title} · ${hhmm(new Date(s))}–${hhmm(new Date(e))}${p.desc ? `\n${p.desc}` : ''}`}
                              tabIndex={w < 30 ? -1 : 0}
                              onMouseEnter={() => peek.set({ channel: c, show: p })}
                              onFocus={() => peek.set({ channel: c, show: p })}
                              onClick={() => pick(c, p)}
                            >
                              <span className="wx-prog-text">
                                <b>
                                  {again && <Icon name="refresh" size={12} />}
                                  {reminded && <Icon name="clock" size={12} />}
                                  {recorded && <i className="wx-rec-dot" aria-label="Recording" />}
                                  {p.title}
                                </b>
                                <small>
                                  {hhmm(new Date(s))}–{hhmm(new Date(e))}
                                </small>
                              </span>
                            </button>
                          )
                        })}
                      </div>
                    </div>
                  )
                })}
                <div className="wx-guide-now" style={{ left: `calc(var(--wx-chan-w) + ${x(now)}px)` }} aria-hidden="true" />
                {shown < shownList.length && <div ref={more} style={{ height: 40 }} />}
              </div>
            </div>
          )}
        </div>
      </div>
    </div>
  )
}
