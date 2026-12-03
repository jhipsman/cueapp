import { lazy, Suspense, type ReactNode } from 'react'
import { pieceOrWait } from './stale'
import { Navigate, Route, BrowserRouter as Router, Routes, useLocation, useParams } from 'react-router-dom'
import { isAdmin } from './api'
import { AuthProvider, useAuth } from './AuthContext'
import { ModulesProvider } from './ModulesContext'
import { MainProfileOnly } from './watch/profiles'
import StreamingSettings from './pages/settings/StreamingSettings'
import { useModules } from './ModulesContext'
import AppShell from './components/AppShell'
import ErrorBoundary from './components/ErrorBoundary'
import About from './pages/About'
import Upcoming from './pages/Upcoming'
import Dashboard from './pages/Dashboard'
import Discover from './pages/Discover'
import DiscoverAll from './pages/DiscoverAll'
import Splash from './components/Splash'
import Library from './pages/Library'
import Login from './pages/Login'
import Landing from './pages/Landing'
import SetupTV from './pages/SetupTV'
import Join from './pages/Join'
import MovieDetail from './pages/MovieDetail'
import Onboarding from './pages/Onboarding'
import Welcome from './pages/Welcome'
import Profile from './pages/Profile'
import Queue from './pages/Queue'
import ImportLibrary from './pages/ImportLibrary'
import MusicImport from './pages/MusicImport'
import MusicDiscoverAll from './pages/MusicDiscoverAll'
import MusicArtist from './pages/MusicArtist'
import BookDetail from './pages/BookDetail'
import BookWork from './pages/BookWork'
import MusicAlbumRedirect from './pages/MusicAlbumRedirect'
import Search from './pages/Search'
import SeriesDetail from './pages/SeriesDetail'
import ShowDetail from './pages/ShowDetail'
import DownloadSettings from './pages/settings/DownloadSettings'
import SystemSettings from './pages/settings/SystemSettings'
import LogsSettings from './pages/settings/LogsSettings'
import ProblemsSettings from './pages/settings/ProblemsSettings'
import IndexerSettings from './pages/settings/IndexerSettings'
import MediaSettings from './pages/settings/MediaSettings'
import ModulesSettings from './pages/settings/ModulesSettings'
import MetadataSettings from './pages/settings/MetadataSettings'
import MediaServerSettings from './pages/settings/MediaServerSettings'
import NotFound from './pages/NotFound'
import Statistics from './pages/Statistics'
import ManualImport from './pages/ManualImport'
import ReleaseSearch from './pages/ReleaseSearch'
import MigrateSettings from './pages/settings/MigrateSettings'
import NotificationSettings from './pages/settings/NotificationSettings'
import QualitySettings from './pages/settings/QualitySettings'
import SettingsLayout from './pages/settings/SettingsLayout'
import SubtitleSettings from './pages/settings/SubtitleSettings'
import VPNSettings from './pages/settings/VPNSettings'

// Cue Books (reader and player), an app of its own, loaded when opened.
const BookshelfApp = lazy(() => import('./bookshelf/BookshelfApp').then(pieceOrWait))
const WatchApp = lazy(() => import('./watch/WatchApp').then(pieceOrWait))

// Pages only an administrator can use. A member who opens one (for example
// by typing its address) is sent somewhere they can use instead.
function AdminOnly({ children, fallback = '/settings/profile' }: { children: ReactNode; fallback?: string }) {
  const { user } = useAuth()
  return isAdmin(user) ? <>{children}</> : <Navigate to={fallback} replace />
}

// Front is what "/" opens: Watch when Cue is a streaming app (once the
// server has said so), the dashboard otherwise.
function Front() {
  const { loaded, streamingOnly } = useModules()
  if (!loaded) return null
  return streamingOnly ? <Navigate to="/watch" replace /> : <Dashboard />
}

function Gate() {
  const { loading, offline, slow, firstRunNeeded, user, needsWizard, streamingOnly, refresh } = useAuth()
  const location = useLocation()
  const admin = isAdmin(user)

  if (loading) {
    if (slow) {
      return (
        <Splash
          label="Cue is slow to answer"
          hint="It may be busy with a download or an import. It keeps trying by itself."
          onRetry={() => void refresh()}
        />
      )
    }
    return <Splash label={offline ? "Reconnecting to Cue" : "Loading"} />
  }
  if (firstRunNeeded) {
    return streamingOnly ? <Welcome /> : <Onboarding />
  }
  if (!user) {
    // Signed out at Cue's own address: the front page (what Cue is, the app
    // playing, how to get it), with Sign in a button away. Any other address
    // (a link to a title, the phone-search code) signs in first, then opens it.
    if (location.pathname === '/') return <Landing />
    // A family invite link: make your own account.
    // A family invite link, or the family code ("Create an account").
    if (location.pathname === '/join' || location.pathname.startsWith('/join/')) return <Join />
    // How to get Cue on a TV, with pictures (the invite text links here).
    if (location.pathname === '/setup-tv') return <SetupTV />
    return <Login />
  }
  if (needsWizard) {
    return <Onboarding startStep={1} />
  }
  // Set up as a streaming app, Cue's front door is Watch: go there before
  // drawing anything, rather than drawing the manager's layout first and
  // then leaving it (which flashed one layout and then the other).
  if (streamingOnly && location.pathname === '/') {
    return <Navigate to={'/watch' + location.search + location.hash} replace />
  }

  return (
    <Routes>
      <Route
        path="/bookshelf/*"
        element={
          <Suspense fallback={<Splash label="Loading" />}>
            <BookshelfApp />
          </Suspense>
        }
      />
      {/* cuetv.me/link: what the TV's sign-in says to type on a phone. */}
      <Route path="/link/:code?" element={<LinkRedirect />} />
      <Route path="/setup-tv" element={<SetupTV />} />
      <Route
        path="/watch/*"
        element={
          <Suspense fallback={<Splash label="Loading" />}>
            <WatchApp />
          </Suspense>
        }
      />
      <Route
        element={
          <MainProfileOnly>
            <AppShell />
          </MainProfileOnly>
        }
      >
        <Route index element={<Front />} />
        <Route path="/search" element={<Search />} />
        <Route path="/search/releases" element={<ReleaseSearch />} />
        <Route path="/stats" element={<Statistics />} />
        <Route path="/import/manual" element={<AdminOnly><ManualImport /></AdminOnly>} />
        <Route path="/discover" element={<Discover />} />
        <Route path="/discover/all" element={<DiscoverAll />} />
        <Route path="/discover/music" element={<MusicDiscoverAll />} />
        <Route path="/library" element={<Library />} />
        <Route path="/import" element={<AdminOnly fallback="/library"><ImportLibrary /></AdminOnly>} />
        <Route path="/music/artist/:id" element={<MusicArtist />} />
        <Route path="/music/album/:id" element={<MusicAlbumRedirect />} />
        <Route path="/book/:id" element={<BookDetail />} />
        <Route path="/books/work/:key" element={<BookWork />} />
        <Route path="/music/import" element={<AdminOnly fallback="/library"><MusicImport /></AdminOnly>} />
        <Route path="/title/:tmdbId" element={<MovieDetail />} />
        <Route path="/series/:id" element={<SeriesDetail />} />
        <Route path="/show/:tmdbId" element={<ShowDetail />} />
        <Route path="/wanted" element={<Upcoming tab="wanted" />} />
        <Route path="/calendar" element={<Upcoming tab="calendar" />} />
        <Route path="/queue" element={<Queue />} />
        <Route path="/settings" element={<SettingsLayout />}>
          <Route index element={<Navigate to={!admin ? 'profile' : streamingOnly ? 'streaming' : 'modules'} replace />} />
          <Route path="streaming" element={<AdminOnly><StreamingSettings /></AdminOnly>} />
          <Route path="modules" element={<AdminOnly><ModulesSettings /></AdminOnly>} />
          <Route path="media" element={<AdminOnly><MediaSettings /></AdminOnly>} />
          <Route path="quality" element={<AdminOnly><QualitySettings /></AdminOnly>} />
          <Route path="indexers" element={<AdminOnly><IndexerSettings /></AdminOnly>} />
          <Route path="downloads" element={<AdminOnly><DownloadSettings /></AdminOnly>} />
          <Route path="vpn" element={<AdminOnly><VPNSettings /></AdminOnly>} />
          <Route path="subtitles" element={<AdminOnly><SubtitleSettings /></AdminOnly>} />
          <Route path="metadata" element={<AdminOnly><MetadataSettings /></AdminOnly>} />
          <Route path="media-servers" element={<AdminOnly><MediaServerSettings /></AdminOnly>} />
          <Route path="migrate" element={<AdminOnly><MigrateSettings /></AdminOnly>} />
          <Route path="notifications" element={<AdminOnly><NotificationSettings /></AdminOnly>} />
          <Route path="profile" element={<Profile />} />
          <Route path="system" element={<AdminOnly><SystemSettings /></AdminOnly>} />
          <Route path="logs" element={<AdminOnly><LogsSettings /></AdminOnly>} />
          <Route path="problems" element={<AdminOnly><ProblemsSettings /></AdminOnly>} />
          <Route path="about" element={<About />} />
          <Route path="general" element={<Navigate to="/settings/system" replace />} />
        </Route>
        <Route path="/profile" element={<Navigate to="/settings/profile" replace />} />
        <Route path="/about" element={<Navigate to="/settings/about" replace />} />
        {/* Signed in from the front page's Sign in: on to Cue's start. */}
        <Route path="/login" element={<Navigate to="/" replace />} />
        <Route path="/join/*" element={<Navigate to="/" replace />} />
        <Route path="*" element={<NotFound />} />
      </Route>
    </Routes>
  )
}

function LinkRedirect() {
  const { code } = useParams()
  return <Navigate to={`/watch/link${code ? `/${code}` : ''}`} replace />
}

// A page that crashes while it draws shows a short message instead of a blank
// screen, and going to another page clears it.
function Guarded({ children }: { children: ReactNode }) {
  return <ErrorBoundary resetKey={useLocation().pathname}>{children}</ErrorBoundary>
}

export default function App() {
  return (
    <Router>
      <Guarded>
        <AuthProvider>
          <ModulesProvider>
            <Gate />
          </ModulesProvider>
        </AuthProvider>
      </Guarded>
    </Router>
  )
}
