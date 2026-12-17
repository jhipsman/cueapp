import { createContext, useCallback, useContext, useEffect, useRef, useState, type ReactNode } from 'react'
import { api, ApiError, type User } from './api'

interface AuthState {
  loading: boolean
  // True while the server cannot be reached (for example it is restarting
  // after an update); the check is retried by itself until it answers.
  offline: boolean
  // True when the server does answer but slowly, or says it is busy (as
  // opposed to not answering at all, which is what a restart looks like).
  slow: boolean
  firstRunNeeded: boolean
  user: User | null
  // True when someone is signed in but never finished the first-run wizard
  // (for example the page was closed halfway), so it resumes.
  needsWizard: boolean
  // Cue is a family streaming app: the first run is only "create your
  // account", and there is no setup wizard to resume.
  streamingOnly: boolean
  refresh: () => Promise<void>
  setUser: (u: User | null) => void
}

const AuthContext = createContext<AuthState | null>(null)

// Longer than the ten seconds the server itself allows a page, so its "busy"
// answer arrives before this gives up.
const TIMEOUT_MS = 12000
const RETRY_MS = 3000

class TimedOut extends Error {
  constructor() {
    super('timed out')
  }
}

// Resolves like `p`, or rejects if it takes longer than TIMEOUT_MS, so a
// request left hanging by a restarting server (or a tunnel in front of it)
// cannot keep the loading screen up forever.
function withTimeout<T>(p: Promise<T>): Promise<T> {
  return new Promise((resolve, reject) => {
    const t = setTimeout(() => reject(new TimedOut()), TIMEOUT_MS)
    p.then(
      (v) => {
        clearTimeout(t)
        resolve(v)
      },
      (e) => {
        clearTimeout(t)
        reject(e)
      },
    )
  })
}

// "Server is not there right now" as opposed to a real answer such as 401.
function unreachable(e: unknown): boolean {
  if (e instanceof ApiError) return e.status >= 500 || e.status === 0
  return true // network error or timeout
}

// "The server is there but slow" as opposed to not answering at all.
function tooSlow(e: unknown): boolean {
  return e instanceof TimedOut || (e instanceof ApiError && e.busy)
}

export function AuthProvider({ children }: { children: ReactNode }) {
  const [loading, setLoading] = useState(true)
  const [offline, setOffline] = useState(false)
  const [slow, setSlow] = useState(false)
  const [firstRunNeeded, setFirstRunNeeded] = useState(false)
  const [user, setUser] = useState<User | null>(null)
  const [needsWizard, setNeedsWizard] = useState(false)
  const [streamingOnly, setStreamingOnly] = useState(false)
  const retry = useRef<ReturnType<typeof setTimeout> | undefined>(undefined)

  const generation = useRef(0)
  const refresh = useCallback(async () => {
    const run = ++generation.current
    clearTimeout(retry.current)
    setLoading(true)
    try {
      // Both reads use the existing session. Start them together, but
      // always let setup take priority, even if the session check stalls.
      const setup = withTimeout(api.onboardingStatus())
      const identity = withTimeout(api.me()).then(
        (me) => ({ me }),
        (error: unknown) => ({ error }),
      )
      const status = await setup
      if (run !== generation.current) return
      setFirstRunNeeded(status.firstRunNeeded)
      setStreamingOnly(!!status.streamingOnly)
      if (!status.firstRunNeeded) {
        try {
          const result = await identity
          if (run !== generation.current) return
          if ('error' in result) throw result.error
          setUser(result.me)
          try {
            const pending = !status.streamingOnly && !(await withTimeout(api.getSettings())).onboardingDone
            if (run !== generation.current) return
            setNeedsWizard(pending)
          } catch {
            if (run !== generation.current) return
            setNeedsWizard(false)
          }
        } catch (e) {
          if (run !== generation.current) return
          if (unreachable(e)) throw e
          setUser(null) // signed out
        }
      }
      setOffline(false)
      setSlow(false)
      setLoading(false)
    } catch (e) {
      if (run !== generation.current) return
      if (!unreachable(e)) {
        setOffline(false)
        setSlow(false)
        setLoading(false)
        return
      }
      // Keep the loading screen, say so, and try again shortly.
      setOffline(true)
      setSlow(tooSlow(e))
      retry.current = setTimeout(() => void refresh(), RETRY_MS)
    }
  }, [])

  useEffect(() => {
    void refresh()
    return () => { generation.current++; clearTimeout(retry.current) }
  }, [refresh])

  return (
    <AuthContext.Provider value={{ loading, offline, slow, firstRunNeeded, user, needsWizard, streamingOnly, refresh, setUser }}>
      {children}
    </AuthContext.Provider>
  )
}

export function useAuth() {
  const ctx = useContext(AuthContext)
  if (!ctx) throw new Error('useAuth must be used within AuthProvider')
  return ctx
}
