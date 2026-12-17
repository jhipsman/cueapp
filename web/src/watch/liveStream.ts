import { useEffect, useRef } from 'react'
import { liteOn } from '../lite'
import { followVisibility, startLiveSession, type StreamSource } from './liveSession'

// useLiveStream plays a live channel (or a catch-up show) in a <video>. It
// tries each source in turn: an HLS playlist through hls.js (or the
// browser's own HLS, on Safari and iPhone), or one MPEG-TS stream through
// mpegts.js, which is how many IPTV providers send catch-up. A source that
// fails, or doesn't start within a few seconds, gives way to the next. A
// new list (or none) stops the old stream first, so only one ever plays:
// IPTV plans often allow a single connection.
export function useLiveStream(video: HTMLVideoElement | null, sources: StreamSource[] | null, onError: (message: string) => void, multiview = false) {
  const onErrorRef = useRef(onError)
  onErrorRef.current = onError
  const key = JSON.stringify(sources?.map(({ kind, url }) => [kind, url]))

  useEffect(() => {
    const v = video
    if (!v || !sources || sources.length === 0) return
    return followVisibility(v, multiview, () =>
      startLiveSession(v, sources, (message) => onErrorRef.current(message), liteOn()),
    )
    // The stream follows the ordered list of formats and addresses.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [video, key, multiview])
}

// Recent channels, newest first, kept on this device.
const RECENT_KEY = 'cue-live-recent'

export function recentChannels(): string[] {
  try {
    const v = JSON.parse(localStorage.getItem(RECENT_KEY) ?? '[]')
    return Array.isArray(v) ? v.filter((x) => typeof x === 'string') : []
  } catch {
    return []
  }
}

export function rememberChannel(id: string) {
  try {
    const list = [id, ...recentChannels().filter((x) => x !== id)].slice(0, 15)
    localStorage.setItem(RECENT_KEY, JSON.stringify(list))
  } catch {
    // A private window: no recents, nothing else lost.
  }
}
