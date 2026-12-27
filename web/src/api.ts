// Thin typed wrapper around the REST API in internal/api. Session auth is
// a plain HTTP-only cookie, so every call just needs
// credentials: 'include' — no token to manage client-side.

import { noteBusy, noteFine, startRead } from './busyState'
import { outsideService, slowServiceMessage } from './outsideService'
import { releaseSignal, signalFor } from './requestSignal'
import { readSnapshots } from './watch/homeStream'
import type { Diagnostics } from './supportReport'
import type { ProblemCounts, ProblemList } from './problemsView'
import type { Crash, CrashList } from './crashReport'

const BASE = '/api'

export class ApiError extends Error {
  status: number
  // True when Cue said it is busy, or did not answer in time. The page
  // can then tell the person it is slow instead of showing an error.
  busy: boolean
  constructor(status: number, message: string, busy = false) {
    super(message)
    this.status = status
    this.busy = busy
  }
}

// A read that gets no answer at all in this long is given up on.
const READ_TIMEOUT_MS = 30_000
const SLOW_MESSAGE = 'Cue is slow to answer right now. Try again in a moment.'
const NO_ANSWER_MESSAGE = 'Could not reach Cue. Check that it is running, then try again.'

// The Watch profile this device is on: its token goes with every request
// (the X-Cue-Profile header), per browser.
const PROFILE_KEY = 'cue-profile'

export function profileToken(): string {
  try {
    return localStorage.getItem(PROFILE_KEY) ?? ''
  } catch {
    return ''
  }
}

export function setProfileToken(token: string) {
  try {
    if (token) localStorage.setItem(PROFILE_KEY, token)
    else localStorage.removeItem(PROFILE_KEY)
  } catch {
    // private window: the profile is asked for again next time
  }
}

function requestHeaders(json: boolean): Record<string, string> | undefined {
  const h: Record<string, string> = {}
  if (json) h['Content-Type'] = 'application/json'
  const tok = profileToken()
  if (tok) h['X-Cue-Profile'] = tok
  return Object.keys(h).length ? h : undefined
}

async function request<T>(path: string, init?: RequestInit, onSnapshot?: (value: T) => void): Promise<T> {
  const isRead = !init?.method || init.method === 'GET'
  // A read that waits on TMDB, Open Library, an indexer and the like says
  // nothing about Cue being busy.
  const service = isRead ? outsideService(path) : ''
  const endRead = isRead && !service ? startRead() : undefined
  let res: Response
  let text: string
  const signal = signalFor(init?.signal, isRead ? READ_TIMEOUT_MS : undefined)
  try {
    res = await fetch(BASE + path, {
      credentials: 'include',
      cache: 'no-store',
      ...init,
      headers: requestHeaders(!!init?.body),
      signal,
    })
    if (onSnapshot && res.ok && res.headers.get('Content-Type')?.startsWith('application/x-ndjson')) {
      const value = await readSnapshots(res, onSnapshot)
      noteFine()
      return value
    }
    text = await res.text()
  } catch (e) {
    // The page cancelled this call itself (for example a search that was replaced): that says nothing about the server.
    if (init?.signal?.aborted) throw e
    if (e instanceof SyntaxError) throw new ApiError(0, 'The server sent an unexpected reply.')
    if (e instanceof DOMException && (e.name === 'TimeoutError' || e.name === 'AbortError')) {
      if (service) throw new ApiError(0, slowServiceMessage(service))
      noteBusy()
      throw new ApiError(0, SLOW_MESSAGE, true)
    }
    // fetch reports "the server could not be reached" as a bare TypeError ("Failed to fetch").
    if (e instanceof TypeError) throw new ApiError(0, NO_ANSWER_MESSAGE)
    throw e
  } finally {
    releaseSignal(signal)
    endRead?.()
  }
  let data: { error?: string; busy?: boolean } | null = null
  try {
    data = text ? JSON.parse(text) : null
  } catch {
    // Not JSON (for example a plain "404 page not found"): report the status instead of a parser error.
    if (res.ok) throw new ApiError(res.status, 'The server sent an unexpected reply.')
    throw new ApiError(res.status, res.status === 404 ? 'This is not available in this version yet.' : `Something went wrong on the server (error ${res.status}).`)
  }
  if (res.status === 503 && data?.busy) {
    noteBusy()
    throw new ApiError(503, data.error ?? SLOW_MESSAGE, true)
  }
  if (!res.ok) {
    throw new ApiError(res.status, data?.error ?? `Something went wrong on the server (error ${res.status}).`)
  }
  noteFine()
  return data as T
}

const get = <T>(path: string) => request<T>(path)
const post = <T>(path: string, body?: unknown) =>
  request<T>(path, { method: 'POST', body: body !== undefined ? JSON.stringify(body) : undefined })
const put = <T>(path: string, body?: unknown) =>
  request<T>(path, { method: 'PUT', body: body !== undefined ? JSON.stringify(body) : undefined })
const del = <T>(path: string) => request<T>(path, { method: 'DELETE' })

// Streaming only (Watch is the app) and the playback quality cap.
export interface StreamingSettings {
  streamingOnly: boolean
  maxResolution: '' | '1080' | '720'
  englishOnly: boolean // play English versions only
}

// Live TV: an IPTV provider's channels and guide.
export interface LiveProgramme {
  title: string
  desc?: string
  start: string
  stop: string
}
export interface LiveChannel {
  id: string
  num: number
  name: string
  category: string
  logo?: string
  favorite: boolean
  hidden?: boolean // this profile hid it: it waits under Hidden
  favPos?: number // its place in the profile's Favourites, from 1
  catchupDays?: number // days back the provider keeps it (catch-up)
  now?: LiveProgramme
  next?: LiveProgramme
  // From Cue's own channel catalog: the plain name ("ESPN" for "US ★ ESPN
  // FHD"), country, topic; a copy of another channel (HD/FHD, a backup) says
  // which; a heading in the provider's list ("##### UK #####") is a divider.
  clean?: string
  country?: string
  topic?: string
  copyOf?: string
  spares?: number
  divider?: boolean
  raw?: string // the provider's own name
  rank?: number // 0 the big networks, 1 the rest, then events, 24/7 loops, adult: the default order
  language?: string // "English", "Spanish"…
  renamed?: boolean // this profile gave it its name (raw is the provider's)
}
// A profile's own channel list, in its own order.
export interface LiveList {
  id: number
  name: string
  items: string[]
}
// Live TV's front: a show or a channel on now.
export interface LiveHit {
  channel: LiveChannel
  show?: LiveProgramme
  onNow: boolean
}
// Extra TV guides (Settings > Live TV).
export interface GuideSetup {
  sources: string[]
  status?: { url: string; channels: number; matched: number; problem?: string }[]
  matches: Record<string, string>
  loading: boolean
}
export interface PrepareStatus {
  state: 'none' | 'preparing' | 'ready' | 'failed'
  progress?: number // 0 to 1
  message?: string
  release?: string
}
export interface WatchSearchAnswer {
  query: string
  understood?: string // how it was read: "Comedy movies from the 1990s"
  didYouMean?: string // the spelling that found something
  sections: { key: 'titles' | 'intent' | 'person' | 'topic' | 'related' | 'recommended'; title: string; items: WatchCard[]; person?: { id: number; name: string; photo?: string } }[]
}
export interface LiveChannels {
  configured: boolean
  countries?: { code: string; name: string; count: number }[]
  homeCountry?: string
  channelCount?: number // one of each channel
  copies?: number // HD/FHD/backup copies folded into their channel (its backups when it won't play)
  topics?: { key: string; name: string }[]
  languages?: { name: string; count: number }[]
  lists?: LiveList[]
  categories?: { id: string; name: string }[]
  channels?: LiveChannel[]
  guideReady?: boolean
  guideLoading?: boolean
}
export interface LiveGuide {
  from: string
  to: string
  programmes: Record<string, LiveProgramme[]>
  guideReady: boolean
  guideLoading: boolean
}
// Sports (Live TV): a team, a game from ESPN, and what /live/sports answers.
export interface SportsTeam {
  id: string
  name: string
  short?: string
  abbr?: string
  logo?: string
  color?: string
  score?: string
  record?: string
  winner?: boolean
}
export interface FavoriteTeam {
  league: string
  id: string
  name: string
  logo?: string
}
export interface SportsGame {
  id: string
  league: string
  leagueName: string
  start: string
  state: 'pre' | 'in' | 'post'
  detail: string
  home: SportsTeam
  away: SportsTeam
  networks?: string[]
  note?: string
  venue?: string
  postseason?: boolean
  title: string
  channel?: LiveChannel
  more?: LiveChannel[] // other channels showing it
  streaming?: string
  favorite?: boolean
  onNow: boolean
}
export type GuideGame = LiveHit & { league?: string; kicker?: string; matchup?: string }
export type SportsAnswer =
  | { source: 'espn'; now: SportsGame[]; soon: SportsGame[]; big?: SportsGame; teams?: FavoriteTeam[] }
  | { source?: 'guide'; now: GuideGame[]; soon: GuideGame[]; big?: GuideGame; note?: string }
export interface LiveHit {
  channel: LiveChannel
  show?: LiveProgramme // empty for a channel found by its name
  onNow: boolean
}
export interface LiveReminder {
  channelId: string
  start: string
  stop: string
  title: string
  channel?: string
  logo?: string
  switch?: boolean // at the start, change to the channel by itself
}
export interface LivePlay {
  id: string
  num: number
  name: string
  url: string // through Cue, for browsers
  direct?: string // the provider's own, for the TV app
  logo?: string
  catchup?: boolean // a past show from the provider's recordings
  // Where it plays, in the order to try: "hls" (a playlist) or "ts" (one
  // MPEG-TS stream).
  alts?: { kind: 'hls' | 'ts'; url: string }[]
  directAlts?: string[] // the TV app's others to try
  // Pausing and going back: where to ask for the server's copy of the
  // channel (it keeps the last half hour or so). Absent when it's off.
  timeshift?: string
}
export interface IPTVSettings {
  set: boolean
  server?: string
  username?: string
  expires?: string
  channels?: number
  guideChannels?: number
  guideProblem?: string
  timeshift?: { minutes: number; available: boolean; running: number }
}

// Watch profiles: a profile per person in the household.
export interface WatchProfile {
  id: number
  name: string
  avatar: string // a color name
  hasPin: boolean
  main: boolean // the owner's: the only one that can change settings
  theme?: WatchTheme
  maxRating?: string // a kids' profile's age limit: G, PG, PG-13 or R
}
// How a profile wants versions picked when it presses Play.
export interface StreamPrefs {
  quality: '4k' | '1080p' | '720p'
  size: 'smart' | '10' | '20' | '30' | '50' | 'any' // GB for a two-hour film
  remux: 'avoid' | 'allow'
  hdr: 'prefer' | 'any'
  dolbyVision: 'prefer' | 'allow' | 'avoid'
  efficient: boolean // prefer HEVC and AV1
  lightSound: boolean // prefer Dolby Digital Plus / Atmos over TrueHD and DTS-HD
  readyOnly?: 'on' | 'off' // rows show only titles found to play (kept ready ahead of time)
  services?: string[] // My services: "netflix", "disney"… (Watch on, and not fetched ahead)
  pickVersion?: 'auto' | 'list' // list: Play shows every version found to pick from
}
// A profile's colors in Watch.
export interface WatchTheme {
  accent: string // "#rrggbb"
  glow: 'off' | 'soft' | 'strong'
  background: 'graphite' | 'midnight' | 'black' | 'slate' | 'tinted'
}
export interface WatchProfiles {
  profiles: WatchProfile[]
  active?: number // the profile this device is on
  avatars: string[]
  icons?: string[] // pictures a profile can wear on its color (avatar "teal/fox")
  max: number
  liveTV?: boolean // an IPTV provider is set up: Watch shows Live TV
}

// Watch: the streaming side (browse anything, play from Premiumize).
export type WatchKind = 'movie' | 'tv'
// ---- Watch parties (party.tsx) ----
export interface PartyMember {
  profile: number
  name: string
  avatar: string
  host: boolean
  waiting?: boolean // their player is loading: the party waits for them
}
export interface PartyTitle {
  kind: 'movie' | 'tv'
  tmdbId: number
  season?: number
  episode?: number
  title: string
  option?: number
}
export interface PartyState {
  code: string
  title: PartyTitle
  playing: boolean
  pos: number
  by?: string
  members: PartyMember[]
  held?: boolean // playing, but waiting while someone's player loads
}
// A household TV with Cue open (Send to TV), and what it's showing.
export interface Screen {
  id: string
  name: string
  profile?: string
  online: boolean
  now: { kind?: WatchKind; tmdbId?: number; season?: number; episode?: number; title?: string; pos?: number; duration?: number; playing: boolean; at?: number }
}
export type RemoteAction = 'play' | 'pause' | 'back' | 'forward' | 'seek' | 'stop'

export interface PartyMsg {
  id: number
  kind: 'chat' | 'event' | 'reaction'
  name?: string
  avatar?: string
  text: string
  at: number
}
export interface PartyNow {
  code: string
  title: PartyTitle
  host?: PartyMember
  members: number
  faces: PartyMember[]
  playing: boolean
}

export interface WatchCard {
  kind: WatchKind
  tmdbId: number
  title: string
  year?: number
  overview?: string
  posterUrl?: string
  backdropUrl?: string
  rating?: number // TMDB's score out of 10
  progress?: number // 0 to 1, on Continue Watching
  season?: number
  episode?: number
  episodeTitle?: string
  new?: boolean // the episode came out in the last two weeks
  logoUrl?: string // logo artwork: on the Home banner and title pages ("" when none)
  quiet?: boolean // horror, anime or adult: kept off the banner, previews and screensaver
  soon?: boolean // a film not released anywhere yet (it's on Coming soon)
  notReady?: boolean // checked, and no version of it plays yet (rows leave these out)
  inTheaters?: boolean // showing in theaters only: it plays, usually as a camera recording
  outDate?: string // on Coming soon: the day it streams, when known
  reminding?: boolean // this profile asked to be told when it's out
  outNow?: boolean // on "Out now": a title this profile asked about came out
  recap?: string // Continue Watching, away a while: what happened last time
  top10?: boolean // in a Top 10 today (the server marks it): the TOP 10 badge
  finishNudge?: string // Continue Watching: a film Cue reminded you to finish, and what's left ("40 min left")
  part?: number // in a film series' films: its place in the series
  watched?: boolean // in a film series' films: this profile has seen it
}
// The trailer feed (GET /api/watch/trailers): mixes to flip through, each
// title with its official YouTube trailer.
export interface TrailerMix {
  key: string
  title: string
  from: string
  to: string
}
export interface TrailerItem extends WatchCard {
  trailer?: string
  clip?: string
  pending?: boolean
  inList?: boolean
}

// A saved Library view: films or shows of a genre (0: all), sorted, films
// maybe under 90 minutes. A collection with one fills itself.
export interface CollectionView {
  kind: WatchKind
  genre: number
  sort?: string
  short?: boolean
}
// One of a profile's own collections (picked titles, or a saved view).
export interface WatchCollection {
  id: number
  name: string
  view?: CollectionView
  onHome: boolean
  pinned: boolean
  count: number
  posters: string[]
  has?: boolean // asked about a title: it's in this one
  items?: WatchCard[] // on one collection's own answer
}
// What brings a title's artwork alive: its logo, the main colour of its
// picture ("r, g, b") and a YouTube trailer id.
export interface WatchExtras {
  logo: string
  colour: string
  trailer?: string
}
// A profile's year in Cue (GET /watch/year).
export interface WatchYearShow {
  kind: WatchKind
  tmdbId: number
  title: string
  hours: number
  episodes?: number
  backdropUrl?: string
}
export interface WatchYear {
  year: number
  hours: number
  titles: number
  shows: number
  movies: number
  episodes: number
  days: number
  top: (WatchYearShow & { episodes: number })[]
  topMovie?: WatchYearShow
  busiestDay?: string
  busiestDayHours?: number
  busiestMonth?: string
  first?: string
}
export interface WatchRow {
  key: string
  title: string
  items: WatchCard[]
}
export interface WatchHome {
  partial?: boolean // early rows while the full catalog is loading
  hero?: WatchCard
  rows: WatchRow[]
  top10?: TopList[] // what's most watched on each streaming service now
}
// Someone in a title's cast (GET /watch/person/{id} for their page).
export interface WatchPerson {
  id: number
  name: string
  character?: string
  photo?: string
}
export interface WatchPersonPage extends WatchPerson {
  biography?: string
  born?: string
  died?: string
  birthplace?: string
  knownFor?: string
  credits: WatchCard[] // what else they're in (role in episodeTitle), most popular first
  roles: WatchCard[] // everything, newest first, what's not out yet (soon) on top
  // What they won and were nominated for, from Wikidata.
  awards?: { summary?: string; wins: WatchAward[]; nominations: WatchAward[] }
}
export interface WatchAward {
  name: string
  year?: number
  work?: string
  won: boolean
  major?: string // "Oscar", "Golden Globe", "Emmy", "BAFTA", "SAG Award"
}
// A streaming service's top 10 right now.
// Browse's front page: the streaming services, the collections in season
// and the film series.
export interface BrowseHome {
  services: { key: string; name: string; logo?: string }[]
  collections: { key: string; title: string; blurb: string }[]
  franchises: { id: number; name: string; poster?: string }[]
}

export interface TopList {
  key: string // netflix, prime, appletv, disney, hulu, max, peacock, paramount
  name: string
  logo?: string // the service's logo
  items: WatchCard[]
  movies?: WatchCard[]
  shows?: WatchCard[]
}
// An episode of a show you follow coming out soon (Coming soon, This week).
export interface WeekEpisode extends WatchCard {
  airDate: string // YYYY-MM-DD
}
// Report a problem: what someone said was wrong with a title, and the
// owner's answer.
export type ReportProblem = 'sound' | 'subtitles' | 'picture' | 'wrong' | 'buffering' | 'other'
export interface WatchReport {
  id: number
  who: string
  avatar: string
  kind: WatchKind
  tmdbId: number
  season?: number
  episode?: number
  title: string
  release?: string
  problem: ReportProblem
  note?: string
  status: 'open' | 'fixed' | 'wontfix'
  reply?: string
  createdAt: string
  updatedAt: string
}
export interface WatchRatings {
  imdb?: string
  imdbVotes?: string
  rottenTomatoes?: string
  metacritic?: string
}
export interface WatchTitle extends WatchCard {
  tagline?: string
  runtime?: number // minutes
  genres: string[]
  certification?: string
  cast: string[]
  people?: WatchPerson[] // the cast with photos, each opening their page
  directors?: string[]
  networks?: string[]
  seasons?: { number: number; name: string; episodes: number }[]
  imdbId?: string
  ratings: WatchRatings
  inList: boolean
  resumeSeason?: number
  resumeEpisode?: number
  resumePosition?: number // seconds
  more: WatchCard[]
  // Not out to stream yet: when it's coming ("In theaters now · streaming
  // March 4th"), instead of Play; outDate is the day it streams.
  notOut?: string
  outDate?: string
  // In theaters now (it still plays): "In theaters now · streaming March 4th".
  theaterNote?: string
  thumb?: 'up' | 'down' // this profile's thumb on it
  reminding?: boolean // this profile asked to be told when it's out
  // A show's next episode announced and not out yet ("S3:E4 · Coming Friday").
  nextEpisode?: WatchEpisode
  // The film series it's part of: its films in order, and the next one out.
  // The film series it's in: "Part 2 of 5 · 3 watched" (label), and the film
  // to watch next in it with its button's words ("Continue with Part 3").
  collection?: {
    id: number
    name: string
    parts: WatchCard[]
    next?: WatchCard
    part?: number
    count?: number
    watched: number
    label?: string
    continue?: WatchCard
    continueLabel?: string
  }
}
export interface WatchEpisode {
  season: number
  episode: number
  title: string
  overview?: string
  airDate?: string
  runtime?: number
  stillUrl?: string
  rating?: number
  aired: boolean
  progress?: number
  finished?: boolean
  coming?: string // not out yet: "Coming Friday", "Coming Jan 9", "Coming soon"
  notify?: boolean // this profile asked to be told when it can be watched
}

// One-click play: the best release Premiumize can stream at once.
export interface WatchProvider {
  name: string
  logo?: string
  url: string
  key?: string // Cue's name for the service ("netflix")
  mine?: boolean // one this profile has (My services), or a free one
}

// Where else a title streams (TMDB's list, from JustWatch).
export interface WatchProviders {
  free: WatchProvider[]
  subscription: WatchProvider[]
}

// userRegion is the country from the browser's language ("en-GB" -> "GB").
function userRegion(): string {
  const m = /-([A-Za-z]{2})\b/.exec(navigator.language ?? '')
  return m ? m[1].toUpperCase() : 'US'
}

// Where a video's intro, recap and credits are, in seconds (TheIntroDB, or
// learned from what the household skips).
export interface WatchSkips {
  intro?: { start: number; end: number }
  recap?: { start: number; end: number }
  creditsStart?: number
  creditsFromEnd?: number // credits start this long before the end
  source?: string
}

// A Live TV show Cue records (or recorded) on the server.
export interface LiveRecording {
  id: number
  channelId: string
  channel: string
  title: string
  start: string
  stop: string
  status: 'scheduled' | 'recording' | 'done' | 'failed' | 'skipped'
  size: number
  problem?: string
  logo?: string
  padBefore?: number // seconds it starts early
  padAfter?: number // seconds it runs on late
  ruleId?: number // the repeat it came from
  clash?: string // why it may not record (overlaps too many others)
}

// A repeat: a show every time it airs, or a channel's time slot on the days
// picked (days: bit 0 Sunday ... bit 6 Saturday).
export interface RecordingRule {
  id: number
  kind: 'show' | 'slot'
  title: string
  channelId: string
  channel: string
  anyChannel: boolean
  days: number
  time?: string // slot: HH:MM
  minutes?: number
  tz?: string
  padBefore: number
  padAfter: number
  next?: string
  coming: number
}

export interface LivePlanner {
  recordings: LiveRecording[]
  reminders: LiveReminder[]
  repeats: RecordingRule[]
  connections: number // channels the provider plays at once
  canRecord: boolean
}

// safari says the browser is Safari (or any iPhone or iPad browser, all
// Safari underneath), which needs a converted video as HLS.
export function safari(): boolean {
  const ua = navigator.userAgent
  const ios = /iPhone|iPad|iPod/.test(ua) || (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1)
  return ios || (/Safari\//.test(ua) && !/Chrome|Chromium|CriOS|Android|Edg|Firefox|FxiOS/.test(ua))
}

// browserCantOpen says, from a version's file name, that this browser
// surely can't play it as it is (so Cue converts it straight away instead of
// trying it first): AVI, WMV and the like anywhere; MKV in Safari; HEVC and
// AV1 pictures outside Safari (which plays HEVC).
export function browserCantOpen(fileName: string, release = ''): boolean {
  const ext = /\.([a-z0-9]{2,4})$/i.exec(fileName)?.[1]?.toLowerCase() ?? ''
  if (['avi', 'wmv', 'flv', 'mpg', 'mpeg', 'ts', 'm2ts', 'vob', 'divx', 'xvid'].includes(ext)) return true
  const name = `${fileName} ${release}`
  if (/(^|[^a-z0-9])av1([^a-z0-9]|$)/i.test(name)) return true
  if (safari()) return ext === 'mkv'
  return /(^|[^a-z0-9])(x\.?265|h\.?265|hevc|10-?bit)([^a-z0-9]|$)/i.test(name)
}

export interface PlayAnswer {
  title: string
  url: string // the original file
  streamUrl?: string // Premiumize's converted MP4, when it has one
  fileName: string
  sizeBytes: number
  release: string
  quality: string
  option: number // 1 = the best
  options: number
  source?: string // the stream add-on it came from, like "Comet"
  youtube?: string // a YouTube video's id: it plays in YouTube's own player
  convert?: string // a token for /api/play/convert: the file converted for a browser as it plays
  thumbs?: string // a token for /api/thumb: frames for the time bar
}

// One version in the version list (GET /api/play/versions/...), in Play's
// order: option 1 is what Play picks by itself. Play it with pick=id.
export interface VersionRow {
  option: number
  id: string
  release: string
  sizeBytes?: number
  source: string // the add-on ("Comet"), "Cue", the Internet Archive or YouTube
  resolution?: string // "4K", "1080p"…
  hdr?: string // "Dolby Vision", "HDR10+", "HDR"
  audio?: string // "DD+ Atmos 5.1", "TrueHD 7.1"…
  video?: string // "HEVC", "AV1", "H.264"
  kind?: string // "WEB-DL", "BluRay", "Remux"…
  edition?: string
  languages?: string[]
  youtube?: boolean
}
export interface VersionList {
  title: string
  versions: VersionRow[]
}

// A Stremio add-on Play asks for streams (Comet, Torrentio...). The full
// link holds the debrid key, so only its host comes back.
export interface StreamAddon {
  index: number
  name: string
  host: string
}

// Premiumize.me, the cloud downloader (Settings > Downloading > Premiumize).
export type PremiumizeUseFor = 'torrents' | 'usenet' | 'both'
export interface PremiumizeState {
  set: boolean
  useFor: PremiumizeUseFor
  customerId?: string
  premiumUntil?: number // Unix seconds
  limitUsed?: number // share of the fair-use limit used, 0 to 1
  error?: string // the saved key no longer works, or Premiumize couldn't be reached
}

// One removal in the recycle bin (Activity > Recycle bin).
export interface TrashItem {
  // movies, tv or music, with -2, -3 for extra library folders
  kind: string
  id: string
  label: string
  deletedAt: string
  expiresAt?: string
  size: number
  files: number
  paths: string[]
}

export interface SavedBackups {
  auto: boolean
  keep: number
  folder: string
  items: { name: string; size: number; createdAt: string }[]
}

// A video file in the downloads folder that can be imported by hand.
export interface ManualFile {
  path: string
  size: number
  modified: string
  title?: string
  year?: number
  season?: number
  episode?: number
  quality?: string
}

export interface LibraryStats {
  movies: number
  moviesHave: number
  shows: number
  episodes: number
  episodesHave: number
  albums: number
  albumsHave: number
  movieBytes: number
  episodeBytes: number
  quality: { label: string; count: number; bytes?: number }[]
  months: { month: string; completed: number; failed: number; bytes: number }[]
  usenetShare: number
  historyKeptDays: number
  watched?: WatchStats // only while reading what's been watched is on
}

export interface WatchedStatTitle {
  kind: 'movie' | 'series'
  id: number
  tmdbId?: number
  title: string
  plays: number
  episodes?: number
  lastPlayed?: string
}

export interface WatchStats {
  lastSync?: string
  moviesWatched: number
  moviesUnwatched: number
  episodesWatched: number
  episodesUnwatched: number
  unwatchedBytes: number
  plays: number
  top: WatchedStatTitle[]
  recent: WatchedStatTitle[]
}

export interface RenameItem {
  kind: 'movie' | 'episode'
  id: number
  title: string
  from: string
  to: string
}

export interface TrashList {
  days: number
  items: TrashItem[]
}

export interface OnboardingStatus {
  firstRunNeeded: boolean
  // True when the visitor is not on the home network, so creating the first
  // account needs the one-time setup code from the Cue log.
  setupCodeRequired?: boolean
  // Cue is a family streaming app: a first run only creates the account.
  streamingOnly?: boolean
}

export type Role = 'admin' | 'member'

// How release names number a show's episodes.
export type SeriesType = 'standard' | 'anime' | 'daily'

// What a basic account may do (Settings > Accounts). Administrators may do everything.
export interface Permissions {
  addDirect: boolean // add titles straight away; off = ask an administrator
  movies: boolean
  tv: boolean
  music: boolean
  books: boolean
  releases: boolean // search indexers and pick releases
  manage: boolean // search now, monitoring, tags, following
  retry: boolean
  subtitles: boolean
  play: boolean // play, preview, read and listen
}
export type Permission = keyof Permissions

export const DEFAULT_PERMISSIONS: Permissions = { addDirect: true, movies: true, tv: true, music: true, books: true, releases: true, manage: true, retry: true, subtitles: true, play: true }

export interface User {
  id: number
  username: string
  isAdmin?: boolean
  role?: Role
  name?: string
  email?: string
  permissions?: Permissions
}

// can reports whether the signed-in account may do something. Administrators
// may do everything; an older server that sends no permissions allows all.
export function can(u: User | null | undefined, p: Permission): boolean {
  if (!u) return false
  if (isAdmin(u)) return true
  return u.permissions ? u.permissions[p] !== false : true
}

// True for administrators. Older servers sent only isAdmin, and a missing
// role is treated as admin so nothing disappears for a single-account setup.
export function isAdmin(u: User | null | undefined): boolean {
  if (!u) return false
  if (u.role) return u.role === 'admin'
  return u.isAdmin !== false
}

// An account as the administrator's account list shows it.
export interface Account {
  id: number
  username: string
  name: string
  email: string
  role: Role
  isAdmin: boolean
  createdAt: string
  lastLoginAt: string | null
  permissions?: Permissions
}

export interface NewAccount {
  username: string
  password: string
  name?: string
  email?: string
  role: Role
  permissions?: Permissions
}

export interface AccountChanges {
  name?: string
  email?: string
  role?: Role
  password?: string
  permissions?: Permissions
}

// What an add answers for an account that has to ask (Settings > Accounts).
export interface Requested {
  requested: true
  message: string
}
export function isRequested(x: unknown): x is Requested {
  return typeof x === 'object' && x !== null && (x as { requested?: unknown }).requested === true
}

// A title a basic account asked for (Activity > Requests).
export interface TitleRequest {
  id: number
  kind: 'movie' | 'tv' | 'music' | 'book'
  title: string
  year?: number
  poster?: string
  requestedBy?: number
  requester?: string
  status: 'pending' | 'approved' | 'declined'
  note?: string
  createdAt: string
  decidedAt?: string
}

// The name to greet someone by: their name, or their username when no name is set.
export function displayName(u: User | null | undefined): string {
  if (!u) return ''
  return (u.name ?? '').trim() || u.username
}

export interface APIKey {
  id: number
  name: string
  createdAt: string
  revokedAt?: string
  key?: string // only ever present in the response right after creation
}

// One line of the log a test message leaves.
export interface NotifyTestStep {
  time: string
  text: string
  ok: boolean
}

// The tokens a custom file name can use and the ready-made formats to start
// from (GET /api/settings/naming-tokens).
export interface NamingTokens {
  tokens: { token: string; kind: 'movie' | 'tv' | 'both'; group: string }[]
  schemes: { id: string; name: string; movie: string; episode: string }[]
}

export interface Settings {
  moviesPath: string
  tvPath?: string
  downloadsPath: string
  namingPreset: string
  movieNameFormat: string
  episodeNameFormat?: string
  hasTmdbApiKey: boolean
  traktClientId?: string
  anthropicApiKey?: string // Ask Cue's Claude key (write-only)
  hasAnthropicApiKey?: boolean
  askModel?: 'haiku' | 'sonnet' | 'opus' // Ask Cue's model: Sonnet (the default), Haiku (cheapest) or Opus (smartest)
  hideAdult?: boolean // adult Live TV channels and adult releases left out (on unless switched off)
  hasTraktClientId: boolean
  onboardingDone: boolean
  torrentListenPort?: string
  torrentSeedRatioLimit?: string
  torrentSeedTimeLimitH?: string
  automationEnabled?: boolean
  defaultProfileId?: number
  defaultSources?: SourcePref
  qualityLanguage?: string
  hasOpenSubtitlesApiKey?: boolean
  hasOpenSubtitlesAccount?: boolean
  openSubtitlesAccountName?: string
  tmdbKeyBuiltIn?: boolean
  tmdbUsingOwnKey?: boolean
  openSubtitlesUsingOwnKey?: boolean
  traktUsingOwnKey?: boolean
  openSubtitlesKeyBuiltIn?: boolean
  traktClientIdBuiltIn?: boolean
  subtitleLanguages?: string[]
  subtitleAutoDownload?: boolean
  subtitleUpgrade?: boolean // later swap a subtitle for one made for the exact file (with automatic downloading)
  // The master switch for subtitles; off until switched on.
  subtitlesEnabled?: boolean
  illegalCharMode?: string
  illegalCharReplacement?: string
  requireVpnForTorrents?: boolean
  importConflictPolicy?: string
  torrentEnabled?: boolean
  flareSolverrUrl?: string
  // True in the "full" image, where the Cloudflare helper is built in.
  flareSolverrBundled?: boolean
  cleanupAuto?: boolean
  historyRetentionDays?: number
  trashDays?: number
  backupAuto?: boolean
  backupKeep?: number
  speedLimitMB?: number
  speedLimitHours?: string
  downloadHours?: string // when new downloads may start, "1-7"; "" = any time
  minFreeGB?: number
  notifyQuietHours?: string
  // How often, in minutes, the connection watch checks your providers and indexers; 0 is off.
  monitorIntervalMinutes?: number
  publicUrl?: string // the address Cue is opened at; links in notification messages use it
  huntIntervalHours?: number // hours between searches for missing items and better versions, 1 to 168
  releaseCheckMinutes?: number // minutes between checks of each indexer's newest releases, 5 to 1440
  downloadsAtOnce?: number // how many downloads run at the same time, 1 to 5 (the rest wait in line)
  legalAcknowledgedAt?: string
  musicEnabled?: boolean
  musicPath?: string
  musicDefaultProfileId?: number
  // Ebooks and audiobooks folders. Those modules are not built yet, so the
  // folders are only remembered (and shown greyed in Settings).
  ebooksPath?: string
  audiobooksPath?: string
  // What the container itself maps (MOVIES_DIR, TV_DIR, DOWNLOADS_DIR, MUSIC_DIR,
  // EBOOKS_DIR, AUDIOBOOKS_DIR). Read-only; the folder boxes start from these.
  containerFolders?: {
    movies: string
    tv: string
    downloads: string
    music: string
    ebooks: string
    audiobooks: string
  }
}

export interface IndexerConfig {
  id: number
  name: string
  definitionId: string
  baseUrl: string
  protocol: 'usenet' | 'torrent'
  enabled: boolean
  kind?: 'torznab' | 'newznab' | 'cardigann'
  lastTestError?: string
  lastTestAt?: string
  // 1 preferred, 2 normal, 3 last resort
  priority?: number
}

export interface IndexerDefinitionSetting {
  name: string
  label?: string
  type: string
  default?: string | boolean | number | null
  options?: { value: string; label: string }[]
}

export interface IndexerDefinition {
  id: string
  name: string
  description?: string
  type: 'public' | 'semi-private' | 'private' | string
  language?: string
  protocol: 'torrent' | 'usenet'
  links?: string[]
  settings?: IndexerDefinitionSetting[]
  supported?: boolean
  problem?: string
}

export interface UsenetServer {
  id: number
  name: string
  host: string
  port: number
  useSsl: boolean
  username?: string
  hasPassword: boolean
  connections: number
  priority: number
  enabled: boolean
}

export interface UsenetServerInput {
  name: string
  host: string
  port: number
  useSsl: boolean
  username?: string
  password?: string
  connections: number
  priority: number
  enabled: boolean
}

export interface DownloadsStatus {
  usenet: { servers: number; enabledServers: number; ready: boolean }
  torrent: {
    state?: 'disabled' | 'blocked' | 'ready'
    enabled?: boolean
    ready: boolean
    listenPort: number
    vpnRequired: boolean
    vpnConnected: boolean
    vpnState?: 'off' | 'connecting' | 'connected' | 'down'
    blockedByVpn: boolean
    // The engine only listens while a torrent is downloading or seeding.
    // incomingSeen is true once another peer has connected to us.
    listening?: boolean
    activePort?: number
    activeTorrents?: number
    incomingSeen?: boolean
    lastIncomingAt?: string
  }
}

export interface SearchResult {
  title: string
  indexerName: string
  protocol: 'usenet' | 'torrent'
  downloadUrl: string
  sizeBytes: number
  publishDate?: string
  resolution?: string
  source?: string
  codec?: string
  group?: string
  seeders?: number
  peers?: number
  season?: number
  episodes?: number[]
  blocklisted?: boolean
  rejections?: string[]
  // Which profile would take this release: the title's own, or one of its fallbacks.
  acceptedBy?: { profileId: number; profileName: string; fallback: boolean }
  // The audio languages the release names ("Italian + English", "Multi") and how
  // they suit the preferred language: ok, mixed (adds another language) or other
  // (clearly another language only, so automation skips it).
  language?: string
  languageFit?: 'ok' | 'mixed' | 'other'
}

export type MediaStatus = 'missing' | 'downloading' | 'downloaded'

export interface PreferredTerm {
  term: string
  score: number
}

export interface QualityProfileInput {
  name: string
  allowed: string[]
  cutoff: string
  upgradeAllowed: boolean
  mustContain: string[]
  mustNotContain: string[]
  preferred: PreferredTerm[]
  // Profiles to try, in order, when this one finds nothing acceptable.
  fallback?: number[]
  // The largest release accepted, in GB (0 = no limit).
  maxSizeGB?: number
}

export interface QualityProfile extends QualityProfileInput {
  id: number
  inUse: number
}

export type SourcePref = '' | 'usenet' | 'torrent' | 'both'

export interface TitleResult {
  kind: 'movie' | 'tv'
  tmdbId: number
  title: string
  year: number
  overview?: string
  posterUrl?: string
  inLibrary: boolean
  libraryId?: number
  status?: string
  genres?: string[]
  rating?: number
}

export interface AddMovieOptions {
  profileId?: number
  monitored?: boolean
  sources?: SourcePref
  searchNow?: boolean
  // Leave it alone once it is downloaded. The server treats a missing value as true.
  noUpgrade?: boolean
}

export interface AddSeriesOptions {
  profileId?: number
  monitor?: 'all' | 'future' | 'none'
  sources?: SourcePref
  searchNow?: boolean
  noUpgrade?: boolean
}

export interface Series {
  id: number
  tags?: string[]
  sources?: SourcePref
  profileId?: number
  tmdbId: number
  title: string
  year: number
  overview?: string
  posterUrl?: string
  monitored: boolean
  episodeCount: number
  downloadedCount: number
  genres?: string[]
  noUpgrade?: boolean // Cue does not look for better versions of what is there
  detailsState?: 'pending' | 'problem' // an import is still getting the details, or could not
  detailsNote?: string
  seriesType?: SeriesType // how releases number the episodes
}

export interface Episode {
  id: number
  season: number
  episode: number
  title?: string
  overview?: string
  airDate?: string
  status: MediaStatus
  quality?: string
  filePath?: string
  monitored: boolean
}

export interface SeriesDetail extends Series {
  episodes: Episode[]
}

export interface WantedItem {
  kind: 'movie' | 'episode'
  id: number
  movieId?: number
  tmdbId?: number
  seriesId?: number
  season?: number
  episode?: number
  title: string
  subtitle?: string
  date?: string
  quality?: string
  cutoff?: string
  profileName?: string
  lastSearch?: string
  lastSearchAt?: string
}

export interface Movie {
  id: number
  tags?: string[]
  sources?: SourcePref
  profileId?: number
  monitored?: boolean
  tmdbId: number
  title: string
  year: number
  overview?: string
  posterUrl?: string
  status: 'missing' | 'downloading' | 'downloaded'
  quality?: string
  filePath?: string
  genres?: string[]
  noUpgrade?: boolean // Cue does not look for better versions of what is there
  detailsState?: 'pending' | 'problem' // an import is still getting the details, or could not
  detailsNote?: string
}

export interface QueueItem {
  id: number
  movieId: number
  seriesId?: number
  albumId?: number // an album grab (music module)
  bookId?: number // a book grab (ebooks and audiobooks)
  bookFormat?: 'ebook' | 'audiobook'
  tmdbId?: number
  title: string
  subtitle?: string
  posterUrl?: string
  protocol: 'usenet' | 'torrent'
  addedAt?: string
  completedAt?: string
  releaseTitle: string
  sizeBytes: number
  status: 'queued' | 'downloading' | 'importing' | 'completed' | 'failed' | 'conflict' | 'paused' | 'stopped'
  progressPct: number
  error?: string
  destPath?: string
  interrupted?: boolean // paused, but not by a person: Cue was restarted while it downloaded
  pending?: 'pausing' | 'stopping' // still winding down
  keptFiles?: boolean // the partly downloaded files are still in the downloads folder
  queuePosition?: number // waiting in line: 1 is next
}

export interface BlocklistEntry {
  id: number
  releaseTitle: string
  protocol: string
  reason: string
  createdAt?: string
}

export interface ActivityEntry {
  id: number
  eventType: string
  message: string
  createdAt: string
  // The page of the title the line is about, when there is one.
  link?: string
}

export interface DiscoverMovie {
  tmdbId: number
  title: string
  year: number
  overview?: string
  posterUrl?: string
  genres?: string[]
  rating?: number
  voteCount?: number
  mediaType?: 'movie' | 'tv'
  releaseDate?: string // YYYY-MM-DD, release or first air date
}

// Moving from Radarr, Sonarr, Prowlarr and SABnzbd (read-only on their side).
export type ArrApp = 'radarr' | 'sonarr' | 'medusa' | 'sickchill' | 'prowlarr' | 'jackett' | 'nzbhydra' | 'sabnzbd' | 'nzbget' | 'overseerr' | 'ombi' | 'bazarr'
export interface ArrConnection {
  url: string
  apiKey?: string // every app but NZBGet
  username?: string // NZBGet
  password?: string // NZBGet
  torznab?: boolean // NZBHydra2: also add its torrent feed
}
export interface MigrateSummary {
  total: number
  add: number
  exists: number
  skip: number
}
export type MigrateAction = 'add' | 'exists' | 'skip'
export interface MigrateTitle {
  title: string
  year?: number
  tmdbId?: number
  tvdbId?: number
  monitored: boolean
  arrPath: string
  path: string
  folderFound: boolean
  inLibraryFolder: boolean
  files: number
  quality?: string
  unmonitoredSeasons?: number[]
  arrProfile?: string
  profileId: number
  profileName?: string
  action: MigrateAction
  reason?: string
}
export interface MigrateRootFolder {
  path: string
  mappedTo: string
  exists: boolean
  suggested: boolean
  titles: number
  foldersFound: number
}
export interface MigrateProfile {
  app: 'radarr' | 'sonarr'
  arrId: number
  arrName: string
  profileId: number
  profileName: string
  how: string
  titles: number
}
export interface MigrateTitlesPreview {
  ok: boolean
  error?: string
  version?: string
  summary: MigrateSummary
  rootFolders: MigrateRootFolder[]
  profiles: MigrateProfile[]
  items: MigrateTitle[]
}
export interface MigrateIndexer {
  name: string
  implementation: string
  protocol: 'usenet' | 'torrent'
  baseUrl?: string
  definitionId?: string
  enabled: boolean
  categories?: number[]
  sourceId?: string // Jackett's id for the site
  canAddDirectly?: boolean
  direct?: boolean
  action: MigrateAction
  reason?: string
}
export interface MigrateRequestItem {
  title: string
  year?: number
  mediaType: 'movie' | 'tv'
  tmdbId?: number
  tvdbId?: number
  status: string
  requestedBy: string[]
  seasons?: number[]
  action: MigrateAction
  reason?: string
}
export interface MigrateSimple<T> {
  ok: boolean
  error?: string
  version?: string
  summary: MigrateSummary
  items: T[]
}
export interface MigrateBazarr {
  ok: boolean
  error?: string
  version?: string
  summary?: MigrateSummary
  included: boolean
  languages: { name: string; code: string; mapsTo: string; action: MigrateAction; reason?: string }[]
  current?: string[]
  new?: string[]
  providers?: { name: string; equivalent: string; reason?: string }[]
  providersError?: string
}
export interface MigrateServer {
  name: string
  host: string
  port: number
  ssl: boolean
  username?: string
  hasPassword: boolean
  connections: number
  priority: number
  optional: boolean
  enabled: boolean
  action: MigrateAction
  reason?: string
}
export interface MigratePreview {
  radarr?: MigrateTitlesPreview
  sonarr?: MigrateTitlesPreview
  prowlarr?: MigrateSimple<MigrateIndexer>
  jackett?: MigrateSimple<MigrateIndexer>
  nzbhydra?: MigrateSimple<MigrateIndexer>
  sabnzbd?: MigrateSimple<MigrateServer> & { completeDir?: string; categories?: string[] }
  nzbget?: MigrateSimple<MigrateServer> & { completeDir?: string; categories?: string[] }
  medusa?: MigrateTitlesPreview
  sickchill?: MigrateTitlesPreview
  overseerr?: MigrateSimple<MigrateRequestItem>
  ombi?: MigrateSimple<MigrateRequestItem>
  bazarr?: MigrateBazarr
  pathMap: PathMapping[]
  suggestedPathMap: PathMapping[]
  moviesPath: string
  tvPath: string
}
export type MigrateRequest = { [A in ArrApp]?: ArrConnection } & {
  pathMap?: PathMapping[]
  profileMapping?: Record<string, number>
  include?: { movies?: boolean; series?: boolean; indexers?: boolean; usenetServers?: boolean; qualityProfiles?: boolean; requests?: boolean; subtitleLanguages?: boolean }
}
export interface MigrateCounts {
  added: number
  existing: number
  skipped: number
  failed: number
  filesLinked: number
  disabled: number
}
export interface MigrateStatus {
  running: boolean
  step: string
  done: number
  total: number
  startedAt?: string
  finishedAt?: string
  results?: { movies?: MigrateCounts; series?: MigrateCounts; indexers?: MigrateCounts; usenetServers?: MigrateCounts; requests?: MigrateCounts; subtitleLanguages?: MigrateCounts; qualityProfiles?: MigrateProfile[] }
  items?: { kind: string; name: string; outcome: 'added' | 'exists' | 'skipped' | 'failed'; reason?: string }[]
  errors?: string[]
  notes?: string[]
}

// How busy the server is, and the free space for each folder.
export interface SystemStats {
  cpu?: { percent: number; cores: number }
  memory?: { usedBytes: number; totalBytes: number }
  load?: number[]
  uptimeSeconds?: number
  app: { memoryBytes: number; limitBytes?: number; uptimeSeconds: number; goroutines: number; cpuPercent?: number }
  // All the disks Cue uses, each counted once.
  storage?: { usedBytes: number; freeBytes: number; totalBytes: number }
  os: string
  arch: string
  disks: { label: string; path: string; freeBytes: number; totalBytes: number; usedBytes: number }[]
}

// What the clean-up would remove from the downloads area.
export interface CleanupReport {
  reclaimableBytes: number
  items: { path: string; sizeBytes: number; reason: string }[]
  lastRunAt?: string
  auto: boolean
  // How many days finished downloads and activity are kept; 0 keeps them forever.
  historyRetentionDays?: number
  trashDays?: number
}

// One entry in a title's activity log.
export interface TitleEvent {
  at: string
  kind: string
  message: string
  level: 'info' | 'warn' | 'error'
}

// A file in a title's folder on disk (paths are relative to that folder).
export interface TitleFile {
  path: string
  size: number
  modified: string
  kind: 'video' | 'audio' | 'subtitle' | 'image' | 'nfo' | 'other'
  main: boolean // one of the files the library tracks
  episodeId?: number
  trackId?: number // an album's track file
}

// A Plex, Jellyfin or Emby server Cue tells about new files.
export type MediaServerKind = 'plex' | 'jellyfin' | 'emby' | 'audiobookshelf' | 'kavita'

export interface PathMapping {
  from: string // path as Cue sees it, e.g. /movies
  to: string // the same folder as the media server sees it, e.g. /data/movies
}

export interface MediaServer {
  id: number
  name: string
  kind: MediaServerKind
  baseUrl: string
  publicUrl: string
  webUrl: string
  hasToken: boolean
  enabled: boolean
  refreshAfterImport: boolean
  pathMap: PathMapping[]
  machineIdentifier?: string
  lastError?: string
  lastCheckedAt?: string
}

export interface MediaServerInput {
  name?: string
  kind: MediaServerKind
  baseUrl: string
  token?: string
  publicUrl?: string
  enabled?: boolean
  refreshAfterImport?: boolean
  pathMap?: PathMapping[]
}

export interface MediaServerTest {
  ok: boolean
  error?: string
  serverName?: string
  version?: string
  machineIdentifier?: string
  libraries?: { id: string; title: string; type: string; locations: string[] }[]
}

export interface FoundMediaServer {
  kind: MediaServerKind
  name: string
  address: string
  version?: string
  id?: string
  alreadyAdded: boolean
  via: 'broadcast' | 'scan'
}

export interface PlexAccountServer {
  name: string
  machineIdentifier: string
  version?: string
  owned: boolean
  alreadyAdded: boolean
  connections: { uri: string; local: boolean }[]
}

export type PlexPinState = { done: false; expired?: boolean; error?: string } | { done: true; servers: PlexAccountServer[] }
export type QuickConnectState = { done: false; code?: string; expired?: boolean; error?: string } | { done: true; server: MediaServer }

export interface WatchLink {
  serverId: number
  name: string
  kind: MediaServerKind
  url: string
  appUrl?: string
}

export interface Trailer {
  name: string
  site: string
  key: string
  url: string
  type?: string
  official?: boolean
}

export interface CastMember {
  name: string
  character?: string
  profileUrl?: string
}

// One season of a show, as the page of a show you do not have yet lists it.
export interface SeasonInfo {
  number: number
  name: string
  episodes: number
  airDate?: string
}

export interface TitleDetails {
  directors?: string[] // movies
  creators?: string[] // shows
  seasonList?: SeasonInfo[]
  genres?: string[]
  rating?: number
  voteCount?: number
  runtime?: number
  tagline?: string
  certification?: string
  releaseDate?: string
  releaseStatus?: string
  language?: string
  homepage?: string
  imdbId?: string
  cast?: CastMember[]
  trailers?: Trailer[]
}

export interface TVDetail extends TitleDetails {
  tmdbId: number
  title: string
  year: number
  overview?: string
  posterUrl?: string
  backdropUrl?: string
  firstAirDate?: string
  seasons?: number
  episodes?: number
  networks?: string[]
  contentRating?: string
  libraryId?: number
  status?: MediaStatus
}

export interface MovieDetail extends TitleDetails {
  tmdbId: number
  title: string
  year: number
  overview?: string
  posterUrl?: string
  backdropUrl?: string
  libraryId?: number
  status?: 'missing' | 'downloading' | 'downloaded'
  quality?: string
  filePath?: string
}

export interface SubtitleQuota {
  hasKey: boolean
  hasAccount: boolean
  limit: number
  used: number
  remaining: number
  windowHours: number
  resetsAt: string | null
  source: 'reported' | 'estimated'
  missingItems: number
  missingFiles: number
  daysToFinish: number
  message: string
  exceeded: boolean
}

export interface SubtitleWanted {
  dismissed?: boolean
  kind: 'movie' | 'episode'
  id: number
  tmdbId?: number
  seriesId?: number
  title: string
  subtitle?: string
  missing: string[]
}

export interface SubtitleStatus {
  languages: string[]
  present: string[]
}

export interface SubtitleResult {
  score: number
  fileId: number
  language: string
  release: string
  rating: number
  hashMatch?: boolean // made for this exact video file
}

export interface VPNConfig {
  id: number
  label: string
  provider: string
  peerPublicKey: string
  endpoint: string
  allowedIps?: string[]
  localAddresses: string[]
  dns?: string[]
  active: boolean
}

export interface VPNStatus {
  // connected is true only while the tunnel is up and the VPN server answers.
  connected: boolean
  state?: 'off' | 'connecting' | 'connected' | 'down'
  // label is the connection that is switched on, even while it isn't working.
  label?: string
  reason?: string
  connectedAt?: string
}

export interface NotificationTarget {
  id: number
  name: string
  type: string
  url?: string
  chatId?: string
  enabled: boolean
  events?: string[]
  config?: Record<string, string>
  hasSecrets?: Record<string, boolean>
}

export interface NotifyField {
  name: string
  label: string
  kind: 'text' | 'password' | 'number' | 'select'
  required?: boolean
  placeholder?: string
  default?: string
  options?: { value: string; label: string }[]
  help?: string
}

export interface NotifyType {
  type: string
  label: string
  fields: NotifyField[]
}

export interface MonitorStatus {
  kind: 'usenet' | 'indexer'
  id: number
  name: string
  ok: boolean
  checkedAt: string
  error?: string
  hint?: string
}

export interface ImportCandidate {
  tmdbId: number
  title: string
  year: number
  posterUrl?: string
}

export interface ImportItem {
  key: string
  title: string
  year: number
  fileCount: number
  sizeBytes: number
  samplePath: string
  seasons?: number[]
  quality?: string
  match: 'matched' | 'ambiguous' | 'unmatched'
  candidates: ImportCandidate[]
  inLibrary: boolean
  error?: string
}

export interface ImportJob {
  id: string
  kind: 'movie' | 'tv'
  root: string
  phase: 'scanning' | 'matching' | 'ready' | 'importing' | 'done' | 'failed'
  done: number
  total: number
  items: ImportItem[]
  skipped: string[]
  batchId?: number // set once the review has been confirmed
  error?: string
}

// A scan that is still running or waiting to be reviewed.
export interface ImportActiveJob {
  id: string
  kind: 'movie' | 'tv'
  root: string
  phase: ImportJob['phase']
  done: number
  total: number
}

// One confirmed import and how far its background work has got.
export interface ImportBatch {
  id: number
  kind: 'movie' | 'tv'
  root: string
  createdAt: string
  finishedAt?: string
  elapsedMs: number // how long the import has run, by the server's clock
  running: boolean
  dismissed: boolean
  monitor: boolean // the titles are watched for new episodes and better versions
  noUpgrade: boolean
  monitorMissing: boolean
  total: number // titles being added
  done: number // of those, details finished
  added: number
  already: number
  problems: number
}

export interface ImportBatchItem {
  title: string
  kind: 'movie' | 'series'
  outcome: 'added' | 'already' | 'failed'
  state: 'pending' | 'done' | 'problem'
  note?: string
  imported: number // shows: episodes found on disk and marked as downloaded
  skipped: number // shows: episodes that already were
}

export interface ImportBatchDetail extends ImportBatch {
  items: ImportBatchItem[]
}

export interface ImportActive {
  jobs: ImportActiveJob[]
  batches: ImportBatch[]
}

export interface ImportOptions {
  monitor: boolean
  noUpgrade: boolean
  monitorMissing: boolean
}

export interface FolderCheck {
  path: string
  exists: boolean
  writable: boolean
  freeBytes: number
  totalBytes: number
  mounted: boolean
  mountKnown: boolean
  // True when Cue runs in a container (only then do compose lines apply).
  inDocker?: boolean
  warnings: string[]
  // A missing folder that Cue can create safely (inside a mapped, writable one).
  canCreate?: boolean
}

export interface HealthItem {
  id: string
  level: 'error' | 'warn' | 'info'
  title: string
  impact: string
  action?: { label: string; path: string }
}

export interface DiskUsage {
  files: number
  bytes: number
  trashDays?: number
}

export interface DashFolder extends FolderCheck {
  key: 'movies' | 'tv' | 'downloads'
  label: string
  libraryBytes: number
  items: number
  itemsLabel: string
  hardlinks?: boolean
}

export interface DashActive {
  id: number
  title: string
  subtitle?: string
  posterUrl?: string
  status: string
  protocol: 'usenet' | 'torrent'
  progressPct: number
  sizeBytes: number
  release: string
}

export interface DashRecent {
  kind: 'movie' | 'series' | 'album' | 'book'
  id: number
  tmdbId?: number
  seriesId?: number
  albumId?: number
  bookId?: number
  title: string
  subtitle?: string
  year?: number
  posterUrl?: string
  quality?: string
  sizeBytes?: number
  at: string
  // Recently added only: downloaded, downloading, partial, missing or unmonitored.
  state?: 'downloaded' | 'downloading' | 'partial' | 'missing' | 'unmonitored'
}

export interface DashboardData {
  library: {
    movies: { total: number; downloaded: number; missing: number; downloading: number }
    series: { total: number; episodes: number; episodesDownloaded: number; episodesMissing: number }
    // What the Wanted page lists under Missing (monitored, no file, already aired).
    wanted: { movies: number; episodes: number }
    // Always present, zeros when there is no music (or the module is off).
    music?: { artists: number; albums: number; downloaded: number; missing: number }
    // Books wanted in each format (zeros when there are none).
    ebooks?: { books: number; downloaded: number; missing: number }
    audiobooks?: { books: number; downloaded: number; missing: number }
    sizeBytes: number
    qualities: { tier: string; count: number }[]
  }
  folders: DashFolder[]
  active: DashActive[]
  recentlyAdded: DashRecent[]
  recentDownloads: DashRecent[]
  upcoming: CalendarEntry[]
  health: HealthItem[]
  setup: { indexers: number; usenetServers: number; vpnConnected: boolean; torrentsReady: boolean; mediaServers: number }
}

export interface CalendarEntry {
  kind: 'movie' | 'episode' | 'album' | 'book'
  id: number
  movieId?: number
  tmdbId?: number
  seriesId?: number
  albumId?: number
  artistId?: number
  bookId?: number
  title: string
  subtitle?: string
  releaseDate: string
  status: 'missing' | 'downloading' | 'downloaded'
}

// ---- Books (ebooks and audiobooks) -------------------------------------

export type BookFormat = 'ebook' | 'audiobook'
export interface BookFormatState {
  wanted: boolean
  status: 'missing' | 'downloading' | 'downloaded'
  format?: string // the file format: epub, m4b, mp3...
  path?: string // administrators only
}
export interface Book {
  id: number
  olKey: string
  title: string
  author: string
  authorKey?: string
  year?: number
  coverUrl?: string
  description?: string
  addedAt: string
  ebook: BookFormatState
  audiobook: BookFormatState
  seriesName?: string
  seriesPosition?: string
  releaseDate?: string // "2026-11-04" when known; a date ahead means it isn't out yet
  narrators?: string // the audiobook's readers, "Ray Porter, Jane Doe"
  runtimeMin?: number // the audiobook's length
  asin?: string // its Audible id
}

// A book's series (from Open Library, or Hardcover with a token).
export interface BookSeriesEntry {
  key?: string // Open Library work key; missing when only Hardcover knows it
  title: string
  author: string
  authorKey?: string
  year?: number
  position: string
  releaseDate?: string
  hasEbook: boolean
  hasAudio: boolean
  coverUrl?: string
  libraryId?: number
}
export interface BookSeries {
  source: 'openlibrary' | 'hardcover'
  key: string
  name: string
  position?: string // the book the page is about
  followed: boolean
  ebook: boolean
  audiobook: boolean
  entries: BookSeriesEntry[]
}
export interface FollowedSeries {
  source: string
  key: string
  name: string
  ebook: boolean
  audiobook: boolean
  followedAt: string
}
export interface BookImportResult {
  path: string
  author: string
  title: string
  year?: number
  format: string
  files: number
  kind: BookFormat
  status: 'imported' | 'already' | 'unmatched' | 'failed'
  bookId?: number
  matched?: string
  message?: string
}
export interface BookImportState {
  phase: '' | 'running' | 'done' | 'failed'
  done: number
  total: number
  summary: Record<string, number>
  results: BookImportResult[]
  error?: string
  started?: string
}
export interface BookProgress {
  bookId: number
  format: BookFormat
  position: string // ebook: an EPUB CFI or a page; audiobook: "track:seconds"
  percent: number
  finished: boolean
  updatedAt?: string
}
export interface BookTrack {
  index: number
  name: string
  size: number
  chapters?: { title: string; start: number }[] // marks inside the file (an M4B)
}
export interface BookWork extends BookFound {
  description?: string
  subjects: string[]
}
export interface BookFound {
  key: string
  title: string
  author: string
  authorKey?: string
  year?: number
  coverId?: number
  coverUrl?: string
  libraryId?: number
  // Whether an ebook / an audiobook edition has been published (Open Library).
  hasEbook?: boolean
  hasAudio?: boolean
}

// ---- Modules and music -------------------------------------------------

export type ModuleKey = 'movies' | 'tv' | 'music' | 'audiobooks' | 'ebooks'
export interface ModuleState {
  enabled: boolean
  available: boolean // false for a module that is not built yet
}
export type Modules = Record<ModuleKey, ModuleState>
// What GET /modules answers: the media types plus whether subtitles are switched on.
export type ModulesAnswer = Modules & { subtitlesEnabled?: boolean; streamingOnly?: boolean }

export interface MusicArtistResult {
  mbid: string
  name: string
  sortName: string
  disambiguation?: string
  type?: string
  country?: string
  score: number
  artistId: number // library id when already added, else 0
}

export interface MusicProfile {
  id: number
  name: string
  allowed: string[]
  cutoff: string
  upgradeAllowed: boolean
  fallback: number[]
  default: boolean
  inUse: number // artists that use it
}

export interface MusicProfileInput {
  name: string
  allowed: string[]
  cutoff: string
  upgradeAllowed: boolean
  fallback?: number[]
}

export type MusicMonitor = 'all' | 'future' | 'none'

export interface MusicAlbum {
  id: number
  artistId: number
  artistName?: string
  mbid: string
  title: string
  type: 'album' | 'ep' | 'single' | string
  releaseDate: string
  year: number
  monitored: boolean
  status: MediaStatus
  quality?: string
  path?: string
  coverUrl?: string
  coverArchiveUrl?: string
  tracks?: MusicTrack[]
}

// ---- Discover, music --------------------------------------------------
export type MusicList = 'popular' | 'new' | 'upcoming'
export type MusicType = 'all' | 'album' | 'ep' | 'single'
export type MusicRange = 'week' | 'month' | 'year' | 'all_time'

export interface MusicDiscoverItem {
  mbid: string
  title: string
  type: 'album' | 'ep' | 'single' | string
  artistName: string
  artistMbid: string
  releaseDate?: string
  genres?: string[]
  coverUrl?: string
  inLibrary: boolean
  artistId?: number
  albumId?: number
}
export interface MusicDiscoverPage {
  page: number
  totalPages: number
  items: MusicDiscoverItem[]
  // Plain words when a list cannot be shown right now.
  note?: string
}
export interface MusicDiscoverArtist {
  mbid: string
  name: string
  listenCount: number
  inLibrary: boolean
  artistId?: number
  coverUrl?: string // only for artists already in the library
}
export interface MusicDiscoverArtists {
  page?: number
  totalPages?: number
  items: MusicDiscoverArtist[]
  note?: string
}

export interface MusicTrack {
  id: number
  disc: number
  position: number
  title: string
  lengthMs: number
  hasFile: boolean
  filePath?: string
}

export interface MusicArtist {
  id: number
  mbid: string
  name: string
  sortName: string
  disambiguation?: string
  imageUrl?: string
  coverUrl?: string
  genres?: string[]
  monitored: boolean
  monitorNew: boolean
  profileId: number
  profileName: string
  addedAt: string
  albumCount: number
  monitoredCount: number
  downloadedCount: number
  albums?: MusicAlbum[]
}

// A release list with what the indexers said: how many were asked and
// which did not answer.
export interface SearchAnswer<T> {
  results: T[]
  sources: number
  unanswered: { name: string; message: string }[]
}

export interface MusicRelease extends SearchResult {
  artist?: string
  album?: string
  year?: number
  format?: string
  bitrate?: string
  bitDepth?: number
  quality?: string
  discography?: boolean
}

export interface MusicWanted extends MusicAlbum {
  profileName: string
  cutoff?: string
  lastSearch?: string
  lastSearchAt?: string
}

export interface MusicImportResult {
  artist: string
  album: string
  folder: string
  files: number
  status: 'imported' | 'already' | 'unmatched' | 'failed'
  message?: string
  artistId?: number
  albumId?: number
  quality?: string
  tracks?: number
}

export interface MusicImportJob {
  id: string
  root: string
  phase: 'scanning' | 'matching' | 'done' | 'failed'
  done: number
  total: number
  summary: { artists: number; albums: number; imported: number; already: number; unmatched: number; failed: number }
  results: MusicImportResult[]
  error?: string
}

// Changes to many titles at once (the Library page's select mode). Every
// answer says how many were done and, for the rest, why not.
export interface BulkTitle {
  kind: 'movie' | 'tv'
  id: number
}
export interface BulkFailure {
  kind: string
  id: number
  title?: string
  reason: string
}
export interface BulkResult {
  updated: number
  failed: BulkFailure[]
  message: string
}
export interface BulkSearchResult {
  searching: number // titles the search was started for
  leftOut: number // wanted titles over the limit, left for the automatic search
  limit: number
  skipped: number // chosen titles that did not need a search
  failed: BulkFailure[]
  message: string
}

// ---- Updates and restarts (Settings > System, and the notice on the dashboard) ----

export interface UpdateLatest {
  version: string
  name?: string
  notes?: string
  moreNotes?: boolean
  url: string
  prerelease?: boolean
  publishedAt?: string
}

export interface UpdateJob {
  state: 'downloading' | 'checking' | 'installing' | 'restarting' | 'failed'
  version: string
  message: string
  error?: string
  active: boolean
  auto?: boolean
}

// GET /api/system/update/latest and POST /api/system/update/check.
export interface UpdateNotice {
  enabled: boolean // the daily check is on
  running: string
  available: boolean
  latest?: UpdateLatest
  checkedAt?: string
  error?: string
  install: { kind: 'docker' | 'native'; full: boolean }
  canInstall: boolean
  installNote?: string
  job?: UpdateJob
}

// What's been watched and the cleanup rules (Settings > Media servers).
export interface CleanupRules {
  enabled: boolean
  moviesWatchedDays: number // 0 = rule off
  moviesUnwatchedDays: number
  episodesWatchedDays: number
  keepTags: string[]
}
export interface WatchedStatus {
  lastSync?: string
  lastError?: string
  servers: number
  movies: number
  episodes: number
  lastCleanup?: string
}
export interface WatchedSettings {
  sync: boolean
  status: WatchedStatus
  cleanup: CleanupRules
}
export interface LibraryCleanupItem {
  kind: 'movie' | 'episode'
  id: number
  seriesId?: number
  title: string
  reason: string
}
export interface WatchedTitle {
  plays: number
  lastPlayed?: string
  episodes?: number
}

// Sign-in through a reverse proxy (Settings > Accounts).
export interface ProxySignIn {
  header: string // "" = off
  addresses: string // where the proxy connects from (addresses or CIDR ranges)
  from: string // the address this page came from
  viaTrustedProxy: boolean // this request came from the proxy named in addresses
  seen: string // what the proxy put in the header for this request
}

// Settings > System: the script run after each import.
export interface ScriptRun {
  at: string
  script: string
  event: 'imported' | 'test'
  title?: string
  exitCode: number
  timedOut?: boolean
  seconds: number
  output?: string // the end of what it printed, when it failed
  problem?: string
}

export interface ScriptsState {
  folder: string
  scripts: string[] // executable files in the folder
  script: string // "" = off
  timeoutSec: number
  lastRun?: ScriptRun
}

export interface SystemOptions {
  updateCheck: boolean
  autoInstall: boolean
  allowPush: boolean
  autoRestartWhenStuck: boolean
}

export interface SystemControl {
  kind: 'docker' | 'systemd' | 'launchd' | 'custom' | 'none'
  canRestart: boolean
  canShutdown: boolean
  note: string
}

// GET /api/system/update.
export interface UpdateState {
  running: string
  image: string
  pushed: { version: string; sha256?: string; installedAt: string; hasPrevious: boolean; previousVersion?: string; running: boolean } | null
  failed?: { version: string; at: string }
  allowPush: boolean
  canInstall: boolean
  platform: string
  options: SystemOptions
  control: SystemControl
  selfRestart?: { at: string; reason: string }
}

export const api = {
  version: () => get<{ version: string }>('/version'),
  onboardingStatus: () => get<OnboardingStatus>('/onboarding/status'),
  createAdmin: (data: { username: string; password: string; name?: string; email?: string; setupCode?: string }) => post<User>('/onboarding/admin', data),
  updateAccount: (data: { username: string; name: string; email: string }) => put<User>('/auth/profile', data),

  // With two-step sign-in on, the password answers a ticket for loginCode instead of signing in.
  login: (username: string, password: string) => post<User & { twoStep?: boolean; ticket?: string }>('/auth/login', { username, password }),
  loginCode: (ticket: string, code: string) => post<User>('/auth/login/code', { ticket, code }),
  twoStep: () => get<{ on: boolean; backupLeft: number }>('/auth/two-step'),
  twoStepStart: () => post<{ secret: string; uri: string }>('/auth/two-step/start'),
  twoStepConfirm: (code: string) => post<{ backupCodes: string[] }>('/auth/two-step/confirm', { code }),
  twoStepOff: (password: string) => post<{ on: boolean }>('/auth/two-step/off', { password }),
  twoStepBackup: (password: string) => post<{ backupCodes: string[] }>('/auth/two-step/backup', { password }),
  accountPrefs: () => get<Record<string, string>>('/me/prefs'),
  setAccountPrefs: (p: Record<string, string>) => put<Record<string, string>>('/me/prefs', p),
  signOutOthers: () => post<{ signedOut: number }>('/auth/sign-out-others'),
  clearWatchHistory: () => del<{ ok: boolean }>('/watch/history'),
  partiesNow: () => get<PartyNow[]>('/parties'),
  startParty: (data: PartyTitle & { pos: number; playing: boolean; client: string }) => post<PartyState>('/party', data),
  getParty: (code: string) => get<PartyState>(`/party/${encodeURIComponent(code)}`),
  joinParty: (code: string, client: string) => post<{ party: PartyState; msgs: PartyMsg[] }>(`/party/${encodeURIComponent(code)}/join`, { client }),
  partyState: (code: string, data: { client: string; action: 'play' | 'pause' | 'seek' | 'episode' | 'wait' | 'ready'; pos: number; title?: PartyTitle }) =>
    post<PartyState>(`/party/${encodeURIComponent(code)}/state`, data),
  partyChat: (code: string, client: string, text: string) => post<{ ok: boolean }>(`/party/${encodeURIComponent(code)}/chat`, { client, text }),
  partyReact: (code: string, client: string, emoji: string) => post<{ ok: boolean }>(`/party/${encodeURIComponent(code)}/react`, { client, emoji }),
  partyLeave: (code: string, client: string) => post<{ ok: boolean }>(`/party/${encodeURIComponent(code)}/leave`, { client }),
  logout: () => post<null>('/auth/logout'),
  me: () => get<User>('/auth/me'),
  changePassword: (currentPassword: string, newPassword: string) =>
    post<null>('/auth/change-password', { currentPassword, newPassword }),
  listAPIKeys: () => get<APIKey[]>('/auth/api-keys'),
  createAPIKey: (name: string) => post<APIKey>('/auth/api-keys', { name }),
  revokeAPIKey: (id: number) => del<null>(`/auth/api-keys/${id}`),
  deleteAPIKey: (id: number) => del<null>(`/auth/api-keys/${id}?remove=true`),

  // Accounts (administrators only).
  listAccounts: () => get<Account[]>('/users'),
  createAccount: (data: NewAccount) => post<Account>('/users', data),
  listRequests: () => get<{ requests: TitleRequest[]; pending: number }>('/requests'),
  subtitleTiming: (body: { kind: 'movie' | 'series'; id: number; file: string; shiftMs?: number; reference?: string; undo?: boolean }) => post<{ message: string }>('/subtitles/timing', body),
  approveRequest: (id: number) => post<TitleRequest>(`/requests/${id}/approve`, {}),
  declineRequest: (id: number, note: string) => post<TitleRequest>(`/requests/${id}/decline`, { note }),
  deleteRequest: (id: number) => del<null>(`/requests/${id}`),
  updateAccountById: (id: number, data: AccountChanges) => put<Account>(`/users/${id}`, data),
  deleteAccount: (id: number) => del<null>(`/users/${id}`),
  // The family invite link (/join/{token}): see it, make a new one, turn it off.
  getInvite: () => get<{ token?: string; expires?: string }>('/users/invite'),
  newInvite: () => post<{ token: string; expires: string }>('/users/invite'),
  endInvite: () => del<{ token?: string }>('/users/invite'),
  // Signed out: whether an invite works, and making an account from it.
  // The family code (Settings > Accounts): typed on the sign-in page to make an account.
  getFamilyCode: () => get<{ code?: string }>('/users/family-code'),
  newFamilyCode: () => post<{ code: string }>('/users/family-code'),
  setFamilyCode: (code: string) => put<{ code: string }>('/users/family-code', { code }),
  endFamilyCode: () => del<{ code?: string }>('/users/family-code'),
  familyCodeOpen: () => get<{ open: boolean }>('/join/family-code'),
  joinWithCode: (data: { code: string; name: string; username: string; password: string }) => post<User>('/join/family-code', data),
  checkInvite: (token: string) => get<{ ok: boolean; expires: string }>(`/join/${encodeURIComponent(token)}`),
  joinWithInvite: (token: string, data: { name: string; username: string; password: string }) =>
    post<User>(`/join/${encodeURIComponent(token)}`, data),

  getSettings: () => get<Settings>('/settings'),
  putSettings: (partial: Partial<Settings> & { legalAcknowledged?: boolean; tmdbApiKey?: string; openSubtitlesApiKey?: string; openSubtitlesUsername?: string; openSubtitlesPassword?: string }) => put<Settings>('/settings', partial),

  listIndexers: () => get<IndexerConfig[]>('/indexers'),
  indexerDefinitions: (refresh = false) =>
    get<{ updatedAt?: string; source?: string; licence?: string; definitions: IndexerDefinition[] }>(`/indexer-definitions${refresh ? '?refresh=1' : ''}`),
  createIndexer: (data: { name: string; definitionId: string; baseUrl: string; apiKey: string; protocol?: 'usenet' | 'torrent'; settings?: Record<string, string> }) =>
    post<IndexerConfig>('/indexers', data),
  deleteIndexer: (id: number) => del<null>(`/indexers/${id}`),
  testIndexerConfig: (data: { name: string; baseUrl: string; apiKey: string }) =>
    post<{ ok: boolean; message: string }>('/indexers/test', data),
  testIndexer: (id: number) => post<{ ok: boolean; message: string }>(`/indexers/${id}/test`),
  updateIndexer: (id: number, data: { name?: string; baseUrl?: string; apiKey?: string; enabled?: boolean }) => put<IndexerConfig>(`/indexers/${id}`, data),
  setIndexerEnabled: (id: number, enabled: boolean) => put<null>(`/indexers/${id}/enabled`, { enabled }),

  listUsenetServers: () => get<UsenetServer[]>('/usenet-servers'),
  createUsenetServer: (data: UsenetServerInput) => post<UsenetServer>('/usenet-servers', data),
  updateUsenetServer: (id: number, data: UsenetServerInput) => put<UsenetServer>(`/usenet-servers/${id}`, data),
  deleteUsenetServer: (id: number) => del<null>(`/usenet-servers/${id}`),
  testUsenetServerConfig: (data: { id?: number; host: string; port: number; useSsl: boolean; username?: string; password?: string }) =>
    post<{ ok: boolean; message: string }>('/usenet-servers/test', data),
  testUsenetServer: (id: number) => post<{ ok: boolean; message: string }>(`/usenet-servers/${id}/test`),
  downloadsStatus: () => get<DownloadsStatus>('/downloads/status'),

  search: (q: string) => get<SearchResult[]>(`/search?q=${encodeURIComponent(q)}`),

  // The two big lists are asked with 'no-cache': the browser sends the tag it has and the server answers 304 when nothing changed.
  listMovies: () => request<Movie[]>('/movies', { cache: 'no-cache' }),
  getMovie: (id: number) => get<Movie>(`/movies/${id}`),
  addMovie: (tmdbId: number, options: AddMovieOptions = {}) => post<Movie | Requested>('/movies', { tmdbId, ...options }),
  discoverSearch: (q: string, signal?: AbortSignal) => request<TitleResult[]>(`/discover/search?q=${encodeURIComponent(q)}`, { signal }),
  setMovieSources: (id: number, sources: SourcePref) => put<null>(`/movies/${id}/sources`, { sources }),
  setSeriesSources: (id: number, sources: SourcePref) => put<null>(`/series/${id}/sources`, { sources }),
  // What "delete everything on disk" would remove for a title, before it is asked.
  movieDiskUsage: (id: number) => get<DiskUsage>(`/movies/${id}/disk-usage`),
  seriesDiskUsage: (id: number) => get<DiskUsage>(`/series/${id}/disk-usage`),
  artistDiskUsage: (id: number) => get<DiskUsage>(`/music/artists/${id}/disk-usage`),
  deleteMovie: (id: number, deleteFiles: boolean) => del<null>(`/movies/${id}?deleteFiles=${deleteFiles}`),
  grab: (movieId: number, data: { releaseTitle: string; downloadUrl: string; sizeBytes: number; protocol?: 'usenet' | 'torrent' }) =>
    post<{ queueId: number }>(`/movies/${movieId}/grab`, data),
  searchGrab: (data: { releaseTitle: string; downloadUrl: string; sizeBytes: number; protocol?: 'usenet' | 'torrent' }) =>
    post<{ movieId: number; queueId: number }>('/search/grab', data),
  similarMovies: (movieId: number) => get<DiscoverMovie[]>(`/movies/${movieId}/similar`),
  tmdbMovieDetail: (tmdbId: number) => get<MovieDetail>(`/tmdb/movies/${tmdbId}`),
  tmdbTVDetail: (tmdbId: number) => get<TVDetail>(`/tmdb/tv/${tmdbId}`),
  tmdbSimilarMovies: (tmdbId: number) => get<DiscoverMovie[]>(`/tmdb/movies/${tmdbId}/similar`),

  movieSubtitleStatus: (id: number) => get<SubtitleStatus>(`/movies/${id}/subtitles/status`),
  episodeSubtitleStatus: (id: number) => get<SubtitleStatus>(`/episodes/${id}/subtitles/status`),
  searchEpisodeSubtitles: (id: number, lang: string) => get<SubtitleResult[]>(`/episodes/${id}/subtitles?lang=${encodeURIComponent(lang)}`),
  downloadEpisodeSubtitle: (id: number, fileId: number, language: string) =>
    post<{ path: string }>(`/episodes/${id}/subtitles/download`, { fileId, language }),
  subtitlesWanted: (includeDismissed = false) => get<SubtitleWanted[]>(`/subtitles/wanted${includeDismissed ? '?includeDismissed=1' : ''}`),
  subtitleQuota: () => get<SubtitleQuota>('/subtitles/quota'),
  subtitlesGet: (data: { items?: { kind: string; id: number }[]; all?: boolean }) =>
    post<{ downloaded: number; stopped: boolean; skipped: number; message: string; quota: SubtitleQuota }>('/subtitles/get', data),
  dismissSubtitles: (items: { kind: string; id: number }[]) => post<null>('/subtitles/dismiss', { items }),
  undismissSubtitles: (items: { kind: string; id: number }[]) => request<null>('/subtitles/dismiss', { method: 'DELETE', body: JSON.stringify({ items }) }),
  subtitleSweep: () => post<{ downloaded: number; message: string }>('/subtitles/sweep'),
  searchSubtitles: (movieId: number, lang = 'en') => get<SubtitleResult[]>(`/movies/${movieId}/subtitles?lang=${lang}`),
  downloadSubtitle: (movieId: number, fileId: number, language = 'en') =>
    post<{ path: string }>(`/movies/${movieId}/subtitles/download`, { fileId, language }),

  listProfiles: () => get<{ profiles: QualityProfile[]; tiers: string[]; defaultId: number }>('/quality-profiles'),
  createProfile: (data: QualityProfileInput) =>
    post<QualityProfile>('/quality-profiles', data),
  updateProfile: (id: number, data: QualityProfileInput) =>
    put<QualityProfile>(`/quality-profiles/${id}`, data),
  deleteProfile: (id: number) => del<null>(`/quality-profiles/${id}`),
  setMovieProfile: (id: number, profileId: number) => put<null>(`/movies/${id}/profile`, { profileId }),
  setSeriesProfile: (id: number, profileId: number) => put<null>(`/series/${id}/profile`, { profileId }),

  listQueue: () => get<QueueItem[]>('/queue'),
  retryQueueItem: (id: number) => post<{ queueId: number }>(`/queue/${id}/retry`),
  blocklistQueueItem: (id: number) => post<null>(`/queue/${id}/blocklist`),
  deleteQueueItem: (id: number, deleteFiles = false) => del<null>(`/queue/${id}${deleteFiles ? '?deleteFiles=1' : ''}`),
  pauseQueueItem: (id: number) => post<{ status: string; pending?: string }>(`/queue/${id}/pause`),
  resumeQueueItem: (id: number) => post<{ status: string }>(`/queue/${id}/resume`),
  stopQueueItem: (id: number, deleteFiles: boolean) => post<{ status: string; pending?: string }>(`/queue/${id}/stop`, { deleteFiles }),
  pauseAllQueue: () => post<{ paused: number }>('/queue/pause-all'),
  resumeAllQueue: () => post<{ resumed: number; skipped: number; problem?: string }>('/queue/resume-all'),
  clearFinishedQueue: () => del<{ removed: number }>('/queue'),
  resolveConflict: (id: number, overwrite: boolean) => post<null>(`/queue/${id}/resolve-conflict`, { overwrite }),
  getWanted: (kind: 'missing' | 'cutoff') => get<WantedItem[]>(`/wanted?kind=${kind}`),
  searchNowMovie: (id: number) => post<{ grabbed: number; message: string }>(`/movies/${id}/search-now`),
  searchNowSeries: (id: number, scope: { season?: number; episode?: number } = {}) =>
    post<{ grabbed: number; message: string }>(`/series/${id}/search-now`, scope),
  movieSearch: (id: number) => get<SearchAnswer<SearchResult>>(`/movies/${id}/search?detail=1`),
  setMovieMonitored: (id: number, monitored: boolean) => put<null>(`/movies/${id}/monitored`, { monitored }),
  setSeriesMonitored: (id: number, monitored: boolean) => put<null>(`/series/${id}/monitored`, { monitored }),
  setSeriesType: (id: number, type: SeriesType) => put<{ type: SeriesType }>(`/series/${id}/type`, { type }),
  setSeasonMonitored: (id: number, season: number, monitored: boolean) =>
    put<null>(`/series/${id}/seasons/${season}/monitored`, { monitored }),
  setEpisodeMonitored: (id: number, monitored: boolean) => put<null>(`/episodes/${id}/monitored`, { monitored }),
  listBlocklist: () => get<BlocklistEntry[]>('/blocklist'),
  removeBlocklistEntry: (id: number) => del<null>(`/blocklist/${id}`),
  clearBlocklist: () => del<null>('/blocklist'),
  savedBackups: () => get<SavedBackups>('/system/backups'),
  saveBackupNow: () => post<{ name: string; size: number }>('/system/backups'),
  setIndexerPriority: (id: number, priority: number) => put<null>(`/indexers/${id}/priority`, { priority }),
  calendarFeed: () => get<{ on: boolean; path?: string }>('/calendar/feed'),
  newCalendarFeed: () => post<{ on: boolean; path?: string }>('/calendar/feed'),
  removeCalendarFeed: () => del<{ on: boolean; path?: string }>('/calendar/feed'),
  manualImportList: () => get<{ folder: string; files: ManualFile[]; more?: boolean }>('/manual-import'),
  manualImport: (body: { path: string; movieId?: number; seriesId?: number; season?: number; episode?: number }) => post<{ path: string }>('/manual-import', body),
  listExclusions: () => get<{ kind: 'movie' | 'tv'; tmdbId: number; title: string; year?: number }[]>('/exclusions'),
  addExclusion: (e: { kind: 'movie' | 'tv'; tmdbId: number; title: string; year?: number }) => post<null>('/exclusions', e),
  removeExclusion: (kind: string, tmdbId: number) => del<null>(`/exclusions/${kind}/${tmdbId}`),
  libraryStats: () => get<LibraryStats>('/stats/library'),
  renamePreview: () => get<RenameItem[]>('/rename'),
  rename: (items: { kind: string; id: number }[]) => post<{ renamed: number; failed: string[] }>('/rename', { items }),
  listTrash: () => get<TrashList>('/trash'),
  restoreTrash: (kind: string, id: string) => post<{ label: string; folder: string }>(`/trash/${encodeURIComponent(kind)}/${encodeURIComponent(id)}/restore`),
  deleteTrash: (kind: string, id: string) => del<null>(`/trash/${encodeURIComponent(kind)}/${encodeURIComponent(id)}`),
  emptyTrash: () => del<{ removed: number; freed: number }>('/trash'),
  listActivity: (opts: { limit?: number; q?: string } = {}) => get<ActivityEntry[]>(`/activity?limit=${opts.limit ?? 100}${opts.q ? `&q=${encodeURIComponent(opts.q)}` : ''}`),

  // Music (only answers while the music module is on).
  musicSearch: (q: string, signal?: AbortSignal) => request<MusicArtistResult[]>(`/music/search?q=${encodeURIComponent(q)}`, { signal }),
  musicDiscover: (q: { list: MusicList; type?: MusicType; range?: MusicRange; page?: number; pageSize?: number; genre?: string; yearFrom?: string; yearTo?: string; sort?: string }) =>
    get<MusicDiscoverPage>(`/music/discover?${new URLSearchParams(Object.entries(q).filter(([, v]) => v !== undefined && v !== '').map(([k, v]) => [k, String(v)])).toString()}`),
  musicDiscoverArtists: (q: { range?: MusicRange | ''; page?: number }) =>
    get<MusicDiscoverArtists>(`/music/discover/artists?${new URLSearchParams(Object.entries(q).filter(([, v]) => v !== undefined && v !== '').map(([k, v]) => [k, String(v)])).toString()}`),
  musicProfiles: () => get<MusicProfile[]>('/music/profiles'),
  musicTiers: () => get<string[]>('/music/tiers'),
  createMusicProfile: (data: MusicProfileInput) => post<MusicProfile>('/music/profiles', data),
  updateMusicProfile: (id: number, data: MusicProfileInput) => put<MusicProfile>(`/music/profiles/${id}`, data),
  deleteMusicProfile: (id: number) => del<null>(`/music/profiles/${id}`),
  listBooks: () => get<Book[]>('/books'),
  getBook: (id: number) => get<Book>(`/books/${id}`),
  searchBooks: (q: string) => get<BookFound[]>(`/books/search?q=${encodeURIComponent(q)}`),
  bookDiscover: (p: { list: 'trending' | 'browse'; period?: string; subject?: string; from?: string; to?: string; sort?: string; page?: number }) => {
    const q = new URLSearchParams()
    for (const [k, v] of Object.entries(p)) if (v !== undefined && v !== '') q.set(k, String(v))
    return get<BookFound[]>(`/books/discover?${q}`)
  },
  bookLinks: (id: number) => get<{ serverId: number; name: string; kind: MediaServerKind; url: string }[]>(`/books/${id}/links`),
  bookTracks: (id: number) => get<{ tracks: BookTrack[]; format: string }>(`/books/${id}/tracks`),
  bookTrackUrl: (id: number, n: number) => `/api/books/${id}/listen/${n}`,
  bookFileUrl: (id: number, download = false) => `/api/books/${id}/read${download ? '?download=1' : ''}`,
  bookProgress: (id: number, format: BookFormat) => get<BookProgress>(`/books/${id}/progress?format=${format}`),
  listBookProgress: () => get<BookProgress[]>('/books/progress'),
  saveBookProgress: (id: number, p: { format: BookFormat; position: string; percent: number; finished?: boolean }, keepalive = false) =>
    fetch(`/api/books/${id}/progress`, { method: 'PUT', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(p), keepalive, credentials: 'same-origin' }).then(() => undefined),
  authorWorks: (key: string, sort: 'popular' | 'newest' = 'popular') => get<BookFound[]>(`/book-authors/${encodeURIComponent(key)}/works?sort=${sort}`),
  followedAuthors: () => get<{ key: string; name: string; ebook: boolean; audiobook: boolean; followedAt: string }[]>('/book-authors'),
  followAuthor: (key: string, data: { name: string; ebook: boolean; audiobook: boolean }) => put<null>(`/book-authors/${encodeURIComponent(key)}/follow`, data),
  unfollowAuthor: (key: string) => del<null>(`/book-authors/${encodeURIComponent(key)}/follow`),
  bookSeries: (key: string, title = '', author = '') =>
    get<{ series: BookSeries | null }>(`/book-works/${encodeURIComponent(key)}/series?${new URLSearchParams({ title, author })}`),
  followedSeries: () => get<FollowedSeries[]>('/book-series'),
  followSeries: (source: string, key: string, body: { name: string; ebook: boolean; audiobook: boolean }) =>
    put<{ added: number; message?: string }>(`/book-series/${source}/${encodeURIComponent(key)}/follow`, body),
  unfollowSeries: (source: string, key: string) => del<null>(`/book-series/${source}/${encodeURIComponent(key)}/follow`),
  getHardcover: () => get<{ set: boolean; username?: string }>('/settings/hardcover'),
  putHardcover: (token: string) => put<{ set: boolean; username?: string }>('/settings/hardcover', { token }),
  // Watch (the streaming side): any title by TMDB id.
  // web: a browser is playing it (not the TV app), so versions with sound a
  // browser can play come first.
  // party: in a watch party, its code (everyone gets the party's version).
  playTMDB: (kind: WatchKind, tmdbId: number, season = 0, episode = 0, option = 1, fresh = false, web = false, party = '', signal?: AbortSignal, pick = '') =>
    request<PlayAnswer>(
      `/play/tmdb/${kind}/${tmdbId}${kind === 'tv' ? `/${season}/${episode}` : ''}?option=${option}${fresh ? '&fresh=1' : ''}${web ? `&client=web${safari() ? '&safari=1' : ''}` : ''}${party ? `&party=${encodeURIComponent(party)}` : ''}${pick ? `&pick=${encodeURIComponent(pick)}` : ''}`,
      { signal },
    ),
  // Every version found, in Play's order for this kind of player (web: a
  // browser, as playTMDB's web), to pick from.
  playVersions: (kind: WatchKind, tmdbId: number, season = 0, episode = 0, web = false, fresh = false, signal?: AbortSignal) =>
    request<VersionList>(
      `/play/versions/${kind}/${tmdbId}${kind === 'tv' ? `/${season}/${episode}` : ''}?x=1${fresh ? '&fresh=1' : ''}${web ? `&client=web${safari() ? '&safari=1' : ''}` : ''}`,
      { signal },
    ),
  // Get it ready: a new release not in Premiumize's cloud yet, fetched there
  // (POST starts it; GET says how it's going).
  prepareTitle: (kind: WatchKind, tmdbId: number, season = 0, episode = 0) =>
    post<PrepareStatus>(`/play/prepare/${kind}/${tmdbId}${kind === 'tv' ? `/${season}/${episode}` : ''}`),
  prepareStatus: (kind: WatchKind, tmdbId: number, season = 0, episode = 0) =>
    get<PrepareStatus>(`/play/prepare/${kind}/${tmdbId}${kind === 'tv' ? `/${season}/${episode}` : ''}`),
  // prefetchPlay looks a stream up ahead of time, so Play starts at once.
  // ready (a title's page): the version's link is opened ahead too, for this
  // kind of player (web: a browser, as playTMDB's web), so Play answers at once.
  prefetchPlay: (kind: WatchKind, tmdbId: number, season = 0, episode = 0, ready = false, web = false) =>
    get<null>(
      `/play/tmdb/${kind}/${tmdbId}${kind === 'tv' ? `/${season}/${episode}` : ''}?prefetch=${ready ? 'answer' : '1'}${ready && web ? `&client=web${safari() ? '&safari=1' : ''}` : ''}`,
    ).catch(() => null),
  watchHome: (onSnapshot?: (home: WatchHome) => void, signal?: AbortSignal) =>
    request<WatchHome>(onSnapshot ? '/watch/home?progressive=1' : '/watch/home', { signal }, onSnapshot),
  watchSearch: (q: string) => get<WatchCard[]>(`/watch/search?q=${encodeURIComponent(q)}`),
  // Search as rows: a person's films, what the search describes ("funny 90s
  // movies"), a topic ("zombies"), titles named like it.
  watchSearchRows: (q: string) => get<WatchSearchAnswer>(`/watch/search?q=${encodeURIComponent(q)}&v=2`),
  watchTitle: (kind: WatchKind, tmdbId: number) => get<WatchTitle>(`/watch/${kind}/${tmdbId}`),
  watchSeason: (tmdbId: number, season: number) => get<WatchEpisode[]>(`/watch/tv/${tmdbId}/season/${season}`),
  watchSubtitles: (kind: 'movie' | 'tv', tmdbId: number, season: number, episode: number, release: string, choice = 0) =>
    get<{ url: string; label: string; choice: number; choices: number }>(
      `/watch/subtitles/${kind}/${tmdbId}?season=${season}&episode=${episode}&release=${encodeURIComponent(release)}&choice=${choice}`,
    ),
  watchSkips: (kind: 'movie' | 'tv', tmdbId: number, season: number, episode: number, duration: number) =>
    get<WatchSkips>(`/watch/skips/${kind}/${tmdbId}?season=${season}&episode=${episode}&duration=${Math.round(duration)}`),
  learnSkip: (b: { kind: 'movie' | 'tv'; tmdbId: number; season: number; segment: 'intro' | 'credits'; start: number; end?: number; duration?: number }) =>
    post<void>('/watch/skips/learn', b),
  watchNext: (tmdbId: number, season: number, episode: number) =>
    get<WatchEpisode>(`/watch/tv/${tmdbId}/next?season=${season}&episode=${episode}`),
  watchProgress: (kind: WatchKind, tmdbId: number, season = 0, episode = 0, signal?: AbortSignal) =>
    request<{ position: number; duration: number; finished: boolean }>(`/watch/progress/${kind}/${tmdbId}?season=${season}&episode=${episode}`, { signal }),
  saveWatchProgress: (body: { kind: WatchKind; tmdbId: number; season?: number; episode?: number; position: number; duration: number }) =>
    // A checkpoint may be the last request before a page is discarded.
    request<null>('/watch/progress', { method: 'PUT', body: JSON.stringify(body), keepalive: true }),
  forgetWatchProgress: (kind: WatchKind, tmdbId: number) => del<null>(`/watch/progress/${kind}/${tmdbId}`),
  // One episode marked watched (saved as played to its end) or not watched again.
  setEpisodeWatched: (tmdbId: number, season: number, episode: number, runtimeMin: number | undefined, on: boolean) => {
    const secs = Math.max((runtimeMin ?? 0) * 60, 60)
    return on
      ? put<null>('/watch/progress', { kind: 'tv', tmdbId, season, episode, position: secs, duration: secs })
      : del<null>(`/watch/progress/tv/${tmdbId}?season=${season}&episode=${episode}`)
  },
  // Off Continue Watching (where you were is kept; watching again brings it back).
  hideFromContinue: (kind: WatchKind, tmdbId: number) => del<null>(`/watch/continue/${kind}/${tmdbId}`),
  // Phone alerts (web push): Cue's key, turning them on and off for this
  // device, and a test alert.
  pushKey: () => get<{ key: string }>('/push/key'),
  pushSubscribe: (endpoint: string) => post<null>('/push/subscribe', { endpoint }),
  pushUnsubscribe: (endpoint: string) => post<null>('/push/unsubscribe', { endpoint }),
  pushTest: () => post<null>('/push/test', {}),
  // Send to TV: the household's TVs with Cue open, playing a title on one,
  // and its remote.
  screens: () => get<Screen[]>('/screens'),
  screenPlay: (id: string, t: { kind: WatchKind; tmdbId: number; season?: number; episode?: number }) =>
    post<null>(`/screens/${encodeURIComponent(id)}/play`, t),
  screenControl: (id: string, action: RemoteAction, pos = 0) => post<null>(`/screens/${encodeURIComponent(id)}/control`, { action, pos }),
  // This version is the wrong video for the title: never offered for it again.
  markWrongVersion: (t: { kind: WatchKind; tmdbId: number; season: number; episode: number; release: string }) => post<null>('/play/wrong', t),
  // Coming soon: films not out to stream yet, soonest first.
  comingSoon: () => get<WatchCard[]>('/watch/coming-soon'),
  // This week: the next episodes of shows this profile follows, by day.
  thisWeek: () => get<WeekEpisode[]>('/watch/this-week'),
  watchPerson: (id: number) => get<WatchPersonPage>(`/watch/person/${id}`),
  // Which of a person's titles are in Cue already (library or your services): "movie-603".
  watchPersonInCue: (id: number) => get<{ keys: string[] }>(`/watch/person/${id}/in-cue`),
  // Ask Cue: whether it's set up, and a turn of the conversation.
  askStatus: () => get<{ ready: boolean }>('/watch/ask'),
  ask: (messages: { role: 'user' | 'assistant'; text: string }[]) =>
    post<{
      reply: string
      heading?: string
      cards: WatchCard[]
      play?: { kind: WatchKind; tmdbId: number; season?: number; episode?: number }
      open?: { kind: WatchKind; tmdbId: number }
    }>('/watch/ask', { messages }),
  // A Top 10 for any service, country, genre or decade.
  // Browse: services, collections, film series (/watch/browse).
  browse: () => get<BrowseHome>('/watch/browse'),
  trailerMixes: () => get<{ mixes: TrailerMix[] }>('/watch/trailers'),
  trailerFeed: (mix: string) => get<{ items: TrailerItem[] }>(`/watch/trailers/${encodeURIComponent(mix)}`),
  browseService: (key: string) => get<{ key: string; name: string; logo?: string; rows: { key: string; title: string; items: WatchCard[] }[] }>(`/watch/browse/service/${encodeURIComponent(key)}`),
  browseCollection: (key: string) => get<{ key: string; title: string; blurb: string; items: WatchCard[] }>(`/watch/browse/collection/${encodeURIComponent(key)}`),
  browseFranchise: (id: number) => get<{ id: number; name: string; overview: string; poster?: string; backdrop?: string; items: WatchCard[] }>(`/watch/browse/franchise/${id}`),
  watchTop: (q: { kind?: string; service?: string; country?: string; genre?: string; decade?: number }) =>
    get<{ title: string; items: WatchCard[]; services: { key: string; name: string; logo?: string }[]; genres: string[]; countries: Record<string, string> }>(
      `/watch/top?${new URLSearchParams(Object.entries(q).filter(([, v]) => v !== undefined && v !== '' && v !== 0).map(([k, v]) => [k, String(v)])).toString()}`,
    ),
  // A genre's most popular films or shows (Search's genre tiles).
  watchGenre: (kind: WatchKind, genre: number) => get<WatchCard[]>(`/watch/genre?kind=${kind}&genre=${genre}`),
  // Report a problem with a title; the owner answers.
  addReport: (r: {
    kind: WatchKind
    tmdbId: number
    season?: number
    episode?: number
    title: string
    release?: string
    problem: ReportProblem
    note?: string
  }) => post<WatchReport>('/reports', r),
  reports: () => get<{ reports: WatchReport[]; open: number; owner: boolean }>('/reports'),
  reportNews: () => get<WatchReport[]>('/reports/news'),
  resolveReport: (id: number, status: 'fixed' | 'wontfix', reply: string, wrongVideo = false) =>
    post<WatchReport>(`/reports/${id}/resolve`, { status, reply, wrongVideo }),
  // Tell this profile when a title is out to stream (or stop).
  setRemind: (kind: WatchKind, tmdbId: number, on: boolean) =>
    on ? put<{ reminding: boolean }>(`/watch/remind/${kind}/${tmdbId}`, {}) : del<{ reminding: boolean }>(`/watch/remind/${kind}/${tmdbId}`),
  // Tell this profile when an episode can be watched here (or stop).
  setEpisodeNotify: (tmdbId: number, season: number, episode: number, on: boolean) =>
    on
      ? put<{ notify: boolean }>(`/watch/notify/tv/${tmdbId}/${season}/${episode}`, {})
      : del<{ notify: boolean }>(`/watch/notify/tv/${tmdbId}/${season}/${episode}`),
  // This profile's thumb on a title: up, down ("Not for me": off Home) or none.
  setThumb: (kind: WatchKind, tmdbId: number, thumb: '' | 'up' | 'down') => put<{ thumb: string }>(`/watch/thumb/${kind}/${tmdbId}`, { thumb }),
  addToWatchList: (kind: WatchKind, tmdbId: number) => put<null>(`/watch/list/${kind}/${tmdbId}`),
  removeFromWatchList: (kind: WatchKind, tmdbId: number) => del<null>(`/watch/list/${kind}/${tmdbId}`),
  // This profile's own collections; with a title, which of them have it.
  collections: (title?: { kind: WatchKind; tmdbId: number }) =>
    get<WatchCollection[]>('/watch/collections' + (title ? `?kind=${title.kind}&tmdbId=${title.tmdbId}` : '')),
  collection: (id: number) => get<WatchCollection>(`/watch/collections/${id}`),
  createCollection: (body: { name?: string; view?: CollectionView; add?: { kind: WatchKind; tmdbId: number } }) =>
    post<WatchCollection>('/watch/collections', body),
  updateCollection: (id: number, body: { name?: string; onHome?: boolean; pinned?: boolean }) => put<WatchCollection>(`/watch/collections/${id}`, body),
  deleteCollection: (id: number) => del<null>(`/watch/collections/${id}`),
  setInCollection: (id: number, kind: WatchKind, tmdbId: number, on: boolean) =>
    on ? put<{ has: boolean }>(`/watch/collections/${id}/titles/${kind}/${tmdbId}`, {}) : del<{ has: boolean }>(`/watch/collections/${id}/titles/${kind}/${tmdbId}`),
  streamAddons: () => get<StreamAddon[]>('/settings/stream-addons'),
  addStreamAddon: (url: string) => post<StreamAddon[]>('/settings/stream-addons', { url }),
  removeStreamAddon: (index: number) => del<StreamAddon[]>(`/settings/stream-addons/${index}`),
  watchProfiles: () => get<WatchProfiles>('/profiles'),
  selectWatchProfile: (id: number, pin = '') => post<{ token: string; profile: WatchProfile }>(`/profiles/${id}/select`, { pin }),
  addWatchProfile: (name: string, avatar: string) => post<WatchProfile>('/profiles', { name, avatar }),
  updateWatchProfile: (id: number, body: { name?: string; avatar?: string; pin?: string; maxRating?: string }) =>
    put<{ profile: WatchProfile; token?: string }>(`/profiles/${id}`, body),
  removeWatchProfile: (id: number) => del<null>(`/profiles/${id}`),
  streamingSetup: () => get<{ movieInfo: boolean; streams: boolean; liveTV: boolean }>('/settings/streaming/setup'),
  streamingSettings: () => get<StreamingSettings>('/settings/streaming'),
  putStreamingSettings: (body: Partial<StreamingSettings>) => put<StreamingSettings>('/settings/streaming', body),
  liveChannels: () => get<LiveChannels>('/live/channels'),
  liveGuide: (ids: string[], from: number, hours: number) =>
    get<LiveGuide>(`/live/guide?ids=${encodeURIComponent(ids.join(','))}&from=${Math.floor(from / 1000)}&hours=${hours}`),
  // Hides a channel from every list (it waits under Hidden), or shows it again.
  setLiveHidden: (id: string, on: boolean) =>
    on ? put<null>(`/live/hidden/${encodeURIComponent(id)}`) : del<null>(`/live/hidden/${encodeURIComponent(id)}`),
  // The profile's Favourites in the order given.
  setLiveFavoriteOrder: (ids: string[]) => put<null>('/live/favorites-order', { ids }),
  setLiveFavorite: (id: string, on: boolean) =>
    on ? put<{ favorite: boolean }>(`/live/favorites/${encodeURIComponent(id)}`) : del<{ favorite: boolean }>(`/live/favorites/${encodeURIComponent(id)}`),
  // Sports on Live TV: games on now and in the next day, the next big game
  // first. From ESPN (scores, teams, networks) or, failing that, the guide.
  liveSports: () => get<SportsAnswer>('/live/sports'),
  sportsTeams: (league?: string) =>
    get<{ mine: FavoriteTeam[]; leagues: { key: string; name: string }[]; teams?: SportsTeam[] }>(`/live/sports/teams${league ? `?league=${league}` : ''}`),
  followTeam: (league: string, t: SportsTeam, on: boolean) =>
    on
      ? put<{ mine: FavoriteTeam[] }>(`/live/sports/teams/${league}/${encodeURIComponent(t.id)}`, { name: t.name, logo: t.logo })
      : del<{ mine: FavoriteTeam[] }>(`/live/sports/teams/${league}/${encodeURIComponent(t.id)}`),
  liveSearch: (q: string) => get<{ hits: LiveHit[]; guideReady?: boolean }>(`/live/search?q=${encodeURIComponent(q)}`),
  // The server's copy of a live channel, for pausing and going back
  // (viewer: this player's own id, so changing channel stops the old copy).
  liveTimeshift: (path: string, viewer: string, signal?: AbortSignal) =>
    request<{ url: string; minutes: number }>(`${path.replace(/^\/api/, '')}?v=${encodeURIComponent(viewer)}`, { signal }),
  leaveTimeshift: (viewer: string) => del<null>(`/live/timeshift?v=${encodeURIComponent(viewer)}`),
  saveTimeshift: (minutes: number) => put<{ minutes: number; available: boolean }>('/settings/iptv/timeshift', { minutes }),
  liveCatchup: (id: string, start: number, stop: number, signal?: AbortSignal) =>
    request<LivePlay>(`/live/catchup/${encodeURIComponent(id)}?start=${Math.floor(start / 1000)}&stop=${Math.floor(stop / 1000)}`, { signal }),
  liveReminders: () => get<LiveReminder[]>('/live/reminders'),
  liveRecordings: () => get<LiveRecording[]>('/live/recordings'),
  addLiveRecording: (r: { channelId: string; start: string; stop: string; title: string; earlyMin?: number; lateMin?: number }) =>
    put<LiveRecording>('/live/recordings', r),
  livePlanner: () => get<LivePlanner>('/live/planner'),
  addRecordingRule: (
    r:
      | { kind: 'show'; title: string; channelId?: string; anyChannel?: boolean; earlyMin?: number; lateMin?: number }
      | { kind: 'slot'; channelId: string; days: number; time: string; minutes: number; tz?: string; title?: string; earlyMin?: number; lateMin?: number },
  ) => put<RecordingRule>('/live/recording-rules', r),
  removeRecordingRule: (id: number) => del<null>(`/live/recording-rules/${id}`),
  removeLiveRecording: (id: number) => del<null>(`/live/recordings/${id}`),
  playLiveRecording: (id: number) =>
    get<{ url: string; title: string; channel: string; start: string; convert?: string }>(`/live/recordings/${id}/play`),
  liveFollows: () => get<string[]>('/live/follows'),
  followLive: (phrase: string) => put<null>('/live/follows', { phrase }),
  unfollowLive: (phrase: string) => request<null>('/live/follows', { method: 'DELETE', body: JSON.stringify({ phrase }) }),
  addLiveReminder: (r: { channelId: string; start: string; stop: string; title: string; switch?: boolean }) => put<null>('/live/reminders', r),
  removeLiveReminder: (channelId: string, start: string) =>
    del<null>(`/live/reminders?channel=${encodeURIComponent(channelId)}&start=${encodeURIComponent(new Date(start).toISOString().replace(/\.\d{3}Z$/, 'Z'))}`),
  livePlay: (id: string, signal?: AbortSignal) => request<LivePlay>(`/live/play/${encodeURIComponent(id)}`, { signal }),
  getIPTV: () => get<IPTVSettings>('/settings/iptv'),
  // Live TV, this profile's own: lists, names, the front's picks.
  livePicks: () => get<{ tonight: LiveHit[]; forYou: LiveHit[] }>(`/live/picks?tz=${-new Date().getTimezoneOffset()}`),
  createLiveList: (name: string, items: string[] = []) => post<LiveList>('/live/lists', { name, items }),
  updateLiveList: (id: number, body: { name?: string; items?: string[] }) => put<null>(`/live/lists/${id}`, body),
  deleteLiveList: (id: number) => del<null>(`/live/lists/${id}`),
  renameChannel: (id: string, name: string) => put<null>(`/live/channels/${encodeURIComponent(id)}/name`, { name }),
  // Extra TV guides and matching a channel's guide by hand (the owner).
  guideSetup: () => get<GuideSetup>('/live/guide-setup'),
  saveGuideSources: (sources: string[]) => put<GuideSetup>('/live/guide-setup', { sources }),
  guideChannels: (q: string) => get<{ key: string; name: string; source: string }[]>(`/live/guide-channels?q=${encodeURIComponent(q)}`),
  matchGuide: (id: string, key: string) => put<null>(`/live/channels/${encodeURIComponent(id)}/guide`, { key }),
  putIPTV: (body: { server: string; username?: string; password?: string }) => put<IPTVSettings>('/settings/iptv', body),
  getOMDb: () => get<{ set: boolean }>('/settings/omdb'),
  putOMDb: (apiKey: string) => put<{ set: boolean }>('/settings/omdb', { apiKey }),
  // Where a conversion asked to start at t really begins (a copied picture
  // starts at the keyframe before t, the sound with it). stream is the
  // conversion's address (stream or HLS).
  convertStart: (stream: string, t: number, signal?: AbortSignal) => {
    const q = stream.includes('?') ? stream.slice(stream.indexOf('?') + 1) : ''
    const hls = stream.includes('/convert/hls') ? '&hls=1' : ''
    return request<{ start: number }>(`/play/convert/start?${q}&t=${t.toFixed(2)}${hls}`, { signal }).then((r) => r.start)
  },
  convertProbe: (token: string, signal?: AbortSignal) =>
    request<{ duration: number; copyVideo: boolean; stream: string; hls: string; hevc?: boolean }>(`/play/convert?u=${encodeURIComponent(token)}`, { signal })
      // Safari plays a stream being made only as HLS, and plays HEVC itself
      // (so that picture is copied, not remade).
      .then((p) => (safari() ? { ...p, stream: p.hls, copyVideo: p.copyVideo || !!p.hevc } : p)),
  saveProfileTheme: (t: WatchTheme) => put<WatchTheme>('/profile/theme', t),
  streamPrefs: () => get<StreamPrefs>('/profile/streaming'),
  saveStreamPrefs: (p: StreamPrefs) => put<StreamPrefs>('/profile/streaming', p),
  getYouTube: () => get<{ set: boolean }>('/settings/youtube'),
  putYouTube: (apiKey: string) => put<{ set: boolean }>('/settings/youtube', { apiKey }),
  watchLogo: (kind: 'movie' | 'tv', tmdbId: number) => get<{ url: string }>(`/watch/logo/${kind}/${tmdbId}`),
  watchExtras: (kind: 'movie' | 'tv', tmdbId: number, signal?: AbortSignal) => request<WatchExtras>(`/watch/extras/${kind}/${tmdbId}`, { signal }),
  watchYear: (year?: number) => get<WatchYear>(`/watch/year${year ? `?year=${year}` : ''}`),
  // A title's preview clip: its address once made, or pending (ask again
  // shortly), or none. ready=true only looks (nothing is made).
  watchPreview: (kind: WatchKind, tmdbId: number, season?: number, episode?: number, ready?: boolean, signal?: AbortSignal) =>
    request<{ url?: string; pending?: boolean; none?: boolean }>(
      `/watch/preview/${kind}/${tmdbId}?${new URLSearchParams({ season: String(season ?? 1), episode: String(episode ?? 1), ...(ready ? { ready: '1' } : {}) })}`,
      { signal },
    ),
  // Searching on the TV from a phone (the TV's Search shows the code).
  // A TV's sign-in code, confirmed from this (signed-in) phone: the TV is signed in as this account.
  approveTVLink: (code: string) => post<{ ok: boolean }>('/auth/tv-link/approve', { code }),
  sendRemoteSearch: (code: string, q: string) => put<{ q: string; seq: number }>(`/watch/remote/${encodeURIComponent(code)}`, { q }),
  watchProviders: (kind: 'movie' | 'tv', tmdbId: number) =>
    get<WatchProviders>(`/watch/providers/${kind}/${tmdbId}?region=${userRegion()}`),
  playMovie: (id: number, option = 1, fresh = false) => get<PlayAnswer>(`/play/movies/${id}?option=${option}${fresh ? '&fresh=1' : ''}`),
  playEpisode: (seriesId: number, season: number, episode: number, option = 1, fresh = false) =>
    get<PlayAnswer>(`/play/series/${seriesId}/${season}/${episode}?option=${option}${fresh ? '&fresh=1' : ''}`),
  getPremiumize: () => get<PremiumizeState>('/settings/premiumize'),
  putPremiumize: (body: { apiKey?: string; useFor?: PremiumizeUseFor }) => put<PremiumizeState>('/settings/premiumize', body),
  bookWork: (key: string) => get<BookWork>(`/book-works/${encodeURIComponent(key)}`),
  bookImportStatus: () => get<BookImportState>('/books/import'),
  startBookImport: (format?: BookFormat) => post<BookImportState>('/books/import', { format: format ?? '' }),
  bookSubjects: () => get<{ label: string; subject: string }[]>('/books/subjects'),
  addBook: (data: { olKey: string; title: string; author: string; authorKey?: string; year?: number; coverId?: number; ebook: boolean; audiobook: boolean; searchNow?: boolean }) =>
    post<Book | Requested>('/books', data),
  setBookWanted: (id: number, format: BookFormat, wanted: boolean) => put<Book>(`/books/${id}/want`, { format, wanted }),
  deleteBook: (id: number, deleteFiles: boolean) => del<null>(`/books/${id}?deleteFiles=${deleteFiles}`),
  bookReleases: (id: number, format: BookFormat) => get<SearchResult[]>(`/books/${id}/releases?format=${format}`),
  grabBook: (id: number, data: { format: BookFormat; releaseTitle: string; downloadUrl: string; sizeBytes: number; protocol?: 'usenet' | 'torrent' }) =>
    post<{ queueId: number }>(`/books/${id}/grab`, data),
  searchNowBook: (id: number, format: BookFormat) => post<{ grabbed: number; message: string }>(`/books/${id}/search?format=${format}`),
  listArtists: () => get<MusicArtist[]>('/music/artists'),
  getArtist: (id: number) => get<MusicArtist>(`/music/artists/${id}`),
  addArtist: (data: { mbid: string; monitor?: MusicMonitor; profileId?: number; searchNow?: boolean; albumMbid?: string; albumTitle?: string }) => post<MusicArtist | Requested>('/music/artists', data),
  updateArtist: (id: number, changes: { monitored?: boolean; profileId?: number }) => put<MusicArtist>(`/music/artists/${id}`, changes),
  deleteArtist: (id: number, deleteFiles: boolean) => del<null>(`/music/artists/${id}?deleteFiles=${deleteFiles}`),
  getAlbum: (id: number) => get<MusicAlbum>(`/music/albums/${id}`),
  setAlbumMonitored: (id: number, monitored: boolean) => put<null>(`/music/albums/${id}/monitored`, { monitored }),
  albumSearch: (id: number) => post<SearchAnswer<MusicRelease>>(`/music/albums/${id}/search?detail=1`),
  grabAlbum: (id: number, data: { releaseTitle: string; downloadUrl: string; sizeBytes: number; protocol?: 'usenet' | 'torrent' }) =>
    post<{ queueId: number }>(`/music/albums/${id}/grab`, data),
  searchNowAlbum: (id: number) => post<{ grabbed: number; message: string }>(`/music/albums/${id}/search-now`),
  albumFiles: (id: number) => get<{ folder: string; files: TitleFile[] }>(`/music/albums/${id}/files`),
  albumStreamUrl: (id: number, path: string) => `/api/files/stream?album=${id}&path=${encodeURIComponent(path)}`,
  albumEvents: (id: number) => get<TitleEvent[]>(`/music/albums/${id}/events`),
  musicWanted: (kind: 'missing' | 'cutoff') => get<MusicWanted[]>(`/music/wanted?kind=${kind}`),
  startMusicScan: () => post<{ id: string }>('/music/import/scan'),
  musicScan: (id: string) => get<MusicImportJob>(`/music/import/scan/${id}`),

  searchTV: (q: string) => get<DiscoverMovie[]>(`/tv/search?q=${encodeURIComponent(q)}`),
  listSeries: () => request<Series[]>('/series', { cache: 'no-cache' }),
  getSeries: (id: number) => get<SeriesDetail>(`/series/${id}`),
  addSeries: (tmdbId: number, options: AddSeriesOptions = {}) => post<Series | Requested>('/series', { tmdbId, ...options }),
  refreshSeries: (id: number) => post<Series>(`/series/${id}/refresh`),
  deleteSeries: (id: number, deleteFiles = false) => del<null>(`/series/${id}?deleteFiles=${deleteFiles}`),
  seriesSearch: (id: number, season: number, episode?: number) =>
    get<SearchAnswer<SearchResult>>(`/series/${id}/search?detail=1&season=${season}${episode ? `&episode=${episode}` : ''}`),
  grabSeries: (id: number, data: { releaseTitle: string; downloadUrl: string; sizeBytes: number; protocol?: 'usenet' | 'torrent'; season?: number; episode?: number }) =>
    post<{ queueId: number }>(`/series/${id}/grab`, data),

  discoverTrending: () => get<DiscoverMovie[]>('/discover/trending'),
  discoverPopular: () => get<DiscoverMovie[]>('/discover/popular'),
  discoverTrendingTV: () => get<DiscoverMovie[]>('/discover/tv/trending'),
  discoverPopularTV: () => get<DiscoverMovie[]>('/discover/tv/popular'),
  importList: (listUrl: string) => get<DiscoverMovie[]>(`/discover/import-list?url=${encodeURIComponent(listUrl)}`),
  discoverForYou: () => get<DiscoverMovie[]>('/discover/for-you'),
  listMediaServers: () => get<MediaServer[]>('/media-servers'),
  createMediaServer: (data: MediaServerInput) => post<MediaServer>('/media-servers', data),
  updateMediaServer: (id: number, data: Partial<MediaServerInput>) => put<MediaServer>(`/media-servers/${id}`, data),
  deleteMediaServer: (id: number) => del<null>(`/media-servers/${id}`),
  testMediaServerConfig: (data: MediaServerInput & { id?: number }) => post<MediaServerTest>('/media-servers/test', data),
  testMediaServer: (id: number) => post<MediaServerTest>(`/media-servers/${id}/test`),
  refreshMediaServer: (id: number) => post<{ ok: boolean; error?: string }>(`/media-servers/${id}/refresh`),
  discoverMediaServers: (subnets?: string[]) => post<{ found: FoundMediaServer[]; scanned: string[]; note?: string }>('/media-servers/discover', subnets && subnets.length ? { subnets } : {}),
  plexPin: () => post<{ pinId: number; code: string; authUrl: string; expiresIn: number }>('/media-servers/plex/pin'),
  plexPinStatus: (pinId: number) => get<PlexPinState>(`/media-servers/plex/pin/${pinId}`),
  plexPinAdd: (pinId: number, machineIdentifier: string, uri?: string) => post<MediaServer>(`/media-servers/plex/pin/${pinId}/add`, { machineIdentifier, uri }),
  jellyfinQuickConnect: (baseUrl: string) => post<{ id: string; code: string; expiresIn: number }>('/media-servers/jellyfin/quickconnect', { baseUrl }),
  jellyfinQuickConnectStatus: (id: string) => get<QuickConnectState>(`/media-servers/jellyfin/quickconnect/${id}`),
  mediaServerLogin: (data: { kind: 'jellyfin' | 'emby'; baseUrl: string; username: string; password: string }) => post<MediaServer>('/media-servers/login', data),
  watchLinks: (tmdbId: number, kind: 'movie' | 'tv') => get<WatchLink[]>(`/media-servers/links?tmdbId=${tmdbId}&kind=${kind}`),
  mediaServerHomes: () => get<WatchLink[]>('/media-servers/links'),
  migratePreview: (req: MigrateRequest) => post<MigratePreview>('/migrate/preview', req),
  migrateRun: (req: MigrateRequest) => post<MigrateStatus>('/migrate/run', req),
  migrateStatus: () => get<MigrateStatus>('/migrate/status'),
  systemStats: () => get<SystemStats>('/system/stats'),
  diagnostics: () => get<Diagnostics>('/system/diagnostics'),
  problems: (query = '') => get<ProblemList>(`/system/problems${query}`),
  problemCounts: () => get<{ counts: ProblemCounts }>('/system/problems?summary=1').then((r) => r.counts),
  markProblemsRead: (req: { ids?: number[]; all?: boolean }) => post<{ marked: number; counts: ProblemCounts }>('/system/problems/read', req),
  setNotifyOnProblems: (enabled: boolean) => put<{ notifyOnProblems: boolean }>('/system/problems/notify', { enabled }),
  crashes: () => get<CrashList>('/system/crashes'),
  // How smoothly the TV apps draw, per TV and screen (last week).
  smoothness: () => get<Smoothness>('/system/smoothness'),
  setCrashFixed: (id: number, fixed: boolean) => post<Crash>(`/system/crashes/${id}/fixed`, { fixed }),
  deleteCrash: (id: number) => del<void>(`/system/crashes/${id}`),
  setCrashAlerts: (enabled: boolean) => put<{ alerts: boolean }>('/system/crashes/alerts', { enabled }),
  flareSolverrStatus: () => get<FlareSolverrStatus>('/flaresolverr/status'),
  cleanupReport: () => get<CleanupReport>('/system/cleanup'),
  runCleanup: () => post<{ removedBytes: number; removed?: unknown[]; prunedQueueItems?: number; prunedActivity?: number; errors?: unknown }>('/system/cleanup'),
  updateState: () => get<UpdateState>('/system/update'),
  updateLatest: () => get<UpdateNotice>('/system/update/latest'),
  updateCheck: () => post<UpdateNotice>('/system/update/check'),
  updateInstall: () => post<UpdateNotice>('/system/update/install'),
  updateInstallStatus: () => get<UpdateNotice>('/system/update/install'),
  removeUpdate: (restart = false) => del<{ removed: string; image: string; runningPushed: boolean; restarting: boolean; restartNeeded: boolean }>(`/system/update${restart ? '?restart=true' : ''}`),
  systemOptions: () => get<SystemOptions>('/system/options'),
  putSystemOptions: (o: Partial<SystemOptions>) => put<SystemOptions>('/system/options', o),
  getProxySignIn: () => get<ProxySignIn>('/auth/proxy-signin'),
  getScripts: () => get<ScriptsState>('/scripts'),
  putScripts: (body: { script: string; timeoutSec: number }) => put<ScriptsState>('/scripts', body),
  testScript: () => post<ScriptRun>('/scripts/test', {}),
  watchedSettings: () => get<WatchedSettings>('/watched/settings'),
  putWatchedSettings: (body: { sync?: boolean; cleanup?: CleanupRules }) => put<WatchedSettings>('/watched/settings', body),
  syncWatched: () => post<WatchedStatus>('/watched/sync', {}),
  cleanupPreview: (rules: CleanupRules) => get<{ items: LibraryCleanupItem[]; limit: number }>(`/watched/cleanup/preview?${new URLSearchParams({ rules: JSON.stringify(rules) })}`),
  runLibraryCleanup: () => post<{ removed: LibraryCleanupItem[]; failed: LibraryCleanupItem[]; more: number }>('/watched/cleanup/run', {}),
  watched: () => get<{ movies: Record<string, WatchedTitle>; series: Record<string, WatchedTitle> }>('/watched'),
  putProxySignIn: (header: string, addresses: string) => put<ProxySignIn>('/auth/proxy-signin', { header, addresses }),
  restartApp: (safe = false) => post<{ ok: boolean; restarting: boolean; safe: boolean }>(`/system/restart${safe ? '?safe=true' : ''}`),
  shutdownApp: () => post<{ ok: boolean }>('/system/shutdown'),
  movieEvents: (id: number) => get<TitleEvent[]>(`/movies/${id}/events`),
  seriesEvents: (id: number) => get<TitleEvent[]>(`/series/${id}/events`),
  movieFiles: (id: number) => get<{ folder: string; files: TitleFile[] }>(`/movies/${id}/files`),
  seriesFiles: (id: number) => get<{ folder: string; files: TitleFile[] }>(`/series/${id}/files`),
  streamUrl: (kind: 'movie' | 'series', id: number, path: string) => `/api/files/stream?${kind}=${id}&path=${encodeURIComponent(path)}`,
  discoverList: (kind: 'movie' | 'tv', list: 'trending' | 'popular' | 'upcoming' | 'similar', page = 1, older = false) =>
    get<{ page: number; totalPages: number; totalResults?: number; results: DiscoverMovie[] }>(
      `/discover/list?kind=${kind}&list=${list}&page=${page}${older ? '&older=true' : ''}`,
    ),
  discoverGenres: (kind: 'movie' | 'tv') => get<{ id: number; name: string }[]>(`/discover/genres?kind=${kind}`),
  discoverBrowse: (q: { kind: 'movie' | 'tv'; genre?: string; yearFrom?: string; yearTo?: string; sort?: string; page?: number }) =>
    get<{ page: number; totalPages: number; results: DiscoverMovie[] }>(
      `/discover/browse?${new URLSearchParams(Object.entries(q).filter(([, v]) => v !== undefined && v !== '').map(([k, v]) => [k, String(v)])).toString()}`,
    ),

  listVPNConfigs: () => get<VPNConfig[]>('/vpn/configs'),
  createVPNConfig: (data: {
    label: string
    provider?: string
    privateKey: string
    peerPublicKey: string
    presharedKey?: string
    endpoint: string
    allowedIps?: string[]
    localAddresses: string[]
    dns?: string[]
  }) => post<VPNConfig>('/vpn/configs', data),
  deleteVPNConfig: (id: number) => del<null>(`/vpn/configs/${id}`),
  activateVPNConfig: (id: number) => post<null>(`/vpn/configs/${id}/activate`),
  deactivateVPN: () => post<null>('/vpn/deactivate'),
  vpnEgressIp: () => get<{ ip: string }>('/vpn/egress-ip'),
  vpnStatus: () => get<VPNStatus>('/vpn/status'),

  listNotificationTargets: () => get<NotificationTarget[]>('/notifications'),
  createNotificationTarget: (data: Record<string, unknown>) => post<NotificationTarget>('/notifications', data),
  updateNotificationTarget: (id: number, data: Record<string, unknown>) => put<NotificationTarget>(`/notifications/${id}`, data),
  notificationTypes: () => get<NotifyType[]>('/notifications/types'),
  testNotification: (data: Record<string, unknown>) => post<{ sent: boolean; error?: string; steps?: NotifyTestStep[] }>('/notifications/test', data),
  monitorStatus: () => get<MonitorStatus[]>('/monitor/status'),
  runMonitor: () => post<null>('/monitor/run'),
  deleteNotificationTarget: (id: number) => del<null>(`/notifications/${id}`),

  calendar: () => get<CalendarEntry[]>('/calendar'),

  scanLibrary: (path: string, kind: 'movie' | 'tv') => post<{ jobId: string }>('/library/scan', { path, kind }),
  getScan: (id: string) => get<ImportJob>(`/library/scan/${id}`),
  runImport: (jobId: string, selections: { key: string; tmdbId: number; title?: string; year?: number }[], options: ImportOptions) =>
    post<{ jobId: string; batchId: number }>('/library/import', { jobId, selections, ...options }),
  importActive: () => get<ImportActive>('/library/import/active'),
  importBatch: (id: number) => get<ImportBatchDetail>(`/library/import/batches/${id}`),
  dismissImportBatch: (id: number) => post<null>(`/library/import/batches/${id}/dismiss`),
  // Start monitoring exactly the titles one import added (watch), and/or make the missing episodes of its shows wanted (missing).
  watchImport: (id: number, what: { watch?: boolean; missing?: boolean }) =>
    post<{ movies: number; shows: number; message: string }>(`/library/import/batches/${id}/watch`, what),
  setMovieNoUpgrade: (id: number, noUpgrade: boolean) => put<null>(`/movies/${id}/no-upgrade`, { noUpgrade }),
  setSeriesNoUpgrade: (id: number, noUpgrade: boolean) => put<null>(`/series/${id}/no-upgrade`, { noUpgrade }),
  bulkMonitored: (items: BulkTitle[], monitored: boolean) => put<BulkResult>('/library/bulk/monitored', { items, monitored }),
  bulkNoUpgrade: (items: BulkTitle[], noUpgrade: boolean) => put<BulkResult>('/library/bulk/no-upgrade', { items, noUpgrade }),
  listTags: () => get<{ name: string; movies: number; shows: number }[]>('/tags'),
  titleTags: (kind: 'movie' | 'tv', id: number) => get<{ tags?: string[] }>(kind === 'movie' ? `/movies/${id}` : `/series/${id}`).then((t) => t.tags ?? []),
  setTitleTags: (kind: 'movie' | 'tv', id: number, tags: string[]) => put<{ tags: string[] }>(kind === 'movie' ? `/movies/${id}/tags` : `/series/${id}/tags`, { tags }),
  bulkTags: (items: BulkTitle[], add: string[], remove: string[]) => put<BulkResult>('/library/bulk/tags', { items, add, remove }),
  bulkProfile: (items: BulkTitle[], profileId: number) => put<BulkResult>('/library/bulk/profile', { items, profileId }),
  bulkSources: (items: BulkTitle[], sources: SourcePref) => put<BulkResult>('/library/bulk/sources', { items, sources }),
  bulkSearchNow: (items: BulkTitle[]) => post<BulkSearchResult>('/library/bulk/search-now', { items }),
  // deleteFiles is sent every time and is false unless the person ticked it.
  bulkRemove: (items: BulkTitle[], deleteFiles: boolean) => post<BulkResult>('/library/bulk/remove', { items, deleteFiles }),
  bulkArtistFollow: (ids: number[], monitored: boolean) => put<BulkResult>('/music/bulk/follow', { ids, monitored }),
  bulkArtistProfile: (ids: number[], profileId: number) => put<BulkResult>('/music/bulk/profile', { ids, profileId }),
  bulkArtistRemove: (ids: number[], deleteFiles: boolean) => post<BulkResult>('/music/bulk/remove', { ids, deleteFiles }),
  tmdbSearch: (kind: 'movie' | 'tv', q: string) =>
    get<ImportCandidate[]>(`/tmdb/search?kind=${kind}&q=${encodeURIComponent(q)}`),

  testService: (data: { service: 'tmdb' | 'opensubtitles' | 'trakt' | 'anthropic'; key?: string; username?: string; password?: string }) =>
    post<{ ok: boolean; message: string }>('/settings/test-service', data),
  createFolder: (path: string) => post<FolderCheck>('/settings/folder-create', { path }),
  folderCheck: (path: string) => get<FolderCheck>(`/settings/folder-check?path=${encodeURIComponent(path)}`),
  health: () => get<{ items: HealthItem[] }>('/health'),
  modules: () => get<ModulesAnswer>('/modules'),
  setModules: (changes: Partial<Record<ModuleKey, boolean>>) => put<Modules>('/modules', changes),
  dashboard: () => get<DashboardData>('/dashboard'),

  filesystemCheck: (a: string, b: string) =>
    get<{ sameFilesystem: boolean; supported: boolean; error?: string }>(
      `/settings/filesystem-check?a=${encodeURIComponent(a)}&b=${encodeURIComponent(b)}`,
    ),

  namingPreview: (preset: string, format?: string, kind: 'movie' | 'tv' = 'movie') =>
    get<{ folder: string; filename: string; problem?: string }>(
      `/settings/naming-preview?preset=${encodeURIComponent(preset)}&kind=${kind}${format ? `&format=${encodeURIComponent(format)}` : ''}`,
    ),

  namingTokens: () => get<NamingTokens>('/settings/naming-tokens'),
}

export interface FlareSolverrStatus {
  bundled: boolean
  configured: boolean
  running: boolean
  version?: string
}

// How smoothly the TV apps draw on the household's TVs, per screen.
export type SmoothnessScreen = { screen: string; frames: number; jankyPct: number; p50ms: number; p90ms: number; p99ms: number }
export type SmoothnessDevice = { device: string; app: string; version: string; lastAt: string; screens: SmoothnessScreen[] }
export type Smoothness = { days: number; devices: SmoothnessDevice[]; text: string }
