import { useEffect, useState } from 'react'
import { api, type WatchCard, type WatchCollection } from '../api'
import { useDocumentTitle } from '../documentTitle'
import { Card } from './parts'

// My List: the titles saved with "My List" on their page, and your own
// collections beside it (each with its titles, and On Home, Pin to the top,
// Rename and Delete).
export default function MyList() {
  const [items, setItems] = useState<WatchCard[] | null>(null)
  const [collections, setCollections] = useState<WatchCollection[]>([])
  const [open, setOpen] = useState<number>(0) // 0: My List itself
  useDocumentTitle('My List')
  useEffect(() => {
    api
      .watchHome()
      .then((h) => setItems(h.rows.find((r) => r.key === 'my-list')?.items ?? []))
      .catch(() => setItems([]))
    api
      .collections()
      .then(setCollections)
      .catch(() => undefined)
  }, [])
  const chosen = collections.find((c) => c.id === open)
  return (
    <div className="wx-page">
      <h2 style={{ marginTop: 0 }}>My List</h2>
      {collections.length > 0 && (
        <div className="wx-pills wx-col-tabs" role="tablist" aria-label="My List and your collections">
          <button role="tab" aria-selected={open === 0} className={`wx-pill${open === 0 ? ' on' : ''}`} onClick={() => setOpen(0)}>
            My List
          </button>
          {collections.map((c) => (
            <button key={c.id} role="tab" aria-selected={open === c.id} className={`wx-pill${open === c.id ? ' on' : ''}`} onClick={() => setOpen(c.id)}>
              {c.pinned ? '📌 ' : ''}
              {c.name}
            </button>
          ))}
        </div>
      )}
      {chosen ? (
        <CollectionPanel
          key={chosen.id}
          collection={chosen}
          onChange={(c) => setCollections((l) => l.map((x) => (x.id === c.id ? c : x)))}
          onGone={() => {
            setCollections((l) => l.filter((x) => x.id !== chosen.id))
            setOpen(0)
          }}
        />
      ) : (
        <>
          {items === null && <div className="wx-skeleton" style={{ height: 260 }} />}
          {items?.length === 0 && <p className="wx-dim">Nothing saved yet. Open a title and press + My List.</p>}
          {items && items.length > 0 && (
            <div className="wx-grid">
              {items.map((c) => (
                <Card key={`${c.kind}-${c.tmdbId}`} card={c} />
              ))}
            </div>
          )}
          {collections.length === 0 && (
            <p className="wx-dim" style={{ marginTop: 24 }}>
              Make your own collections, like Christmas films, with the collection button on a title’s page. Each one can be a row on Home.
            </p>
          )}
        </>
      )}
    </div>
  )
}

function CollectionPanel({ collection: c, onChange, onGone }: { collection: WatchCollection; onChange: (c: WatchCollection) => void; onGone: () => void }) {
  const [items, setItems] = useState<WatchCard[] | null>(null)
  const [error, setError] = useState('')
  const [naming, setNaming] = useState(false)
  const [name, setName] = useState(c.name)
  const [deleting, setDeleting] = useState(false)
  useEffect(() => {
    let live = true
    api
      .collection(c.id)
      .then((x) => live && setItems(x.items ?? []))
      .catch((e) => live && setError(e instanceof Error ? e.message : String(e)))
    return () => {
      live = false
    }
  }, [c.id])
  const change = async (body: { name?: string; onHome?: boolean; pinned?: boolean }) => {
    setError('')
    try {
      onChange(await api.updateCollection(c.id, body))
      setNaming(false)
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e))
    }
  }
  const remove = async (card: WatchCard) => {
    setItems((l) => l?.filter((x) => !(x.kind === card.kind && x.tmdbId === card.tmdbId)) ?? l)
    try {
      await api.setInCollection(c.id, card.kind, card.tmdbId, false)
      onChange({ ...c, count: Math.max(0, c.count - 1) })
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e))
    }
  }
  return (
    <div>
      <p className="wx-dim">{c.view ? 'A saved Library view: it fills itself.' : 'Add titles with the collection button on their page.'}</p>
      <div className="wx-actions wx-col-actions">
        <button className={`wx-btn${c.onHome ? ' on' : ''}`} aria-pressed={c.onHome} onClick={() => void change({ onHome: !c.onHome })}>
          {c.onHome ? 'On Home' : 'Show on Home'}
        </button>
        <button className={`wx-btn${c.pinned ? ' on' : ''}`} aria-pressed={c.pinned} onClick={() => void change(c.pinned ? { pinned: false } : { pinned: true, onHome: true })}>
          {c.pinned ? 'Pinned to the top' : 'Pin to the top of Home'}
        </button>
        {naming ? (
          <>
            <input className="wx-report-note wx-col-name" value={name} maxLength={40} autoFocus onChange={(e) => setName(e.target.value)}
              onKeyDown={(e) => e.key === 'Enter' && void change({ name })} aria-label="Name" />
            <button className="wx-btn play" disabled={!name.trim()} onClick={() => void change({ name })}>
              Save
            </button>
          </>
        ) : (
          <button className="wx-btn" onClick={() => setNaming(true)}>
            Rename
          </button>
        )}
        <button
          className="wx-btn"
          onClick={() => {
            if (!deleting) return setDeleting(true)
            api.deleteCollection(c.id).then(onGone, (e) => setError(e instanceof Error ? e.message : String(e)))
          }}
        >
          {deleting ? 'Click again to delete' : 'Delete'}
        </button>
      </div>
      {error && <p className="wx-error">{error}</p>}
      {items === null && !error && <div className="wx-skeleton" style={{ height: 260 }} />}
      {items?.length === 0 && <p className="wx-dim">Nothing in it yet.</p>}
      {items && items.length > 0 && (
        <div className="wx-grid">
          {items.map((card) => (
            <div key={`${card.kind}-${card.tmdbId}`} className="wx-col-item">
              <Card card={card} />
              {!c.view && (
                <button className="wx-col-remove" title={`Take ${card.title} out`} aria-label={`Take ${card.title} out of ${c.name}`} onClick={() => void remove(card)}>
                  ×
                </button>
              )}
            </div>
          ))}
        </div>
      )}
    </div>
  )
}
