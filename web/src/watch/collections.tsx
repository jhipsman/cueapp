import { useEffect, useState } from 'react'
import { api, type WatchCollection, type WatchKind } from '../api'
import Icon from '../components/Icon'

// Your own collections ("Christmas films"): made and filled from a title's
// page, shown and managed on My List, and a row on Home unless taken off
// it (a pinned one sits at the top). The TVs see the same ones.

// CollectionSheet is a title page's "Add to a collection": each of your
// collections, ticked when the title's in it (a click puts it in or takes
// it out), and a new one made with the title in it.
export function CollectionSheet({ of, onClose }: { of: { kind: WatchKind; tmdbId: number; title: string }; onClose: () => void }) {
  const [list, setList] = useState<WatchCollection[] | null>(null)
  const [name, setName] = useState('')
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)
  useEffect(() => {
    let live = true
    api
      .collections({ kind: of.kind, tmdbId: of.tmdbId })
      .then((l) => live && setList(l.filter((c) => !c.view)))
      .catch((e) => live && setError(e instanceof Error ? e.message : String(e)))
    return () => {
      live = false
    }
  }, [of.kind, of.tmdbId])
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => e.key === 'Escape' && onClose()
    document.addEventListener('keydown', onKey)
    return () => document.removeEventListener('keydown', onKey)
  }, [onClose])
  const flip = async (c: WatchCollection) => {
    const on = !c.has
    const set = (has: boolean) =>
      setList((l) => l?.map((x) => (x.id === c.id ? { ...x, has, count: x.count + (has === !!c.has ? 0 : has ? 1 : -1) } : x)) ?? l)
    set(on)
    try {
      await api.setInCollection(c.id, of.kind, of.tmdbId, on)
    } catch (e) {
      set(!on)
      setError(e instanceof Error ? e.message : String(e))
    }
  }
  const make = async () => {
    if (!name.trim() || busy) return
    setBusy(true)
    setError('')
    try {
      const c = await api.createCollection({ name: name.trim(), add: { kind: of.kind, tmdbId: of.tmdbId } })
      setList((l) => [c, ...(l ?? [])])
      setName('')
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e))
    }
    setBusy(false)
  }
  return (
    <div className="wx-report-back" role="dialog" aria-modal="true" aria-labelledby="wx-col-title" onClick={(e) => e.target === e.currentTarget && onClose()}>
      <div className="wx-report">
        <h2 id="wx-col-title">Add to a collection</h2>
        <p className="wx-dim">{of.title}</p>
        <div className="wx-col-new">
          <input
            className="wx-report-note"
            placeholder="New collection, like Christmas films"
            value={name}
            maxLength={40}
            onChange={(e) => setName(e.target.value)}
            onKeyDown={(e) => e.key === 'Enter' && void make()}
          />
          <button className="wx-btn play" disabled={!name.trim() || busy} onClick={() => void make()}>
            Make it
          </button>
        </div>
        {list === null && !error && <div className="wx-skeleton" style={{ height: 120 }} />}
        {list?.length === 0 && <p className="wx-dim">No collections yet. Name one above and this title goes in it.</p>}
        {list && list.length > 0 && (
          <div className="wx-col-picks">
            {list.map((c) => (
              <button key={c.id} className={`wx-report-pick wx-col-pick${c.has ? ' on' : ''}`} aria-pressed={!!c.has} onClick={() => void flip(c)}>
                <span>
                  <strong>{c.name}</strong>
                  <small>{c.count === 1 ? '1 title' : `${c.count} titles`}</small>
                </span>
                {c.has && <Icon name="check" size={18} strokeWidth={2.5} />}
              </button>
            ))}
          </div>
        )}
        {error && <p className="wx-error">{error}</p>}
        <div className="wx-actions">
          <button className="wx-btn" onClick={onClose}>
            Done
          </button>
        </div>
      </div>
    </div>
  )
}
