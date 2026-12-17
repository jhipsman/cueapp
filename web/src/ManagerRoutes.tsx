import type { ReactNode } from 'react'
import { Navigate, Route, Routes } from 'react-router-dom'
import { isAdmin } from './api'
import { useAuth } from './AuthContext'
import { useModules } from './ModulesContext'
import AppShell from './components/AppShell'
import StreamingSettings from './pages/settings/StreamingSettings'
import About from './pages/About'
import Upcoming from './pages/Upcoming'
import Dashboard from './pages/Dashboard'
import Discover from './pages/Discover'
import DiscoverAll from './pages/DiscoverAll'
import Library from './pages/Library'
import MovieDetail from './pages/MovieDetail'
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

// Gate has already checked sign-in, onboarding and the main profile.
export default function ManagerRoutes() {
  const { user, streamingOnly } = useAuth()
  const admin = isAdmin(user)
  return (
    <Routes>
      <Route element={<AppShell />}>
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
        <Route path="*" element={<NotFound />} />
      </Route>
    </Routes>
  )
}
