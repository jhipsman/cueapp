const cleanups = new WeakMap<AbortSignal, () => void>()

// Called after the response body has been read, or when the request fails.
export function releaseSignal(signal: AbortSignal | undefined) {
  if (!signal) return
  cleanups.get(signal)?.()
  cleanups.delete(signal)
}

// The signal a request runs under: the caller's own (a search that the next
// keystroke replaces) together with a time limit for reads. Whichever fires
// first stops the call. No React or fetch in here, so it can be tested alone.
export function signalFor(own: AbortSignal | null | undefined, limitMs: number | undefined): AbortSignal | undefined {
  if (limitMs === undefined || own?.aborted) return own ?? undefined
  if (typeof AbortSignal.timeout === 'function') {
    if (!own) return AbortSignal.timeout(limitMs)
    if (typeof AbortSignal.any === 'function') return AbortSignal.any([own, AbortSignal.timeout(limitMs)])
  }

  // Some TV browsers have AbortController but lack one or both static helpers.
  // Keep both ways to stop the request and release the other when one wins.
  const controller = new AbortController()
  const cancel = () => {
    releaseSignal(controller.signal)
    controller.abort(own?.reason)
  }
  const timer = setTimeout(() => {
    releaseSignal(controller.signal)
    controller.abort(new DOMException('The request timed out.', 'TimeoutError'))
  }, limitMs)
  cleanups.set(controller.signal, () => {
    clearTimeout(timer)
    own?.removeEventListener('abort', cancel)
  })
  own?.addEventListener('abort', cancel, { once: true })
  return controller.signal
}
