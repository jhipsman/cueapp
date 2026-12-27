import { usePrefs } from './prefs'
import { type CSSProperties, useCallback, useEffect, useRef, useState } from 'react'
import { useLocation, useNavigate, useParams, useSearchParams } from 'react-router-dom'
import { api, browserCantOpen, profileToken, type PlayAnswer, type PrepareStatus, type WatchKind, type WatchCard, type WatchEpisode, type WatchSkips } from '../api'
import Icon from '../components/Icon'
import { useDocumentTitle } from '../documentTitle'
import { epCode, playHref, Spinner } from './parts'
import { ReportSheet } from './reports'
import { pickVersionYourself, VersionSheet } from './versions'
import { FindLine } from './findLine'
import { loadSubsPrefs, saveSubsPrefs, type SubsPrefs } from './subsPrefs'
import { savedTheme } from './theme'
import { backKey, onTV, reducedMotion, type TVPlayerResult, tvRemote } from './tv'
import VideoControls from './VideoControls'
import { playbackRequests, resumePoint, vodRecovery, watchCheckpoint, watchPlayback } from './vodPlayback'
import FreeElsewhere from './FreeElsewhere'
import YouTubePlayer from './YouTubePlayer'
import { FloatingReactions, PartyPanel, startParty, useParty } from './party'

// How often where you are is saved while playing, and how long the "Next
// episode" card counts down before playing it.
const SAVE_EVERY_MS = 15_000
const NEXT_COUNTDOWN = 10
// Up next at the credits counts down longer: time to choose Watch credits.
const UP_NEXT_COUNTDOWN = 20

// The player: full screen, starts by itself. It asks the server for the best
// version Premiumize can stream, resumes where you stopped, saves where you
// are, quietly moves to the next version if one won't play, and offers the
// next episode at the end.
// Phones and tablets can hand a video to a player app, which plays what the
// browser can't. iPhone: Infuse or VLC; Android: VLC.
const UA = typeof navigator === 'undefined' ? '' : navigator.userAgent
const IOS = /iPhone|iPad|iPod/.test(UA) || (/Macintosh/.test(UA) && typeof navigator !== 'undefined' && navigator.maxTouchPoints > 1)
const ANDROID = /Android/.test(UA)

function playerApps(url: string): { name: string; href: string }[] {
  if (!url || onTV()) return []
  const u = encodeURIComponent(url)
  if (IOS) {
    return [
      { name: 'Infuse', href: `infuse://x-callback-url/play?url=${u}` },
      { name: 'VLC', href: `vlc-x-callback://x-callback-url/stream?url=${u}` },
    ]
  }
  if (ANDROID) {
    const [scheme, rest] = url.split('://')
    return [{ name: 'VLC', href: `intent://${rest}#Intent;scheme=${scheme};package=org.videolan.vlc;type=video/*;end` }]
  }
  return []
}

function OpenIn({ url, onOpen }: { url: string; onOpen: () => void }) {
  const apps = playerApps(url)
  if (apps.length === 0) return null
  return (
    <div className="wx-open-in">
      {apps.map((a) => (
        <a key={a.name} className="wx-btn small" href={a.href} onClick={onOpen}>
          Open in {a.name}
        </a>
      ))}
    </div>
  )
}

// skipButton is the skip button to show at pos: during the recap or the
// intro (not in its last two seconds).
function skipButton(skips: WatchSkips | null, pos: number): { label: string; to: number } | null {
  if (!skips) return null
  // A segment longer than 3 minutes is taken for bad timings and ignored.
  const sane = (s: { start: number; end: number }) => s.end - s.start >= 5 && s.end - s.start <= 180
  if (skips.recap && sane(skips.recap) && pos >= skips.recap.start && pos < skips.recap.end - 2) return { label: 'Skip recap', to: skips.recap.end }
  if (skips.intro && sane(skips.intro) && pos >= skips.intro.start && pos < skips.intro.end - 2) return { label: 'Skip intro', to: skips.intro.end }
  return null
}

// SKIP_SHOWN is how long Skip intro shows as the intro starts; after that it
// comes back only while the mouse or a key wakes the controls.
const SKIP_SHOWN = 8000

// CopyLink copies the video's address, to open in VLC on a computer (Media
// > Open Network Stream), which plays every format.
function CopyLink({ url }: { url: string }) {
  const [done, setDone] = useState(false)
  if (!url) return null
  return (
    <div className="wx-open-in">
      <button
        className="wx-btn small"
        onClick={() => {
          void navigator.clipboard
            ?.writeText(url)
            .then(() => setDone(true))
            .catch(() => window.prompt('Copy this link into VLC (Media > Open Network Stream):', url))
        }}
      >
        <Icon name={done ? 'check' : 'external'} size={14} /> {done ? 'Copied: paste it in VLC' : 'Copy link for VLC'}
      </button>
    </div>
  )
}

// Episodes played on by themselves in a row with nobody pressing anything
// (kept across episodes: each opens this page again).
let autoInARow = 0
const STILL_WATCHING_AFTER = 3

export default function PlayerPage() {
  const params = useParams()
  const navigate = useNavigate()
  // Arriving from Up next: its still holds the screen while the episode starts.
  const arrivedStill = (useLocation().state as { still?: string } | null)?.still
  const prefs = usePrefs()
  // A watch party (party.tsx): ?party=CODE in the address.
  const [search, setSearch] = useSearchParams()
  const partyCode = search.get('party')
  const withParty = (href: string) => (partyCode ? `${href}?party=${partyCode}` : href)
  const [partyOpen, setPartyOpen] = useState(!!partyCode)
  // Leaving fades the picture to black first, then the page you came from
  // slides back in (as on the TV).
  const shell = useRef<HTMLDivElement>(null)
  const leaving = useRef<number | undefined>(undefined)
  const leave = useCallback(() => {
    const el = shell.current
    if (el?.classList.contains('leaving')) return // already on its way out
    if (!el || reducedMotion()) return navigate(-1)
    el.classList.add('leaving')
    leaving.current = window.setTimeout(() => navigate(-1), 220)
  }, [navigate])
  const kind = params.season !== undefined ? 'tv' : 'movie'
  const tmdbId = Number(params.tmdbId)
  const season = Number(params.season ?? 0)
  const episode = Number(params.episode ?? 0)
  const titleKey = `${kind}/${tmdbId}/${season}/${episode}`

  const video = useRef<HTMLVideoElement | null>(null)
  const [videoEl, setVideoEl] = useState<HTMLVideoElement | null>(null)
  const videoRef = useCallback((el: HTMLVideoElement | null) => {
    // A gain stage belongs to one media element. A converted stream or
    // another version replaces that element, so release its audio graph.
    if (!el && gain.current) {
      gain.current.node.disconnect()
      void gain.current.ctx.close().catch(() => undefined)
      gain.current = null
      setBoost(false)
    }
    video.current = el
    setVideoEl(el)
  }, [])
  const [selection, setSelection] = useState<{ key: string; answer: PlayAnswer } | null>(null)
  // React can reuse the player page for another episode. Never show the
  // previous source or send its progress to the new title during that render.
  const answer = selection?.key === titleKey ? selection.answer : null
  const [useOriginal, setUseOriginal] = useState(false)
  // The file converted by Cue as it plays, for a browser that can't open it:
  // where in the video the conversion started, and how long the video is.
  const [conv, setConv] = useState<{ stream: string; duration: number; offset: number } | null>(null)
  const converting = useRef(false)
  // The party (below), for a conversion starting where the party will be.
  const partyRef = useRef<{ startPoint: () => number | undefined } | null>(null)
  // Asked once past the last version: Cue then looks on the Internet
  // Archive and YouTube.
  const askedBeyond = useRef(false)
  // Skip intro and the credits (TheIntroDB, or learned from skips here):
  // where the picture is (seconds into the title), and the video's length.
  const [skips, setSkips] = useState<WatchSkips | null>(null)
  const [pos, setPos] = useState(0)
  const [length, setLength] = useState(0)
  const lastPos = useRef(0)
  const ownSeek = useRef(false) // a jump Cue made (resume, a skip button), not the viewer
  const jump = useRef<{ from: number; to: number; timer: number } | null>(null)
  const creditsDone = useRef(false)
  // Subtitles: how they're shown, and the one found for this video.
  const [subsPrefs, setSubsPrefs] = useState<SubsPrefs>(loadSubsPrefs)
  const [subs, setSubs] = useState<{ url: string; choice: number; choices: number } | null>(null)
  const [subsNote, setSubsNote] = useState('')
  const [error, setError] = useState('')
  const [note, setNote] = useState('')
  const [reporting, setReporting] = useState(false)
  const [finding, setFinding] = useState(false)
  // Volume boost (up to 200%): the sound through a gain stage. A browser
  // only lets a page boost a video it serves itself (Cue's own stream or a
  // converted one), not one straight from elsewhere.
  const [boost, setBoost] = useState(false)
  const gain = useRef<{ ctx: AudioContext; node: GainNode } | null>(null)
  const [next, setNext] = useState<WatchEpisode | null>(null)
  const checkedNext = useRef(false)
  const [countdown, setCountdown] = useState<number | null>(null)
  const [stillWatching, setStillWatching] = useState(false)
  // The next episode's card, offered at the credits; it only counts down
  // (and plays by itself) once this episode has really ended.
  const [offerNext, setOfferNext] = useState(false)
  // Up next, at the credits: the picture steps back to the left and the
  // next episode counts down beside it, then plays straight on (as on the
  // TV). Watch credits puts the picture back for the rest of the episode.
  const [postPlay, setPostPlay] = useState(0) // its count, in seconds (0: not showing)
  const watchedCredits = useRef(false)
  const [paused, setPaused] = useState(false)
  // A film that's part of a series: the next one, offered at the end.
  const [nextFilm, setNextFilm] = useState<WatchCard | null>(null)
  const skipSeen = useRef({ key: '', at: 0 })
  const [wokeAt, setWokeAt] = useState(0)
  useEffect(() => {
    let last = 0
    const wake = () => {
      const now = Date.now()
      if (now - last < 1000) return
      last = now
      setWokeAt(now)
    }
    window.addEventListener('pointermove', wake)
    window.addEventListener('keydown', wake)
    return () => {
      window.removeEventListener('pointermove', wake)
      window.removeEventListener('keydown', wake)
    }
  }, [])
  const resumeAt = useRef(0)
  // How many times this title moved on by itself because a version had no
  // sound; it stops after a couple, so it never runs through every version.
  const silentSkips = useRef(0)
  const [resumeReady, setResumeReady] = useState(false)
  const [attempt, setAttempt] = useState(0)
  const [interrupted, setInterrupted] = useState(false)
  const recovery = useRef(vodRecovery())
  const loading = useRef(false)
  const [loads] = useState(playbackRequests)
  const [conversions] = useState(playbackRequests)
  const [titles] = useState(playbackRequests)
  const hideNote = useRef<number | undefined>(undefined)
  // The watch party this player is in, for asking for the party's version.
  const inParty = useRef(search.get('party') ?? '')
  // The version list showing (versions.tsx); ?choose=1 opens with it.
  const [choosing, setChoosing] = useState(false)
  const chooseFirst = useRef(search.get('choose') === '1')
  useDocumentTitle(answer?.title ?? 'Playing')

  const load = useCallback(
    async (option: number, fresh = false, pick = '') => {
      if (loading.current) return
      loading.current = true
      const signal = loads.begin()
      conversions.cancel()
      window.clearTimeout(hideNote.current)
      setError('')
      try {
        const a = await api.playTMDB(kind, tmdbId, season, episode, option, fresh, !onTV(), inParty.current, signal, pick)
        if (signal.aborted) return
        if (!a.url && !a.streamUrl && !a.youtube && !a.convert) throw new Error('No playable stream was found for this title.')
        setSelection({ key: titleKey, answer: a })
        setConv(null)
        setSkips(null)
        setLength(0)
        setSubs(null)
        setSubsNote('')
        creditsDone.current = false
        converting.current = false
        recovery.current = vodRecovery()
        setAttempt(0)
        setInterrupted(false)
        setUseOriginal(!a.streamUrl)
      } catch (e) {
        if (!signal.aborted) setError(e instanceof Error ? e.message : String(e))
      } finally {
        if (!signal.aborted) loading.current = false
      }
    },
    [kind, tmdbId, season, episode, titleKey, loads, conversions],
  )

  // A new title or episode: start over.
  useEffect(() => {
    const signal = titles.begin()
    const player = shell.current
    inParty.current = partyCode ?? ''
    setSelection(null)
    setConv(null)
    setPos(0)
    lastPos.current = 0
    ownSeek.current = false
    setNext(null)
    checkedNext.current = false
    setCountdown(null)
    setStillWatching(false)
    setOfferNext(false)
    setPostPlay(0)
    watchedCredits.current = false
    setNextFilm(null)
    setNote('')
    resumeAt.current = 0
    silentSkips.current = 0
    askedBeyond.current = false
    setResumeReady(!!partyCode)
    // In a party, the party says where to start.
    if (!partyCode) {
      void resumePoint(signal, (request) => api.watchProgress(kind, tmdbId, season, episode, request)).then((at) => {
        if (signal.aborted) return
        resumeAt.current = at
        setResumeReady(true)
      })
    }
    // Pick version myself (or a title page's Choose a version): the version
    // list first. Not in a party, which plays the party's version.
    setChoosing(false)
    const listFirst = chooseFirst.current
    chooseFirst.current = false
    if (!partyCode && listFirst) setChoosing(true)
    else if (partyCode) void load(1)
    else
      void pickVersionYourself().then((on) => {
        if (signal.aborted) return
        if (on) setChoosing(true)
        else void load(1)
      })
    return () => {
      loads.cancel()
      conversions.cancel()
      titles.cancel()
      loading.current = false
      window.clearTimeout(hideNote.current)
      window.clearTimeout(leaving.current)
      player?.classList.remove('leaving')
      if (jump.current) window.clearTimeout(jump.current.timer)
      jump.current = null
    }
    // Creating a watch party updates the query string without leaving the title.
  }, [kind, tmdbId, season, episode, load, loads, conversions, titles])

  const save = useCallback((v = video.current) => {
    if (!v || !answer) return
    const point = watchCheckpoint(v, conv, kind === 'movie' ? skips : null)
    if (point) void api.saveWatchProgress({ kind, tmdbId, season, episode, ...point }).catch(() => undefined)
  }, [answer, conv, kind, tmdbId, season, episode, skips])

  // A minute in, look the next episode up, so it starts at once too.
  useEffect(() => {
    if (kind !== 'tv' || !answer) return
    const t = setTimeout(() => {
      api
        .watchNext(tmdbId, season, episode)
        .then((n) => api.prefetchPlay('tv', tmdbId, n.season, n.episode))
        .catch(() => undefined)
    }, 60_000)
    return () => clearTimeout(t)
  }, [kind, tmdbId, season, episode, answer])

  // On a TV, the app's own player plays it (every format, Dolby and DTS
  // sound) and saves where you are; this page waits and acts on how it ended.
  useEffect(() => {
    if (!onTV() || !answer || answer.youtube || !resumeReady || error) return
    const done = (r: TVPlayerResult) => {
      if (cancelled) return
      window.cueTvPlayerDone = undefined
      if (r.reason === 'ended' || r.reason === 'next') {
        if (kind !== 'tv') return navigate(-1)
        api
          .watchNext(tmdbId, season, episode)
          .then((n) => { if (!cancelled) navigate(withParty(playHref('tv', tmdbId, n.season, n.episode)), { replace: true }) })
          .catch(() => { if (!cancelled) navigate(-1) })
        return
      }
      if (r.reason === 'other') {
        resumeAt.current = r.position
        setNote(`Trying version ${answer.option + 1} of ${answer.options}.`)
        void load(answer.option + 1)
        return
      }
      if (r.reason === 'nosound') {
        // This version's sound can't play on this TV: the next one, from the
        // same point, a couple of times at most.
        resumeAt.current = r.position
        if (answer.option < answer.options && silentSkips.current < 2) {
          silentSkips.current++
          setNote(`Version ${answer.option} had no sound on this TV, so trying the next one.`)
          void load(answer.option + 1)
        } else {
          setError('The versions found have sound this TV can\'t play. Try again later for others.')
        }
        return
      }
      if (r.reason === 'error') {
        if (answer.option < answer.options || !askedBeyond.current) {
          if (answer.option >= answer.options) askedBeyond.current = true
          setNote(`Version ${answer.option} wouldn't play, so trying the next one.`)
          void load(answer.option + 1)
        } else {
          setError(`None of the versions found would play.${r.message ? ' ' + r.message : ''}`)
        }
        return
      }
      navigate(-1)
    }
    const label = kind === 'tv' ? epCode(season, episode) : ''
    let cancelled = false
    window.cueTvPlayerDone = done
    // The skip times go with it (waited for briefly; the player starts
    // without them if TheIntroDB is slow).
    const skipsSoon = Promise.race([
      api.watchSkips(kind, tmdbId, season, episode, 0).catch(() => ({}) as WatchSkips),
      new Promise<WatchSkips>((done) => setTimeout(() => done({}), 2000)),
    ])
    // Subtitles too, when they're on (or the TV app finds them when asked).
    const prefs = loadSubsPrefs()
    const subsSoon = prefs.on
      ? Promise.race([
          api
            .watchSubtitles(kind, tmdbId, season, episode, answer.release)
            .then((r) => new URL(r.url, window.location.href).toString())
            .catch(() => ''),
          new Promise<string>((done) => setTimeout(() => done(''), 8000)),
        ])
      : Promise.resolve('')
    // The title's artwork, for the TV app's starting screen.
    const artSoon = Promise.race([
      api
        .watchTitle(kind, tmdbId)
        .then((t) => t.backdropUrl ?? '')
        .catch(() => ''),
      new Promise<string>((done) => setTimeout(() => done(''), 1500)),
    ])
    void Promise.all([skipsSoon, subsSoon, artSoon]).then(([sk, subtitleUrl, backdrop]) => {
      if (cancelled) return
      window.CueTV?.play(
        JSON.stringify({
          url: answer.url,
          title: answer.title,
          subtitle: [label, answer.quality, answer.source && `via ${answer.source}`].filter(Boolean).join(' · '),
          startSec: resumeAt.current,
          hasOther: answer.option < answer.options,
          kind,
          tmdbId,
          season,
          episode,
          token: profileToken(),
          accent: savedTheme().accent, // the profile's color, for the player
          introStart: sk.intro?.start ?? 0,
          introEnd: sk.intro?.end ?? 0,
          recapStart: sk.recap?.start ?? 0,
          recapEnd: sk.recap?.end ?? 0,
          creditsStart: sk.creditsStart ?? 0,
          creditsFromEnd: sk.creditsFromEnd ?? 0,
          subtitleUrl,
          backdrop,
          thumbs: answer.thumbs ?? '',
          subsOn: prefs.on,
          subsSize: prefs.size,
          subsBand: prefs.band,
          release: answer.release,
        }),
      )
    })
    return () => {
      cancelled = true
      if (window.cueTvPlayerDone === done) window.cueTvPlayerDone = undefined
    }
  }, [answer, resumeReady, error, kind, tmdbId, season, episode, load, navigate])

  // An open control menu consumes Back before it reaches the player.
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (!backKey(e) || e.defaultPrevented || e.isComposing || e.ctrlKey || e.altKey || e.metaKey) return
      if (document.fullscreenElement || reporting || finding) return
      e.preventDefault()
      if (e.repeat) return
      if (partyCode && partyOpen) setPartyOpen(false)
      else leave()
    }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [leave, reporting, finding, partyCode, partyOpen])

  // Anyone pressing a key or touching the player: the "Still watching?"
  // count starts again.
  useEffect(() => {
    const here = () => (autoInARow = 0)
    window.addEventListener('keydown', here)
    window.addEventListener('pointerdown', here)
    return () => {
      window.removeEventListener('keydown', here)
      window.removeEventListener('pointerdown', here)
    }
  }, [])

  // The next-episode countdown.
  useEffect(() => {
    if (!answer || countdown === null || !next) return
    // Up next waits while the credits are paused.
    if (postPlay > 0 && paused && countdown > 0) return
    if (countdown <= 0) {
      autoInARow++
      navigate(withParty(playHref('tv', tmdbId, next.season, next.episode)), { replace: true, state: { still: next.stillUrl } })
      return
    }
    const t = setTimeout(() => setCountdown((c) => (c === null ? null : c - 1)), 1000)
    return () => clearTimeout(t)
  }, [answer, countdown, next, navigate, tmdbId, postPlay, paused])

  // Some versions carry sound a browser can't play (Dolby, DTS, TrueHD):
  // the picture plays in silence. A few seconds in, if no sound has been
  // decoded, move on to the next version from the same point.
  useEffect(() => {
    if (!answer || onTV()) return
    // Checked once the video has played a few seconds (it may buffer first).
    const t = setInterval(() => {
      const v = video.current as (HTMLVideoElement & { webkitAudioDecodedByteCount?: number; mozHasAudio?: boolean; audioTracks?: { length: number } }) | null
      if (!v || v.paused || playedFor(v) < 4) return
      clearInterval(t)
      const silent =
        v.webkitAudioDecodedByteCount === 0 || v.mozHasAudio === false || (v.audioTracks !== undefined && v.audioTracks.length === 0)
      if (!silent) return
      // Cue can convert the sound into one the browser plays, from here.
      resumeAt.current = Math.floor((conv?.offset ?? 0) + v.currentTime)
      if (startConvert('No sound in this browser, so Cue is converting the sound…', true)) return
      if (answer.option < answer.options && silentSkips.current < 2) {
        silentSkips.current++
        resumeAt.current = Math.floor((conv?.offset ?? 0) + v.currentTime)
        setNote(`Version ${answer.option} had no sound in this browser, so trying the next one.`)
        void load(answer.option + 1)
      } else {
        setNote('No sound in this browser: its sound is Dolby or DTS. Pick another in Versions, or watch on the TV app.')
      }
    }, 2000)
    return () => clearInterval(t)
  }, [answer, useOriginal, conv, load])

  // Subtitles, when they're on (each one found uses a download from the
  // day's OpenSubtitles allowance, so only then).
  const subsWanted = subsPrefs.on && !!answer && !answer.youtube && !onTV()
  useEffect(() => {
    if (!subsWanted || !answer || subs) return
    let live = true
    setSubsNote('Finding subtitles…')
    api
      .watchSubtitles(kind, tmdbId, season, episode, answer.release)
      .then((r) => {
        if (!live) return
        setSubs(r)
        setSubsNote('')
      })
      .catch((e) => live && setSubsNote(e instanceof Error ? e.message : String(e)))
    return () => {
      live = false
    }
  }, [subsWanted, answer, subs, kind, tmdbId, season, episode])

  // Show or hide the track as the setting says (the <track> loads with the
  // video, hidden).
  useEffect(() => {
    const v = videoEl
    if (!v) return
    const apply = () => {
      for (const t of Array.from(v.textTracks)) t.mode = subsPrefs.on ? 'showing' : 'disabled'
    }
    apply()
    v.textTracks.addEventListener?.('addtrack', apply)
    return () => v.textTracks.removeEventListener?.('addtrack', apply)
  }, [videoEl, subs, subsPrefs.on, conv])

  const setPrefs = (p: Partial<SubsPrefs>) =>
    setSubsPrefs((old) => {
      const next = { ...old, ...p }
      saveSubsPrefs(next)
      return next
    })

  // The skip times, once the video's length is known (it picks the cut).
  useEffect(() => {
    if (!answer || answer.youtube || onTV() || length <= 0 || skips) return
    let live = true
    api
      .watchSkips(kind, tmdbId, season, episode, length)
      .then((s) => live && setSkips(s))
      .catch(() => live && setSkips({}))
    return () => {
      live = false
    }
  }, [answer, length, skips, kind, tmdbId, season, episode])

  // seekAbs moves to a point in the title (also in a converted video).
  function seekAbs(t: number) {
    ownSeek.current = true
    const v = video.current
    // A converted video jumps within what's already been made (quick: on an
    // iPhone the conversion runs well ahead of the picture); only further
    // than that does it start the conversion again from there.
    if (conv?.stream && !(v && inConverted(t))) void restartAt(conv, t)
    else if (v) v.currentTime = conv?.stream ? t - conv.offset : t
  }

  // restartAt starts the conversion again from t. A copied picture can only
  // start at a keyframe (a few seconds earlier), and the sound starts there
  // with it; Cue says where, so the timeline matches the picture.
  async function restartAt(c: NonNullable<typeof conv>, t: number) {
    if (loading.current) return
    converting.current = true
    const signal = conversions.begin()
    const start = await api.convertStart(c.stream, Math.max(0, t), signal).catch(() => Math.max(0, Math.floor(t)))
    if (signal.aborted) return
    converting.current = false
    // The nearest keyframe may be identical to the previous one. A fresh
    // attempt still needs a new request even when the URL did not change.
    setAttempt((n) => n + 1)
    setConv((now) => (now && now.stream === c.stream ? { ...now, offset: start } : now))
  }

  // inConverted says whether a point in the title is in the part of the
  // converted video already made (so the player can go there by itself).
  function inConverted(t: number): boolean {
    const v = video.current
    if (!v || !conv?.stream) return true
    const at = t - conv.offset
    if (at < 0) return false
    for (let i = 0; i < v.seekable.length; i++) {
      if (v.seekable.start(i) <= at && at <= v.seekable.end(i) - 1) return true
    }
    return false
  }

  // noteJump gathers the viewer's jumps forward (several presses of +10s
  // count as one); a jump over the start of an episode teaches Cue its
  // intro, unless TheIntroDB already knows it.
  function noteJump(from: number, to: number) {
    if (kind !== 'tv' || to <= from) return
    const j = jump.current
    if (j && Math.abs(from - j.to) < 4) {
      window.clearTimeout(j.timer)
      j.to = to
    } else {
      if (j) window.clearTimeout(j.timer)
      jump.current = { from, to, timer: 0 }
    }
    const cur = jump.current!
    cur.timer = window.setTimeout(() => {
      jump.current = null
      if (cur.from < 480 && cur.to - cur.from >= 15 && cur.to - cur.from <= 200) {
        void api.learnSkip({ kind, tmdbId, season, segment: 'intro', start: Math.round(cur.from), end: Math.round(cur.to) }).catch(() => undefined)
        // Theirs wins from now on (TheIntroDB's may be for another cut).
        setSkips((s) => ({ ...(s ?? {}), intro: { start: cur.from, end: cur.to }, source: 'learned' }))
      }
    }, 4000)
  }

  function onSeeking() {
    const v = video.current
    if (!v) return
    // A seek into the buffered part supersedes a slower conversion restart.
    if (conv) {
      conversions.cancel()
      converting.current = false
    }
    const to = (conv?.offset ?? 0) + v.currentTime
    if (ownSeek.current) {
      ownSeek.current = false
    } else {
      noteJump(lastPos.current, to)
    }
    lastPos.current = to
  }

  function onLoaded() {
    const v = video.current
    setLength(conv?.stream ? conv.duration : v && isFinite(v.duration) ? v.duration : 0)
    if (conv) {
      resumeAt.current = 0 // the conversion started there already
      return
    }
    if (v && resumeAt.current > 0 && resumeAt.current < v.duration - (attempt > 0 ? 0 : 60)) {
      ownSeek.current = true
      v.currentTime = resumeAt.current
    }
    resumeAt.current = 0
  }

  // Near the end of an episode, find the next one (once).
  function onTime() {
    const v = video.current
    if (v) {
      const at = (conv?.offset ?? 0) + v.currentTime
      lastPos.current = at
      setPos(at)
      // The credits: the next episode's card, to press if wanted. Nothing
      // starts by itself until the episode ends (credits times can be off).
      const creditsAt = skips?.creditsStart || (skips?.creditsFromEnd && length ? length - skips.creditsFromEnd : 0)
      // An episode's credits are a few minutes at most: a time further back
      // is a guess that would offer the next episode mid-scene.
      const creditsOk = creditsAt > 0 && (!length || length - creditsAt <= 240)
      const all = conv ? conv.duration : v.duration
      const left = all && isFinite(all) ? all - at : Infinity
      if (kind === 'tv' && creditsOk && at >= creditsAt && !creditsDone.current) {
        creditsDone.current = true
        if (!autoUpNext()) setOfferNext(true)
      }
      // One lookup as the credits approach. The end event can retry if
      // necessary. A season finale must not poll on every timeupdate.
      if (kind === 'tv' && !next && !checkedNext.current && (creditsDone.current || left < 60)) {
        checkedNext.current = true
        const signal = titles.signal
        api
          .watchNext(tmdbId, season, episode)
          .then((n) => {
            if (!signal?.aborted) setNext(n)
          })
          .catch(() => undefined)
      }
      // Up next: from the credits, or the last seconds where they aren't known.
      const from = creditsOk ? creditsAt : all - UP_NEXT_COUNTDOWN
      if (kind === 'tv' && next && !postPlay && countdown === null && !watchedCredits.current && autoUpNext() && !v.paused && Number.isFinite(left) && left > 2 && at >= from) {
        setOfferNext(false)
        const secs = Math.min(UP_NEXT_COUNTDOWN, Math.floor(left))
        setPostPlay(secs)
        setCountdown(secs)
      }
    }
  }

  // The episode has ended: the next one plays after a short countdown.
  // With Settings > Playback > Autoplay off, it's only offered.
  function onEnded() {
    save()
    const signal = titles.signal
    // Up next was counting down over the credits: the next one plays now.
    if (postPlay > 0 && next) {
      setCountdown(0)
      return
    }
    if (kind === 'movie') {
      api
        .watchTitle('movie', tmdbId)
        .then((t) => { if (!signal?.aborted) setNextFilm(t.collection?.next ?? null) })
        .catch(() => undefined)
      return
    }
    if (kind !== 'tv') return
    // After three episodes in a row with nobody there, ask instead of
    // playing a fourth (not in a watch party: the party decides).
    const after = () => {
      if (autoInARow >= STILL_WATCHING_AFTER && !partyCode) {
        setStillWatching(true)
        setOfferNext(true)
        return
      }
      if (prefs.on('autoplayNext')) setCountdown(NEXT_COUNTDOWN)
      else setOfferNext(true)
    }
    if (next) {
      after()
      return
    }
    api
      .watchNext(tmdbId, season, episode)
      .then((n) => {
        if (signal?.aborted) return
        setNext(n)
        after()
      })
      .catch(() => undefined)
  }

  // This version won't play here: its original file, then the next version.
  // Once a version has played for a while it is never swapped for another
  // by itself: a hiccup picks it up again where it was (twice at most), and
  // after that the viewer chooses (Versions > Other version).
  function playedFor(v: HTMLVideoElement) {
    let sec = 0
    for (let i = 0; i < v.played.length; i++) sec += v.played.end(i) - v.played.start(i)
    return sec
  }
  function midShow(): boolean {
    const v = video.current
    if (!answer || !v) return false
    const action = recovery.current(playedFor(v))
    if (action === 'fallback') return false
    if (action === 'retry') {
      const pos = (conv?.offset ?? 0) + v.currentTime || resumeAt.current
      setNote('Lost the stream for a moment, picking up where it was…')
      if (conv?.stream) void restartAt(conv, pos)
      else {
        resumeAt.current = pos
        // Keep the direct element and its audio graph. Re-arm the watchdog
        // even though load() reuses the same source URL.
        setAttempt((n) => n + 1)
        v.load()
      }
      return true
    }
    setInterrupted(true)
    setNote('This version keeps stopping. Open Versions to try another or search again.')
    return true
  }

  function onError() {
    if (!answer || loading.current || converting.current) return
    if (midShow()) return
    // Metadata can load before a codec error. Keep the resumed position
    // when switching to the original, conversion or alternate version.
    const at = (conv?.offset ?? 0) + (video.current?.currentTime ?? 0)
    if (at > 0) resumeAt.current = at
    // A failed audio-only conversion can still have an original stream
    // URL. Toggling useOriginal alone would leave the conversion mounted.
    if (conv) {
      moveOn()
      return
    }
    if (!useOriginal && answer.url && answer.streamUrl) {
      setUseOriginal(true)
      return
    }
    // The browser can't open this file: Cue converts it as it plays.
    if (!startConvert('Converting this version so this browser can play it…')) moveOn()
  }

  // startConvert has Cue convert this version as it plays (from
  // resumeAt), once; false when it can't or already did. soundOnly: the
  // browser already shows this picture and only the sound was silent, so
  // the picture is kept as it is and just the sound is remade (quick, and
  // no hopping between versions that all have the same Dolby sound).
  function startConvert(why: string, soundOnly = false): boolean {
    if (!answer?.convert || conv || converting.current || loading.current) return false
    converting.current = true
    const signal = conversions.begin()
    setNote(why)
    api
      .convertProbe(answer.convert, signal)
      .then((p) => {
        if (signal.aborted) return
        // Remaking the whole picture is slow on a small server: other
        // versions are tried first, and this is the last resort.
        if (!soundOnly && !p.copyVideo && answer.option < answer.options) {
          moveOn()
          return
        }
        const stream = soundOnly ? `${p.stream}${p.stream.includes('?') ? '&' : '?'}keep=1` : p.stream
        // In a party, it starts where the party will be once it's going
        // (at the keyframe there, when the picture is copied: restartAt).
        const at = Math.max(0, partyRef.current?.startPoint() ?? resumeAt.current)
        void api
          .convertStart(stream, at, signal)
          .catch(() => Math.floor(at))
          .then((offset) => {
            if (signal.aborted) return
            converting.current = false
            setConv({ stream, duration: p.duration, offset })
          })
      })
      .catch(() => {
        if (signal.aborted) return
        converting.current = false
        if (soundOnly) setNote('Couldn’t fix the sound for this browser. Pick another in Versions, or watch on the TV app.')
        else moveOn()
      })
    return true
  }

  const stalled = useRef<() => void>(() => undefined)
  stalled.current = () => {
    if (error || !answer) return
    setNote('This version is taking too long to play, so trying another.')
    onError()
  }

  // The next version, or nothing more to try.
  function moveOn() {
    if (!answer) return
    if (answer.option < answer.options || !askedBeyond.current) {
      if (answer.option >= answer.options) askedBeyond.current = true
      setNote(`Version ${answer.option} wouldn't play here, so trying the next one.`)
      void load(answer.option + 1)
      return
    }
    setError(
      playerApps(answer.url).length > 0
        ? 'None of the versions found will play in this browser. Open it in a player app instead:'
        : 'None of the versions found will play in this browser (their video or sound is in a format browsers don’t open). Watch it on the TV app, or copy the link into VLC:',
    )
  }

  // A file this browser surely can't open is converted at once, rather than
  // tried first (and waited on) only to fail.
  const convertFirst = !!answer && !onTV() && !answer.youtube && !answer.streamUrl && !!answer.convert && (!answer.url || browserCantOpen(answer.fileName, answer.release))
  useEffect(() => {
    // Once it's known where to start (where you stopped).
    if (convertFirst && resumeReady) startConvert('This version needs converting for this browser…')
  }, [convertFirst, answer, resumeReady]) // eslint-disable-line react-hooks/exhaustive-deps
  // Listen on phone (from the TV): sound only, the picture hidden.
  const listenOnly = search.get('listen') === '1'
  const sameOrigin = (u: string) => {
    try {
      return new URL(u, location.href).origin === location.origin
    } catch {
      return false
    }
  }
  const setVolumeBoost = (on: boolean) => {
    const v = video.current
    if (!v) return
    if (!gain.current) {
      const ctx = new AudioContext()
      const node = ctx.createGain()
      ctx.createMediaElementSource(v).connect(node).connect(ctx.destination)
      gain.current = { ctx, node }
    }
    void gain.current.ctx.resume().catch(() => setNote('Allow audio in this browser to boost the volume.'))
    gain.current.node.gain.value = on ? 2 : 1
    setBoost(on)
  }
  const src = answer
    ? convertFirst && !conv
      ? ''
      : conv?.stream
      ? `${conv.stream}&t=${conv.offset}`
      : useOriginal
        ? answer.url
        : answer.streamUrl || answer.url
    : ''
  // Hold autoplay until the initial progress request settles. Otherwise a
  // fast metadata event consumes the resume position before it arrives.
  const ready = !!answer && resumeReady && !error

  // Keep the outgoing element for cleanup: React has already cleared or
  // replaced the ref by then. A page hide also saves progress, without
  // interrupting picture-in-picture or a phone listening to a watch party.
  useEffect(() => {
    const current = video.current
    if (!ready || !current) return
    const persist = () => save(current)
    const t = setInterval(() => {
      if (!current.paused) persist()
    }, SAVE_EVERY_MS)
    window.addEventListener('pagehide', persist)
    return () => {
      clearInterval(t)
      window.removeEventListener('pagehide', persist)
      persist()
    }
  }, [save, ready, src])

  useEffect(() => {
    const current = video.current
    if (!ready || !src || !current || onTV() || answer.youtube) return
    return watchPlayback(current, document, () => loading.current || converting.current, () => {
      if (video.current === current) stalled.current()
    })
  }, [src, ready, answer, attempt])

  const party = useParty({
    code: partyCode,
    video: videoEl,
    title: { kind, tmdbId, season: kind === 'tv' ? season : undefined, episode: kind === 'tv' ? episode : undefined, title: answer?.title ?? '', option: answer?.option },
    position: () => (conv?.offset ?? 0) + (video.current?.currentTime ?? 0),
    seek: (sec) => seekAbs(sec),
    costlySeek: !!conv?.stream,
    canSeek: (sec) => inConverted(sec),
    follow: (t) => navigate(`${playHref(t.kind, t.tmdbId, t.season, t.episode)}?party=${partyCode}`, { replace: true }),
    startAt: (sec) => {
      resumeAt.current = sec
    },
  })
  useEffect(() => {
    partyRef.current = party
  })
  async function beginParty() {
    const v = video.current
    const signal = loads.signal
    try {
      const code = await startParty(
        { kind, tmdbId, season: kind === 'tv' ? season : undefined, episode: kind === 'tv' ? episode : undefined, title: answer?.title ?? '', option: answer?.option },
        (conv?.offset ?? 0) + (v?.currentTime ?? 0),
        !!v && !v.paused,
      )
      if (signal?.aborted) return
      search.set('party', code)
      setSearch(search, { replace: true })
      setPartyOpen(true)
      // Everyone plays the party's version (the one every device opens most
      // easily): when it isn't this one, this player moves to it too, from
      // the same moment, so all are on the same cut.
      inParty.current = code
      const a = await api.playTMDB(kind, tmdbId, season, episode, 1, false, !onTV(), code, signal).catch(() => null)
      if (!signal?.aborted && a && answer && a.url !== answer.url) {
        resumeAt.current = (conv?.offset ?? 0) + (v?.currentTime ?? 0)
        setNote('Switching to the version everyone in the party plays…')
        void load(1)
      }
    } catch (e) {
      if (!signal?.aborted) setNote(e instanceof Error ? e.message : String(e))
    }
  }

  // Up next plays on by itself: autoplay is on and someone has been
  // around lately (else "Still watching?" asks at the end, as before).
  function autoUpNext() {
    return prefs.on('autoplayNext') && (autoInARow < STILL_WATCHING_AFTER || !!partyCode)
  }

  const nextEpisode = () => {
    const signal = titles.signal
    return api
      .watchNext(tmdbId, season, episode)
      .then((n) => {
        if (!signal?.aborted) navigate(withParty(playHref('tv', tmdbId, n.season, n.episode)), { replace: true })
      })
      .catch(() => { if (!signal?.aborted) setNote('That was the latest episode.') })
  }

  // Skip intro: shown as the intro starts, gone after a few seconds, back
  // while the viewer moves the mouse or presses a key.
  const skipNow = skipButton(skips, pos)
  const skipKey = skipNow ? `${skipNow.label}@${skipNow.to}` : ''
  if (skipKey && skipSeen.current.key !== skipKey) skipSeen.current = { key: skipKey, at: Date.now() }
  const shownSkip = skipNow && (Date.now() - skipSeen.current.at < SKIP_SHOWN || Date.now() - wokeAt < 3000) ? skipNow : null

  const yt = ready ? answer.youtube : undefined
  const playing = ready && !onTV() && !yt
  return (
    <div className={`wx-player${partyCode && partyOpen ? ' with-party' : ''}${listenOnly ? ' listen-only' : ''}${postPlay > 0 ? ' postplay' : ''}`} ref={shell}>
      {listenOnly && answer && (
        <div className="wx-listen-card">
          <Icon name="headphones" size={44} />
          <b>{answer.title}</b>
          <span>The sound is playing here, in step with the TV.</span>
        </div>
      )}
      {partyCode && partyOpen && <PartyPanel party={party} code={partyCode} onClose={() => setPartyOpen(false)} />}
      {partyCode && <FloatingReactions list={party.floating} />}
      {partyCode && party.waitingFor.length > 0 && (
        <div className="wx-party-wait" role="status">
          <span className="wx-party-wait-dot" /> Waiting for {party.waitingFor.join(', ')}…
        </div>
      )}
      {partyCode && party.needsTap && (
        <button type="button" className="wx-party-tap" onClick={party.tap}>
          <Icon name="play" size={22} /> Tap to join the party
        </button>
      )}
      {!playing && !yt && (
        <div className="wx-player-top">
          <button className="wx-round" onClick={() => leave()} aria-label="Back">
            <Icon name="x" size={20} />
          </button>
          <div className="wx-player-title">
            {answer?.title ?? (choosing ? 'Choosing a version' : 'Finding the best version…')}
            {note && <small role="status">{note}</small>}
          </div>
        </div>
      )}

      {!answer && !error && arrivedStill && <img className="wx-player-still" src={arrivedStill} alt="" />}
      {(!answer || !resumeReady) && !error && !choosing && <Spinner label="Finding the best version to play…" />}
      {choosing && (
        <VersionSheet
          of={{ kind, tmdbId, season: kind === 'tv' ? season : undefined, episode: kind === 'tv' ? episode : undefined }}
          current={answer?.option}
          web={!onTV()}
          onPick={(v) => {
            setChoosing(false)
            if (answer) resumeAt.current = Math.floor((conv?.offset ?? 0) + (video.current?.currentTime ?? 0))
            loading.current = false
            void load(v.option, false, v.id)
          }}
          onClose={() => {
            setChoosing(false)
            if (!answer && !loading.current) leave()
          }}
        />
      )}
      {error && (
        <div className="wx-player-center">
          <p className="wx-error">{error}</p>
          {/Get it ready/.test(error) && (
            <GetItReady kind={kind} tmdbId={tmdbId} season={season} episode={episode} onReady={() => void load(1, true)} />
          )}
          <FreeElsewhere kind={kind} tmdbId={tmdbId} />
          {answer && <OpenIn url={answer.url} onOpen={() => undefined} />}
          {answer && !answer.youtube && playerApps(answer.url).length === 0 && !onTV() && <CopyLink url={answer.url} />}
          <div className="wx-actions" style={{ justifyContent: 'center' }}>
            <button className="wx-btn" onClick={() => void load(1, true)}>
              Search again
            </button>
            <button className="wx-btn" onClick={() => leave()}>
              Go back
            </button>
          </div>
        </div>
      )}

      {ready && onTV() && !yt && <Spinner label="Starting the player…" />}
      {ready && yt && (
        <YouTubePlayer
          id={yt}
          title={answer.title}
          note={note || `From YouTube · ${answer.release}`}
          startSec={resumeAt.current}
          onBack={() => leave()}
          onEnded={() => {
            if (kind === 'tv') void nextEpisode()
          }}
          onError={() => onError()}
          onNext={kind === 'tv' ? () => void nextEpisode() : undefined}
          onOther={answer.option < answer.options ? () => void load(answer.option + 1) : undefined}
        />
      )}
      {playing && (
        <>
          <video
            key={conv ? `${src}#${attempt}` : src}
            ref={videoRef}
            src={src || undefined}
            className={`cue-${subsPrefs.size}${subsPrefs.band ? ' cue-band' : ''}`}
            autoPlay
            playsInline
            onLoadedMetadata={onLoaded}
            onTimeUpdate={onTime}
            onSeeking={onSeeking}
            onPause={() => {
              setPaused(true)
              save()
            }}
            onPlay={() => setPaused(false)}
            onEnded={onEnded}
            onPlaying={() => {
              setInterrupted(false)
              // "Trying the next one" and the like have done their job.
              window.clearTimeout(hideNote.current)
              hideNote.current = window.setTimeout(() => setNote((current) => current === note ? '' : current), 5000)
            }}
            onError={onError}
          >
            {subs && (
              <track
                key={`${subs.url}-${conv?.offset ?? 0}`}
                kind="subtitles"
                srcLang="en"
                label="English"
                src={`${subs.url}${conv?.stream && conv.offset > 0 ? `&shift=${conv.offset}` : ''}`}
                default={subsPrefs.on}
              />
            )}
          </video>
          <VideoControls
            video={videoEl}
            interrupted={interrupted}
            title={answer.title}
            subtitle={[answer.quality, conv?.stream && 'converted for this browser'].filter(Boolean).join(' · ')}
            timeline={
              conv?.stream && conv.duration > 0
                ? {
                    offset: conv.offset,
                    duration: conv.duration,
                    onSeek: (sec) => {
                      if (ownSeek.current) ownSeek.current = false
                      else noteJump(lastPos.current, sec)
                      lastPos.current = sec
                      ownSeek.current = true // the reload that follows isn't the viewer's
                      if (conv) void restartAt(conv, sec)
                    },
                  }
                : undefined
            }
            onBack={() => leave()}
            note={note || subsNote}
            thumbs={answer.thumbs ? (sec) => `/api/thumb?u=${encodeURIComponent(answer.thumbs!)}&t=${Math.floor(sec / 10) * 10}` : undefined}
            captions={{
              on: subsPrefs.on,
              items: [
                { label: 'Off', checked: !subsPrefs.on, onClick: () => setPrefs({ on: false }) },
                { label: 'English', checked: subsPrefs.on, onClick: () => setPrefs({ on: true }) },
                ...(subs && subs.choices > 1
                  ? [
                      {
                        label: 'Out of time? Try another',
                        hint: `Subtitle ${subs.choice + 1} of ${subs.choices}`,
                        onClick: () => {
                          setPrefs({ on: true })
                          setSubsNote('Finding another subtitle…')
                          const signal = loads.signal
                          api
                            .watchSubtitles(kind, tmdbId, season, episode, answer.release, (subs.choice + 1) % subs.choices)
                            .then((r) => {
                              if (signal?.aborted) return
                              setSubs(r)
                              setSubsNote('')
                            })
                            .catch((e) => { if (!signal?.aborted) setSubsNote(e instanceof Error ? e.message : String(e)) })
                        },
                      },
                    ]
                  : []),
                { label: 'Small text', checked: subsPrefs.size === 'small', onClick: () => setPrefs({ size: 'small' }) },
                { label: 'Medium text', checked: subsPrefs.size === 'medium', onClick: () => setPrefs({ size: 'medium' }) },
                { label: 'Large text', checked: subsPrefs.size === 'large', onClick: () => setPrefs({ size: 'large' }) },
                {
                  label: subsPrefs.band ? 'Dark band behind: on' : 'Dark band behind: off',
                  onClick: () => setPrefs({ band: !subsPrefs.band }),
                },
              ],
            }}
            actions={
              <>
                {!onTV() && (
                  <button
                    className={`vx-text-btn${partyCode ? ' lit' : ''}`}
                    onClick={() => (partyCode ? setPartyOpen((o) => !o) : void beginParty())}
                    aria-label={partyCode ? 'Watch party chat' : 'Start a watch party'}
                  >
                    <Icon name="users" size={20} />
                    <span>{partyCode ? 'Party' : 'Watch party'}</span>
                    {partyCode && !partyOpen && party.unread > 0 && <i className="vx-badge">{party.unread}</i>}
                  </button>
                )}
                {kind === 'tv' ? (
                <button
                  className="vx-text-btn"
                  onClick={() => {
                    // Next pressed near the end: where the credits start.
                    if (length > 0 && !skips?.creditsStart && length - pos >= 15 && length - pos <= 900 && pos > length * 0.7) {
                      void api.learnSkip({ kind, tmdbId, season, segment: 'credits', start: Math.round(pos), duration: Math.round(length) }).catch(() => undefined)
                    }
                    void nextEpisode()
                  }}
                  aria-label="Next episode"
                >
                  <Icon name="skip-forward" size={22} fill="currentColor" />
                  <span>Next episode</span>
                </button>
                ) : null}
              </>
            }
            menu={{
              label: 'Versions',
              icon: 'layers',
              heading: `Version ${answer.option} of ${answer.options}`,
              items: [
                {
                  label: [answer.quality, answer.source && `via ${answer.source}`].filter(Boolean).join(' · ') || 'This version',
                  hint: answer.release,
                  disabled: true,
                },
                ...(kind === 'tv'
                  ? [
                      {
                        label: skips?.intro || skips?.recap ? 'Skip intro is on' : 'Skip intro: no times yet',
                        hint: !skips
                          ? 'Looking them up…'
                          : skips.source?.startsWith('learned')
                            ? 'Learned from a skip in this show'
                            : skips.source?.includes('theintrodb')
                              ? 'Times from TheIntroDB. If they’re off, skip the intro yourself once and Cue uses yours'
                              : 'Jump over the intro once and the rest of the show gets the button',
                        disabled: true,
                      },
                    ]
                  : []),
                {
                  label: 'All versions',
                  hint: answer.options > 1 ? `Pick from the ${answer.options} found` : 'See what was found',
                  onClick: () => setChoosing(true),
                },
                {
                  label: 'Try another version',
                  hint: answer.option < answer.options ? `Version ${answer.option + 1} of ${answer.options}` : 'This is the last one found',
                  disabled: answer.option >= answer.options,
                  onClick: () => {
                    resumeAt.current = Math.floor((conv?.offset ?? 0) + (video.current?.currentTime ?? 0))
                    void load(answer.option + 1)
                  },
                },
                ...(answer.convert && !conv?.stream
                  ? [
                      {
                        label: 'No sound? Fix it',
                        hint: 'Cue converts the sound so this browser can play it',
                        onClick: () => {
                          resumeAt.current = Math.floor(video.current?.currentTime ?? 0)
                          startConvert('Converting the sound for this browser…', true)
                        },
                      },
                    ]
                  : []),
                ...(answer.url && !onTV()
                  ? [
                      {
                        label: 'Download',
                        hint: answer.sizeBytes ? `Save it to watch offline (${(answer.sizeBytes / 1e9).toFixed(1)} GB)` : 'Save it to watch offline',
                        href: answer.url,
                      },
                    ]
                  : []),
                ...playerApps(answer.url).map((a) => ({
                  label: `Open in ${a.name}`,
                  hint: 'Plays every kind of sound',
                  href: a.href,
                  onClick: () => video.current?.pause(),
                })),
                ...(answer.release
                  ? [
                      {
                        label: 'Wrong video',
                        hint: 'Not this title? Cue never uses this version for it again',
                        onClick: () => {
                          const at = answer.option
                          const signal = loads.signal
                          void api
                            .markWrongVersion({ kind, tmdbId, season: kind === 'tv' ? season : 0, episode: kind === 'tv' ? episode : 0, release: answer.release })
                            .then(() => {
                              if (signal?.aborted) return
                              setNote('Got it: that version won’t be used for this again. Trying the next one…')
                              resumeAt.current = 0
                              // The same number is now the next version (this one's gone).
                              void load(at)
                            })
                            .catch((e) => { if (!signal?.aborted) setNote(e instanceof Error ? e.message : String(e)) })
                        },
                      },
                    ]
                  : []),
                { label: 'Search again', hint: 'Look for versions afresh', onClick: () => void load(1, true) },
                {
                  label: 'Find a line',
                  hint: 'Type words someone says and jump there',
                  onClick: () => setFinding(true),
                },
                ...(!onTV()
                  ? [
                      {
                        label: boost ? 'Volume boost: on (200%)' : 'Volume boost (200%)',
                        hint: src && sameOrigin(src) ? 'For quiet films and noisy rooms' : 'Works when Cue converts the video (No sound? Fix it)',
                        disabled: !(src && sameOrigin(src)),
                        onClick: () => setVolumeBoost(!boost),
                      },
                    ]
                  : []),
                {
                  label: 'Report a problem',
                  hint: 'Sound, subtitles, the picture… the owner hears about it',
                  onClick: () => {
                    video.current?.pause()
                    setReporting(true)
                  },
                },
              ],
            }}
          />
        </>
      )}

      {finding && answer && (
        <FindLine
          subtitleUrl={async () => {
            if (subs) return subs.url
            const r = await api.watchSubtitles(kind, tmdbId, season, episode, answer.release)
            setSubs(r)
            return r.url
          }}
          onJump={(t) => seekAbs(t)}
          onClose={() => setFinding(false)}
        />
      )}

      {reporting && answer && (
        <ReportSheet
          of={{ kind, tmdbId, season: kind === 'tv' ? season : 0, episode: kind === 'tv' ? episode : 0, title: answer.title, release: answer.release }}
          onClose={(sent) => {
            setReporting(false)
            if (sent) setNote('Sent. The owner will look at it, and you’ll hear back.')
          }}
        />
      )}

      {playing && shownSkip && (
        <button className="wx-skip" onClick={() => seekAbs(shownSkip.to)}>
          {shownSkip.label} <Icon name="skip-forward" size={18} fill="currentColor" />
        </button>
      )}

      {nextFilm && (
        <div className="wx-next">
          {nextFilm.backdropUrl && <img src={nextFilm.backdropUrl} alt="" />}
          <div className="wx-next-body">
            <small>Next in the series</small>
            <div style={{ fontWeight: 700 }}>
              {nextFilm.title}
              {nextFilm.year ? ` (${nextFilm.year})` : ''}
            </div>
            <div className="wx-next-actions">
              <button className="wx-btn play small" onClick={() => navigate(withParty(playHref('movie', nextFilm.tmdbId)), { replace: true })}>
                <Icon name="play" size={16} /> Play
              </button>
              <button className="wx-btn small" onClick={() => setNextFilm(null)}>
                Hide
              </button>
            </div>
          </div>
        </div>
      )}

      {next && postPlay > 0 && countdown !== null && (
        <div className="wx-upnext" role="dialog" aria-label="Up next">
          {next.stillUrl && <img src={next.stillUrl} alt="" />}
          <small>Up next</small>
          <div className="wx-upnext-code">{epCode(next.season, next.episode)}</div>
          <h2>{next.title}</h2>
          {next.overview && <p>{next.overview}</p>}
          <div className="wx-next-actions">
            <button className="wx-btn play wx-upnext-go" onClick={() => setCountdown(0)} autoFocus>
              <span
                className="wx-upnext-fill"
                style={{ '--fill': `${postPlay}s`, animationPlayState: paused ? 'paused' : 'running' } as CSSProperties}
                key={`${next.season}-${next.episode}`}
                aria-hidden="true"
              />
              <Icon name="play" size={16} /> Next episode
            </button>
            <button
              className="wx-btn"
              onClick={() => {
                watchedCredits.current = true
                setPostPlay(0)
                setCountdown(null)
              }}
            >
              Watch credits
            </button>
          </div>
        </div>
      )}

      {next && postPlay === 0 && (countdown !== null || offerNext) && (
        <div className="wx-next">
          {next.stillUrl && <img src={next.stillUrl} alt="" />}
          <div className="wx-next-body">
            <small>{countdown !== null ? `Next episode in ${countdown}s` : stillWatching ? 'Still watching?' : 'Up next'}</small>
            <div style={{ fontWeight: 700 }}>
              {epCode(next.season, next.episode)} {next.title}
            </div>
            <div className="wx-next-actions">
              <button className="wx-btn play small" onClick={() => setCountdown(0)}>
                <Icon name="play" size={16} /> Play now
              </button>
              <button
                className="wx-btn small"
                onClick={() => {
                  setCountdown(null)
                  setOfferNext(false)
                }}
              >
                {countdown !== null ? 'Cancel' : 'Hide'}
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  )
}

// Get it ready: on a release's first day the versions found often aren't in
// Premiumize's cloud yet. This sends the best one there, shows how far it's
// got, and plays it the moment it's ready (the phone is told too).
function GetItReady({ kind, tmdbId, season, episode, onReady }: { kind: WatchKind; tmdbId: number; season: number; episode: number; onReady: () => void }) {
  const [st, setSt] = useState<PrepareStatus | null>(null)
  const [busy, setBusy] = useState(false)
  const ready = useRef(onReady)
  useEffect(() => {
    ready.current = onReady
  }, [onReady])
  // One already on its way (asked before, or by the server on release day).
  useEffect(() => {
    let live = true
    api
      .prepareStatus(kind, tmdbId, season, episode)
      .then((s) => live && s.state !== 'none' && setSt(s))
      .catch(() => undefined)
    return () => {
      live = false
    }
  }, [kind, tmdbId, season, episode])
  useEffect(() => {
    if (st?.state === 'ready') {
      ready.current()
      return
    }
    if (st?.state !== 'preparing') return
    const t = window.setTimeout(() => {
      api
        .prepareStatus(kind, tmdbId, season, episode)
        .then(setSt)
        .catch(() => undefined)
    }, 4000)
    return () => window.clearTimeout(t)
  }, [st, kind, tmdbId, season, episode])
  const start = () => {
    setBusy(true)
    api
      .prepareTitle(kind, tmdbId, season, episode)
      .then(setSt)
      .catch((e) => setSt({ state: 'failed', message: e instanceof Error ? e.message : String(e) }))
      .finally(() => setBusy(false))
  }
  if (st?.state === 'preparing') {
    const pct = Math.round((st.progress ?? 0) * 100)
    return (
      <div className="wx-ready-box" role="status">
        <b>Getting it ready… {pct > 0 ? `${pct}%` : ''}</b>
        <span className="wx-ready-bar">
          <i style={{ width: `${Math.max(4, pct)}%` }} />
        </span>
        <small>Premiumize is fetching it. It plays here as soon as it's ready, and your phone hears too, so you can leave this page.</small>
      </div>
    )
  }
  return (
    <div className="wx-ready-box">
      {st?.message && st.state !== 'none' && <small className="wx-error">{st.message}</small>}
      {st?.state === 'none' && st.message && <small>{st.message}</small>}
      <button className="wx-btn play" onClick={start} disabled={busy} autoFocus={tvRemote()}>
        <Icon name="download" size={16} /> {busy ? 'Sending it…' : 'Get it ready'}
      </button>
      <small>For new releases: Premiumize fetches it, usually in a few minutes.</small>
    </div>
  )
}
