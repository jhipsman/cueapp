import { useEffect, useSyncExternalStore } from 'react'
import { liteOn } from '../lite'
import { tvRemote } from './tv'

// A computer with a mouse, a wide enough window, and no request for less
// motion: phones and TVs keep the still picture.
// previewsOn is the account's Settings > Playback > Previews switch (prefs.tsx).
let previewsOn = true
let overlays = 0
const listeners = new Set<() => void>()
const changed = () => listeners.forEach((listener) => listener())
function subscribe(listener: () => void) {
  listeners.add(listener)
  document.addEventListener('visibilitychange', listener)
  const media = matchMedia('(hover: hover) and (min-width: 900px) and (prefers-reduced-motion: no-preference)')
  media.addEventListener?.('change', listener)
  return () => {
    listeners.delete(listener)
    media.removeEventListener?.('change', listener)
    document.removeEventListener('visibilitychange', listener)
  }
}

export function useSuspendPreviews(open: boolean) {
  useEffect(() => {
    if (!open) return
    overlays++
    changed()
    return () => {
      overlays--
      changed()
    }
  }, [open])
}

export function setPreviewsOn(on: boolean) {
  previewsOn = on
  changed()
}

export function trailersAllowed(): boolean {
  // Not in Light mode (a slow device: src/lite.ts).
  return previewsOn && !overlays && !document.hidden && !liteOn() && matchMedia('(hover: hover) and (min-width: 900px)').matches && !matchMedia('(prefers-reduced-motion: reduce)').matches && !tvRemote()
}

export function usePreviewsAllowed() {
  return useSyncExternalStore(subscribe, trailersAllowed)
}
