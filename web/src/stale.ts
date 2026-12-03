// A page loaded before Cue was updated still points at the last version's
// pieces of the app (Watch, Books), which the update replaced on the server.

// reloadForUpdate loads the page again so it picks up the new version; false
// if it just did (the piece is really missing: no reload loop).
export function reloadForUpdate(): boolean {
  try {
    const last = Number(sessionStorage.getItem('cue-reloaded-for-update') ?? 0)
    if (Date.now() - last < 30_000) return false
    sessionStorage.setItem('cue-reloaded-for-update', String(Date.now()))
  } catch {
    // no storage: reload anyway
  }
  location.reload()
  return true
}

// pieceOrWait is for lazy(): while the page reloads for an update the piece
// never arrives, so the loading screen stays up instead of an error.
export function pieceOrWait<T>(m: T | undefined): Promise<T> {
  return m === undefined ? new Promise<T>(() => {}) : Promise.resolve(m)
}
