import { createContext, useEffect, useState } from 'react'
import { useLocation } from 'react-router-dom'
import { api, profileToken, type WatchHome } from '../api'

type Feed = { home: WatchHome | null; error: string; token: string }
const empty: Feed = { home: null, error: '', token: '' }
export const HomeFeed = createContext<Feed>(empty)

// Mounted outside the Watch chunk's Suspense boundary so the first request
// can run while that chunk downloads. Never save personal rows to storage.
// The same feed covers the three filters until the viewer leaves Home.
export function useHomeRequest() {
  const { pathname } = useLocation()
  const enabled = /^\/watch(?:\/(?:movies|shows))?\/*$/i.test(pathname)
  const token = enabled ? profileToken() : ''
  const [feed, setFeed] = useState<Feed>(empty)
  useEffect(() => {
    if (!enabled) return
    const controller = new AbortController()
    const { signal } = controller
    const current = () => !signal.aborted && token === profileToken()
    const show = (home: WatchHome) => {
      if (!current()) return
      setFeed({ home, error: '', token })
    }
    api.watchHome((frame) => {
      if (frame.partial) show(frame)
    }, signal).then((home) => {
      if (home.partial) throw new Error('The connection ended early.')
      show(home) // final snapshot, or a single JSON response from an older server
    }).catch((error: unknown) => {
      if (!current()) return
      // A broken connection after the first snapshot shouldn't take away
      // working playback controls or titles the user can already select.
      setFeed((state) => ({ ...state, token, error: error instanceof Error ? error.message : String(error) }))
    })
    return () => {
      controller.abort()
      setFeed(empty)
    }
  }, [enabled, token])
  return enabled && feed.token === token ? feed : empty
}
