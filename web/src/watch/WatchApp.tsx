import { useEffect, useLayoutEffect, useRef, useState, type ReactNode } from 'react'
import { Link, Navigate, NavLink, Route, Routes, useLocation, useNavigate, useNavigationType, useSearchParams } from 'react-router-dom'
import CueWordmark from '../components/CueWordmark'
import Screensaver from './Screensaver'
import PinnedScore from './PinnedScore'
import TVRemote from './TVRemote'
import ComingSoon from './ComingSoon'
import Tour from './Tour'
import SettingsPage from './SettingsPage'
import { PartyJoin } from './party'
import { AccountPrefsProvider } from './prefs'
import YearPage from './YearPage'
import RemoteSearch from './RemoteSearch'
import LinkTV from './LinkTV'
import Icon from '../components/Icon'
import Home from './Home'
import MyList from './MyList'
import SearchPage from './SearchPage'
import TitlePage from './TitlePage'
import PlayerPage from './PlayerPage'
import LivePage from './LivePage'
import LivePlayer from './LivePlayer'
import ManageProfiles from './ManageProfiles'
import ThemePage from './ThemePage'
import StreamingPage from './StreamingPage'
import RecordingPlayer from './RecordingPlayer'
import { applyTheme, savedTheme } from './theme'
import WhoIsWatching from './WhoIsWatching'
import { Avatar, ProfilesProvider, useProfiles } from './profiles'
import { RemindersProvider } from './reminders'
import { useModules } from '../ModulesContext'
import { useAuth } from '../AuthContext'
import AllMenu from './AllMenu'
import BrowsePage, { BrowseListPage, BrowseServicePage } from './BrowsePage'
import { SportsPage } from './SportsHub'
import AskPage, { AskSession } from './AskPage'
import TopPage from './TopPage'
import TrailersPage from './TrailersPage'
import PersonPage from './PersonPage'
import ReportsPage, { useOpenReports } from './reports'
import { api, isAdmin } from '../api'
import { backKey, installTVNavigation, onTV, reducedMotion, refocusSoon, tvRemote } from './tv'
import { useWatchMenu } from './useWatchMenu'
import { useSuspendPreviews } from './previewPolicy'
import './watch.css'

// Watch: the streaming side of Cue. Browse anything TMDB knows, press
// Play, and it streams from Premiumize. It has no Cue sidebar: the
// library manager is one click away ("Manage").
export default function WatchApp() {
  const lastRoute = useRef<string | null>(null)
  useEffect(() => {
    document.documentElement.classList.add('watch-mode')
    applyTheme(savedTheme()) // the colors last used here, until the profile loads
    const stopTV = installTVNavigation() // the remote's arrows, in the TV app
    return () => {
      document.documentElement.classList.remove('watch-mode')
      lastRoute.current = null
      stopTV()
    }
  }, [])
  const location = useLocation()
  const navigate = useNavigate()
  const how = useNavigationType()
  const route = location.pathname + location.search
  useEffect(() => {
    // Opening or closing a menu keeps this route. Let its own focus handoff
    // finish without running the page restoration again.
    if (lastRoute.current !== route) refocusSoon(how === 'POP')
    lastRoute.current = route
  }, [route, how])
  useEffect(() => {
    if (!tvRemote()) return
    function onKey(e: KeyboardEvent) {
      if (!backKey(e) || e.defaultPrevented || e.isComposing || e.altKey || e.ctrlKey || e.metaKey) return
      // Player, dialog and editing keys are owned by those surfaces. Keep
      // browser Back native outside the TV shell, including keyboard shortcuts.
      if (!document.querySelector('.wx-view') || document.fullscreenElement ||
          document.querySelector('[role="dialog"], dialog[open], .wx-live-preview.is-full, .vx-pop')) return
      if (document.activeElement?.matches('textarea, input, select, [contenteditable="true"]')) return
      const path = location.pathname
      if (path === '/watch' || path === '/watch/') return
      e.preventDefault()
      if (e.repeat) return
      if (window.history.state?.idx > 0) navigate(-1)
      else navigate(path.startsWith('/watch/browse/') ? '/watch/browse' : path === '/watch/ask' ? '/watch/search' : '/watch', { replace: true })
    }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [location.pathname, navigate])

  return (
    <div className="wx">
      <ProfilesProvider>
        <AskSession>
        <AccountPrefsProvider>
        <RemindersProvider>
        <ProfileGate />
        <Screensaver />
        <Tour />
        <PinnedScore />
        <Routes>
        <Route path="who" element={<WhoIsWatching />} />
        <Route path="profiles" element={<ManageProfiles />} />
        <Route path="theme" element={<ThemePage />} />
        <Route path="quality" element={<StreamingPage />} />
        <Route path="year" element={<YearPage />} />
        <Route path="remote/:code" element={<RemoteSearch />} />
        <Route path="link/:code?" element={<LinkTV />} />
        <Route path="recording/:id" element={<RecordingPlayer />} />
        <Route path="play/movie/:tmdbId" element={<PlayerPage />} />
        <Route path="play/tv/:tmdbId/:season/:episode" element={<PlayerPage />} />
        <Route path="live/play/:id" element={<LivePlayer />} />
        <Route path="party/:code" element={<PartyJoin />} />
        <Route path="trailers" element={<TrailersPage />} />
        <Route
          path="*"
          element={
            <>
              <TopBar />
              <PhoneTabs />
              <SectionView>
              <Routes>
                <Route index element={<Home />} />
                <Route path="movies" element={<Home only="movie" />} />
                <Route path="shows" element={<Home only="tv" />} />
                <Route path="list" element={<MyList />} />
                <Route path="live" element={<LivePage />} />
                <Route path="search" element={<SearchPage />} />
                <Route path="settings/:section?" element={<SettingsPage />} />
                <Route path="tv-remote/:id?" element={<TVRemote />} />
                <Route path="coming-soon" element={<ComingSoon />} />
                <Route path="reports" element={<ReportsPage />} />
                <Route path="person/:id" element={<PersonPage />} />
                <Route path="top" element={<TopPage />} />
                <Route path="ask" element={<AskPage />} />
                <Route path="sports" element={<SportsPage />} />
                <Route path="browse" element={<BrowsePage />} />
                <Route path="browse/service/:key" element={<BrowseServicePage />} />
                <Route path="browse/collection/:key" element={<BrowseListPage kind="collection" />} />
                <Route path="browse/franchise/:id" element={<BrowseListPage kind="franchise" />} />
                <Route path="movie/:tmdbId" element={<TitlePage kind="movie" />} />
                <Route path="tv/:tmdbId" element={<TitlePage kind="tv" />} />
                <Route path="*" element={<Navigate to="/watch" replace />} />
              </Routes>
              </SectionView>
            </>
          }
        />
        </Routes>
        </RemindersProvider>
        </AccountPrefsProvider>
        </AskSession>
      </ProfilesProvider>
    </div>
  )
}

// SectionView plays a short fade-and-rise each time the section changes
// (Home, Shows, Movies, Live TV, a title...), as the TV apps do, without
// remounting the page (Shows and Movies keep what they loaded).
function SectionView({ children }: { children: ReactNode }) {
  const { pathname } = useLocation()
  const how = useNavigationType()
  const box = useRef<HTMLDivElement>(null)
  const previous = useRef<string | null>(null)
  useLayoutEffect(() => {
    const el = box.current
    if (!el || previous.current === pathname) return
    const back = how === 'POP' && previous.current !== null // a fresh load is a "POP" too
    previous.current = pathname
    // Back: the page you came from slides back in from the left. Opening a
    // title: it grows into place. Another section: a soft rise.
    const anim = back ? 'wx-view-back' : /\/(movie|tv)\/\d+/.test(pathname) ? 'wx-view-open' : 'wx-view-in'
    el.classList.remove('wx-view-in', 'wx-view-back', 'wx-view-open')
    if (reducedMotion()) return
    void el.offsetWidth // restart the animation
    el.classList.add(anim)
  }, [pathname, how])
  return (
    <div className="wx-view" ref={box}>
      {children}
    </div>
  )
}

// ProfileGate sends a device that hasn't picked a profile to "Who's watching?".
function ProfileGate() {
  const { data } = useProfiles()
  const location = useLocation()
  const navigate = useNavigate()
  const picking = location.pathname.startsWith('/watch/who') || location.pathname.startsWith('/watch/profiles')
  useEffect(() => {
    if (data && !data.active && !picking) navigate(`/watch/who?then=${encodeURIComponent(location.pathname + location.search)}`, { replace: true })
  }, [data, picking, navigate, location.pathname, location.search])
  return null
}

// ProfileMenu is the avatar at the top right: switch profile, manage
// profiles and settings (the main profile only).
function ProfileMenu() {
  const { active, data } = useProfiles()
  const { user, setUser } = useAuth()
  const admin = isAdmin(user) // a family member's own account sees only its own name and password
  const { streamingOnly } = useModules()
  const navigate = useNavigate()
  const { open, trigger, panel, toggle, go } = useWatchMenu('profile')
  useSuspendPreviews(open)
  const waiting = useOpenReports(!!active?.main && admin)
  // Signs this browser out of the account (back to the front page).
  const signOut = async () => {
    try {
      await api.logout()
      setUser(null)
      navigate('/', { replace: true })
    } catch (e) {
      window.alert(e instanceof Error ? e.message : String(e))
    }
  }
  if (!active) return null
  const owner = active.main
  const multi = (data?.profiles.length ?? 0) > 1
  return (
    <div className="wx-menu">
      <button className="wx-menu-button" ref={trigger} onClick={toggle} aria-haspopup="dialog" aria-expanded={open} aria-label={`Profile: ${active.name}`}>
        <Avatar profile={active} size={34} />
        {waiting > 0 && <span className="wx-menu-badge" aria-label={`${waiting} reports waiting`}>{waiting}</span>}
      </button>
      {open && (
        <div className="wx-menu-list" ref={panel} data-tv-menu role="dialog" aria-label="Profile">
          <div className="wx-menu-who">
            <Avatar profile={active} size={28} /> {active.name}
          </div>
          {multi && <button onClick={() => go('/watch/who')}>Switch profile</button>}
          {!tvRemote() && <button onClick={() => go('/watch/tv-remote')}>TV remote</button>}
          <button onClick={() => go('/watch/settings')}>Settings</button>
          {owner && <button onClick={() => go('/watch/profiles')}>Manage profiles</button>}
          <button onClick={() => go('/watch/reports')}>
            Reports{waiting > 0 ? ` (${waiting})` : ''}
          </button>
          {onTV() && <button onClick={() => window.CueTV?.changeServer()}>Change server</button>}
          {owner && admin && <button onClick={() => go(streamingOnly ? '/settings/streaming' : '/')}>{streamingOnly ? 'Server settings' : 'Server and library'}</button>}
          <button onClick={() => void signOut()}>Sign out</button>
        </div>
      )}
    </div>
  )
}

// PhoneTabs: on a phone, the sections sit at the bottom, in thumb's reach
// (the top bar keeps only the logo, search and the profile).
function PhoneTabs() {
  const liveTV = useProfiles().data?.liveTV ?? false
  const { open, trigger, panel, toggle, go } = useWatchMenu('sheet')
  return (
    <>
    {open && <AllMenu sheet panel={panel} go={go} />}
    <nav className="wx-tabs glass" aria-label="Sections">
      <NavLink to="/watch" end>
        <Icon name="grid" size={20} />
        Home
      </NavLink>
      <NavLink to="/watch/movies">
        <Icon name="film" size={20} />
        Movies
      </NavLink>
      <NavLink to="/watch/shows">
        <Icon name="tv" size={20} />
        Shows
      </NavLink>
      {liveTV && (
        <NavLink to="/watch/live">
          <Icon name="activity" size={20} />
          Live TV
        </NavLink>
      )}
      <NavLink to="/watch/browse">
        <Icon name="compass" size={20} />
        Browse
      </NavLink>
      <button className={open ? 'active' : ''} ref={trigger} onClick={toggle} aria-haspopup="dialog" aria-expanded={open}>
        <Icon name="menu" size={20} />
        More
      </button>
    </nav>
    </>
  )
}

function TopBar() {
  const navigate = useNavigate()
  const location = useLocation()
  const [params] = useSearchParams()
  const [solid, setSolid] = useState(false)
  const liveTV = useProfiles().data?.liveTV ?? false
  const onSearch = location.pathname.endsWith('/search')
  const term = onSearch ? (params.get('q') ?? '') : ''
  const [draft, setDraft] = useState<{ key: string; value: string } | null>(null)
  if (draft && draft.key !== location.key) setDraft(null)
  const q = draft?.value ?? term
  const { open, trigger, panel, toggle, go } = useWatchMenu('more')

  useEffect(() => {
    const onScroll = () => setSolid(window.scrollY > 40)
    onScroll()
    window.addEventListener('scroll', onScroll, { passive: true })
    return () => window.removeEventListener('scroll', onScroll)
  }, [])

  // A pending query must never reopen Search after Back or an Ask selection.
  // The URL is authoritative when returning to a previous set of results.
  const pending = useRef<number | undefined>(undefined)
  useEffect(() => () => window.clearTimeout(pending.current), [location.key])
  function search(value: string) {
    window.clearTimeout(pending.current)
    const query = value.trim()
    navigate(query ? `/watch/search?q=${encodeURIComponent(query)}` : '/watch/search', { replace: onSearch })
  }

  return (
    <nav className={`wx-nav${solid ? ' solid glass' : ''}`}>
      <Link to="/watch" className="wx-brand" data-tv-focus="brand" aria-label="Cue home">
        <CueWordmark />
      </Link>
      <div className="wx-links">
        <NavLink to="/watch" end>
          Home
        </NavLink>
        {/* As on the TV apps: My List is in Browse, Sports leads Live TV (both also in More). */}
        <NavLink to="/watch/movies">Movies</NavLink>
        <NavLink to="/watch/shows">Shows</NavLink>
        {liveTV && <NavLink to="/watch/live">Live TV</NavLink>}
        <NavLink to="/watch/browse">Browse</NavLink>
        <span className="wx-more-wrap">
          <button className="wx-more" ref={trigger} onClick={toggle} aria-haspopup="dialog" aria-expanded={open}>
            More <Icon name="chevron-down" size={14} />
          </button>
          {open && <AllMenu panel={panel} go={go} />}
        </span>
      </div>
      <div className="wx-nav-right">
        <NavLink to="/watch/ask" className="wx-ask-btn" aria-label="Ask Cue" title="Ask Cue">
          <Icon name="sparkles" size={18} />
        </NavLink>
        <label className="wx-search">
          <Icon name="search" size={16} />
          <input
            value={q}
            onChange={(e) => {
              const value = e.target.value
              setDraft({ key: location.key, value })
              window.clearTimeout(pending.current)
              pending.current = window.setTimeout(() => search(value), 350)
            }}
            onKeyDown={(e) => {
              if (e.key === 'Enter' && !e.nativeEvent.isComposing) search(q)
            }}
            onFocus={() => !onSearch && !tvRemote() && navigate('/watch/search')}
            onClick={() => !onSearch && tvRemote() && navigate('/watch/search')}
            placeholder="Titles, people, genres"
            aria-label="Search"
          />
        </label>
        <ProfileMenu />
      </div>
    </nav>
  )
}
