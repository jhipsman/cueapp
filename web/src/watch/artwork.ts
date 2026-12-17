import type { WatchExtras } from '../api'

type Load = (signal: AbortSignal) => Promise<WatchExtras>
type Notify = (value: WatchExtras | null) => void
type Lookup = { load: Load; viewers: Set<Notify>; controller?: AbortController }

// The banner, a wide card and a title page can all need the same artwork.
// Keep only recent successes. A skipped title leaves the queue immediately.
export class ArtworkCache {
  private readonly saved = new Map<string, WatchExtras>()
  private readonly pending = new Map<string, Lookup>()
  private active = 0

  peek(key: string) {
    return this.saved.get(key)
  }

  subscribe(key: string, load: Load, notify: Notify) {
    const cached = this.saved.get(key)
    if (cached) {
      notify(cached)
      return
    }
    const lookup: Lookup = this.pending.get(key) ?? { load, viewers: new Set() }
    this.pending.set(key, lookup)
    lookup.viewers.add(notify)
    this.startNext()
    return () => {
      lookup.viewers.delete(notify)
      if (!lookup.viewers.size && this.pending.get(key) === lookup) {
        this.pending.delete(key)
        lookup.controller?.abort()
      }
    }
  }

  private startNext() {
    for (const [key, lookup] of this.pending) {
      if (this.active >= 3) break
      if (lookup.controller) continue
      this.active++
      const controller = new AbortController()
      lookup.controller = controller
      void this.run(key, lookup, controller.signal)
    }
  }

  private async run(key: string, lookup: Lookup, signal: AbortSignal) {
    let value: WatchExtras | null = null
    try {
      value = await lookup.load(signal)
    } catch {
      // Show text for this view. A later visit can retry.
    }
    this.active--
    // A new viewer may already have requested the same title again.
    if (this.pending.get(key) === lookup) {
      this.pending.delete(key)
      if (value) {
        if (this.saved.size >= 256) this.saved.delete(this.saved.keys().next().value!)
        this.saved.set(key, value)
      }
      for (const viewer of lookup.viewers) viewer(value)
    }
    this.startNext()
  }
}

// Only TMDB paths support these widths. Other providers may sign their URLs.
export function tvArtwork(url: string) {
  return url.replace(/^https:\/\/image\.tmdb\.org\/t\/p\/(w500|w1280)\//, (_, width) =>
    `https://image.tmdb.org/t/p/${width === 'w500' ? 'w342' : 'w780'}/`)
}
