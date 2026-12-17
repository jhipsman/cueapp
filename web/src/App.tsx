import { lazy, Suspense, type ReactNode } from 'react'
import { pieceOrWait } from './stale'
import { Navigate, Outlet, Route, BrowserRouter as Router, Routes, useLocation, useParams } from 'react-router-dom'
import { AuthProvider, useAuth } from './AuthContext'
import { ModulesProvider } from './ModulesContext'
import { MainProfileOnly } from './watch/profiles'
import { HomeFeed, useHomeRequest } from './watch/useHomeRequest'
import ErrorBoundary from './components/ErrorBoundary'
import Splash from './components/Splash'

// Watch can start without the manager, setup wizard or signed-out pages.
const ManagerRoutes = lazy(() => import('./ManagerRoutes').then(pieceOrWait))
const Landing = lazy(() => import('./pages/Landing').then(pieceOrWait))
const Login = lazy(() => import('./pages/Login').then(pieceOrWait))
const Join = lazy(() => import('./pages/Join').then(pieceOrWait))
const Welcome = lazy(() => import('./pages/Welcome').then(pieceOrWait))
const Onboarding = lazy(() => import('./pages/Onboarding').then(pieceOrWait))
const SetupTV = lazy(() => import('./pages/SetupTV').then(pieceOrWait))
const BookshelfApp = lazy(() => import('./bookshelf/BookshelfApp').then(pieceOrWait))
const WatchApp = lazy(() => import('./watch/WatchApp').then(pieceOrWait))

function WatchRoute() {
  const feed = useHomeRequest()
  return (
    <HomeFeed.Provider value={feed}>
      <Suspense fallback={<Splash label="Loading" />}>
        <WatchApp />
      </Suspense>
    </HomeFeed.Provider>
  )
}

function Gate() {
  const { loading, offline, slow, firstRunNeeded, user, needsWizard, streamingOnly, refresh } = useAuth()
  const location = useLocation()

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
  if (streamingOnly && (location.pathname === '/login' || location.pathname === '/join' || location.pathname.startsWith('/join/'))) {
    return <Navigate to="/watch" replace />
  }

  return (
    <Routes>
      <Route path="/bookshelf/*" element={<BookshelfApp />} />
      {/* cuetv.me/link: what the TV's sign-in says to type on a phone. */}
      <Route path="/link/:code?" element={<LinkRedirect />} />
      <Route path="/setup-tv" element={<SetupTV />} />
      <Route path="/watch/*" element={<WatchRoute key={user.id} />} />
      <Route element={<MainProfileOnly><Outlet /></MainProfileOnly>}>
        {/* Signed in from the front page's Sign in: on to Cue's start. */}
        <Route path="/login" element={<Navigate to="/" replace />} />
        <Route path="/join/*" element={<Navigate to="/" replace />} />
        <Route path="*" element={<ManagerRoutes />} />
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
            <Suspense fallback={<Splash label="Loading" />}>
              <Gate />
            </Suspense>
          </ModulesProvider>
        </AuthProvider>
      </Guarded>
    </Router>
  )
}
