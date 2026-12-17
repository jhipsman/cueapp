type PlaybackCommand = 'play' | 'pause' | 'toggle'

// webOS can report only the numeric code. Stop has historically held the
// stream at the current position so Play can continue from there.
export function playbackKey(key: string, keyCode: number): PlaybackCommand | null {
  if (key === 'MediaPlay' || keyCode === 415) return 'play'
  if (key === 'MediaPause' || key === 'MediaStop' || keyCode === 19 || keyCode === 413) return 'pause'
  return key === 'MediaPlayPause' ? 'toggle' : null
}

export function controlVideo(video: Pick<HTMLVideoElement, 'paused' | 'play' | 'pause'>, command: PlaybackCommand) {
  const play = command === 'toggle' ? video.paused : command === 'play'
  if (play !== video.paused) return null
  if (play) void video.play().catch(() => undefined)
  else video.pause()
  return play ? 'play' : 'pause'
}

// A newer version or converted seek can use the same URL as a previous
// request. Check the request itself before applying its result.
export function playbackRequests() {
  let pending: AbortController | null = null
  return {
    get signal() {
      return pending?.signal
    },
    begin() {
      pending?.abort()
      pending = new AbortController()
      return pending.signal
    },
    cancel() {
      pending?.abort()
      pending = null
    },
  }
}

// A slow progress service must not hold up a ready video. Resolve the
// timeout independently of fetch, so an ignored abort cannot seek later.
export async function resumePoint(
  title: AbortSignal,
  lookup: (signal: AbortSignal) => Promise<{ finished: boolean; position: number }>,
) {
  if (title.aborted) return 0
  const request = new AbortController()
  const abort = () => request.abort()
  const stopped = new Promise<null>((resolve) => {
    request.signal.addEventListener('abort', () => resolve(null), { once: true })
  })
  title.addEventListener('abort', abort, { once: true })
  const timer = setTimeout(abort, 3000)
  try {
    const p = await Promise.race([lookup(request.signal), stopped])
    return p && !p.finished && Number.isFinite(p.position) && p.position > 30 ? p.position : 0
  } catch {
    return 0
  } finally {
    clearTimeout(timer)
    title.removeEventListener('abort', abort)
  }
}

// Retain the two retries across reloads of this version. Conversions may
// have no original URL, and a replacement video has fresh played ranges.
export function vodRecovery() {
  let settled = false
  let retries = 0
  return (secondsPlayed: number) => {
    if (secondsPlayed >= 10) settled = true
    if (!settled) return 'fallback'
    if (retries >= 2) return 'exhausted'
    retries++
    return 'retry'
  }
}

type PlaybackClock = Pick<HTMLVideoElement, 'paused' | 'currentTime' | 'ended' | 'error' | 'readyState' | 'seeking' | 'addEventListener' | 'removeEventListener'>

// Check the clock rather than trusting canplay, playing or repeated waiting
// events. Each source attempt can time out only once, including a reload
// of the same URL. Background playback, PiP and user pauses remain untouched.
export function watchPlayback(
  video: PlaybackClock,
  page: Pick<Document, 'hidden' | 'addEventListener' | 'removeEventListener'>,
  busy: () => boolean,
  stalled: () => void,
) {
  let position = video.currentTime
  let movedAt = Date.now()
  // Before autoplay gets data the browser can still report paused.
  let starting = video.paused && video.readyState < 3 && position === 0
  const reset = () => {
    position = video.currentTime
    movedAt = Date.now()
  }
  const pause = () => {
    starting = false
    reset()
  }
  const timer = setInterval(() => {
    if (!video.paused || video.readyState >= 3) starting = false
    if (page.hidden || video.ended || video.error || video.seeking || (video.paused && !starting) || busy() || video.currentTime !== position) {
      reset()
      return
    }
    if (Date.now() - movedAt >= 25_000) {
      clearInterval(timer)
      stalled()
    }
  }, 1000)
  video.addEventListener('pause', pause)
  video.addEventListener('seeked', reset)
  page.addEventListener('visibilitychange', reset)
  return () => {
    clearInterval(timer)
    video.removeEventListener('pause', pause)
    video.removeEventListener('seeked', reset)
    page.removeEventListener('visibilitychange', reset)
  }
}

// The HTML clock for a converted file starts at zero even when Cue starts
// the stream at a later keyframe. Save title-relative positions only.
export function watchCheckpoint(
  video: Pick<HTMLVideoElement, 'currentTime' | 'duration'>,
  converted: { offset: number; duration: number } | null,
  movieCredits?: { creditsStart?: number; creditsFromEnd?: number } | null,
) {
  const duration = converted?.duration ?? video.duration
  const at = (converted?.offset ?? 0) + video.currentTime
  if (!Number.isFinite(at) || !Number.isFinite(duration) || duration <= 0 || at < 5) return null
  const credits = movieCredits?.creditsStart || (movieCredits?.creditsFromEnd ? duration - movieCredits.creditsFromEnd : 0)
  const position = credits > duration / 2 && at >= credits ? duration : Math.min(at, duration)
  return { position: Math.floor(position), duration: Math.floor(duration) }
}
