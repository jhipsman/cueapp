export interface StreamSource {
  kind: 'hls' | 'ts'
  url: string
}

const START_WAIT_MS = 12_000
const STOPPED = 'The stream stopped. Pick the channel again to restart it.'
const UNAVAILABLE = "This won't play here. It may be off the air, too many devices may be watching at once, or your provider doesn't offer it in browsers: try the app on your TV."

const loaders = {
  hls: async () => (await import('hls.js')).default,
  ts: async () => (await import('mpegts.js')).default,
}

// Each attempt owns the timer, listeners and decoder it creates. A timeout
// can advance the list while the previous decoder's module is still loading.
export function startLiveSession(
  video: HTMLVideoElement,
  sources: StreamSource[],
  onError: (message: string) => void,
  lite: boolean,
  load = loaders,
) {
  const nativeHLS = video.canPlayType('application/vnd.apple.mpegurl') !== '' && !/Chrome|Firefox/.test(navigator.userAgent)
  let stopCurrent = () => {}
  const tryAt = async (index: number) => {
    const source = sources[index]
    let current = true
    let started = false
    let release = () => {}
    let timer: ReturnType<typeof setTimeout>
    const playing = () => {
      started = true
      clearTimeout(timer)
    }
    const stop = () => {
      if (!current) return
      current = false
      clearTimeout(timer)
      video.removeEventListener('playing', playing)
      try {
        release()
      } catch {
        // A partially attached decoder can already be detached.
      }
      if (video.hasAttribute('src') || video.srcObject) {
        video.pause()
        video.removeAttribute('src')
        video.srcObject = null
        video.load()
      }
    }
    const fail = (problem = '') => {
      if (!current) return
      stop()
      // A catch-up show must not jump back to the start after it has played.
      if (started) onError(STOPPED)
      else if (index + 1 < sources.length) void tryAt(index + 1)
      else onError(problem || UNAVAILABLE)
    }
    stopCurrent = stop
    timer = setTimeout(fail, START_WAIT_MS)
    video.addEventListener('playing', playing)
    try {
      if (source.kind === 'hls' && nativeHLS) {
        const error = () => fail()
        release = () => video.removeEventListener('error', error)
        video.addEventListener('error', error)
        video.src = source.url
        void video.play().catch(() => undefined)
        return
      }
      if (source.kind === 'hls') {
        const Hls = await load.hls()
        if (!current) return
        if (!Hls.isSupported()) return fail("This browser can't play live TV. Try Chrome, Edge, Firefox or Safari.")
        const hls = new Hls({
          enableWorker: true,
          liveDurationInfinity: true,
          backBufferLength: lite ? 10 : 30,
          ...(lite && { maxBufferLength: 20, maxMaxBufferLength: 30, maxBufferSize: 20 * 1024 * 1024 }),
        })
        release = () => hls.destroy()
        let recovered = false
        hls.on(Hls.Events.ERROR, (_e, error) => {
          if (!current || !error.fatal) return
          const status = error.response?.code
          const media = error.type === Hls.ErrorTypes.MEDIA_ERROR
          const network = error.type === Hls.ErrorTypes.NETWORK_ERROR && (!status || status === 408 || status >= 500)
          if (started && !recovered && (media || network)) {
            recovered = true
            timer = setTimeout(fail, START_WAIT_MS)
            // Loading may recover before the current buffer runs out, in
            // which case there won't be another "playing" event.
            hls.once(Hls.Events.FRAG_BUFFERED, () => clearTimeout(timer))
            try {
              if (media) hls.recoverMediaError()
              else hls.startLoad()
            } catch {
              fail()
            }
            return
          }
          fail(status === 502 ? "The channel didn't answer. It may be off the air, or too many devices are watching at once." : '')
        })
        hls.loadSource(source.url)
        if (current) hls.attachMedia(video)
        if (current) void video.play().catch(() => undefined)
        return
      }

      const mpegts = await load.ts()
      if (!current) return
      if (!mpegts.isSupported()) return fail("This browser can't play this kind of stream. Try Chrome, Edge or Firefox, or the app on your TV.")
      const player = mpegts.createPlayer(
        { type: 'mpegts', isLive: true, url: new URL(source.url, window.location.href).toString() },
        {
          enableWorker: true,
          lazyLoad: false,
          liveBufferLatencyChasing: false,
          ...(lite && { autoCleanupSourceBuffer: true, autoCleanupMaxBackwardDuration: 30, autoCleanupMinBackwardDuration: 10 }),
        },
      )
      // destroy unloads and detaches the media element, even after partial setup.
      release = () => player.destroy()
      player.on(mpegts.Events.ERROR, () => fail())
      player.attachMediaElement(video)
      if (current) player.load()
      if (current) void Promise.resolve(player.play()).catch(() => undefined)
    } catch {
      // A failed chunk import or an unsupported media setup can still have
      // a playable alternative. Never expose a provider URL in the error.
      fail()
    }
  }

  if (sources.length) void tryAt(0)
  return () => stopCurrent()
}

// One viewer per tune. An old request can still be joining when the user
// switches channels and its eventual cleanup must not stop the new copy.
export function joinTimeshift(
  api: {
    liveTimeshift: (path: string, viewer: string, signal: AbortSignal) => Promise<{ url: string }>
    leaveTimeshift: (viewer: string) => Promise<unknown>
  },
  path: string,
  ready: (url: string | null) => void,
) {
  const viewer = Math.random().toString(36).slice(2) + Date.now().toString(36)
  const leave = () => void api.leaveTimeshift(viewer).catch(() => undefined)
  const controller = new AbortController()
  const { signal } = controller
  let heartbeat: ReturnType<typeof setInterval> | undefined
  void api.liveTimeshift(path, viewer, signal).then(({ url }) => {
    if (signal.aborted) return leave()
    ready(url)
    // Keep paused video seekable. Never overlap a slow keepalive request.
    let pending = false
    heartbeat = setInterval(async () => {
      if (pending || signal.aborted) return
      pending = true
      try {
        const response = await fetch(url, { cache: 'no-store', signal })
        await response.body?.cancel()
      } catch {
        // The next tick can retry a temporary network failure.
      } finally {
        pending = false
      }
    }, 30_000)
  }, () => {
    if (!signal.aborted) ready(null)
  })
  return () => {
    controller.abort()
    clearInterval(heartbeat)
    leave()
  }
}

// A hidden or empty tile cannot own the sound, including after a resize.
export function visibleTiles(slots: string[], selected: 2 | 4, lite: boolean, heard: number) {
  const size = lite ? 2 : selected
  const visible = slots.slice(0, size)
  const audible = visible[heard] ? heard : visible.findIndex(Boolean)
  return { size, visible, audible }
}

// A background Multiview needs no provider connections. The guide's
// catch-up show or paused DVR, however, must keep its position.
export function followVisibility(
  video: HTMLVideoElement,
  multiview: boolean,
  start: () => () => void,
  page = document,
) {
  let stop: (() => void) | undefined
  let resume = false
  const hidden = () => page.hidden && page.pictureInPictureElement !== video
  const pauseHidden = () => {
    if (hidden() && !video.paused) {
      resume = true
      video.pause()
    }
  }
  const sync = () => {
    if (hidden()) {
      if (multiview) {
        stop?.()
        stop = undefined
      } else pauseHidden()
    } else if (!stop) {
      stop = start()
    } else if (resume) {
      resume = false
      void video.play().catch(() => undefined)
    }
  }
  page.addEventListener('visibilitychange', sync)
  video.addEventListener('leavepictureinpicture', sync)
  video.addEventListener('playing', pauseHidden)
  sync()
  return () => {
    page.removeEventListener('visibilitychange', sync)
    video.removeEventListener('leavepictureinpicture', sync)
    video.removeEventListener('playing', pauseHidden)
    stop?.()
  }
}
