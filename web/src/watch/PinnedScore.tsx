import { useEffect, useState } from 'react'
import { api, type SportsGame } from '../api'

// A pinned game: on Sports, "Pin score" keeps its score in the top right
// corner of every Watch page, the player too, until it's over (or
// unpinned). Kept on this device ("league-id"), as the TV apps do.
const KEY = 'cue-pinned-game'
const EVENT = 'cue-pinned-game'

export function pinnedGame(): string {
  try {
    return localStorage.getItem(KEY) ?? ''
  } catch {
    return ''
  }
}

export function setPinnedGame(key: string) {
  try {
    if (key) localStorage.setItem(KEY, key)
    else localStorage.removeItem(KEY)
  } catch {
    /* private mode: just this page */
  }
  window.dispatchEvent(new Event(EVENT))
}

export function gameKey(g: SportsGame): string {
  return `${g.league}-${g.id}`
}

// usePinned: the pinned game's key, following pins made anywhere on the page.
export function usePinned(): string {
  const [key, setKey] = useState(pinnedGame)
  useEffect(() => {
    const on = () => setKey(pinnedGame())
    window.addEventListener(EVENT, on)
    window.addEventListener('storage', on)
    return () => {
      window.removeEventListener(EVENT, on)
      window.removeEventListener('storage', on)
    }
  }, [])
  return key
}

// PinnedScore: the score, small, top right. Read every 45 seconds (the
// server keeps the answer, so it costs little); once the game is gone from
// the board twice running (it's over), it unpins itself.
export default function PinnedScore() {
  const key = usePinned()
  const [game, setGame] = useState<SportsGame | null>(null)
  useEffect(() => {
    setGame(null)
    if (!key) return
    let live = true
    let missing = 0
    let timer: ReturnType<typeof setTimeout>
    const read = async () => {
      try {
        const a = await api.liveSports()
        if (!live) return
        if (a.source === 'espn') {
          const g = [...(a.big ? [a.big] : []), ...a.now, ...a.soon].find((x) => gameKey(x) === key)
          if (g) {
            missing = 0
            setGame(g)
          } else if (++missing >= 2) {
            setPinnedGame('')
            return
          }
        }
      } catch {
        /* keep what shows; try again */
      }
      if (live) timer = setTimeout(read, 45_000)
    }
    void read()
    return () => {
      live = false
      clearTimeout(timer)
    }
  }, [key])
  if (!key || !game) return null
  const live = game.state === 'in'
  const scored = game.away.score || game.home.score
  return (
    <div className="wx-pinned-score" role="status" aria-label="Pinned score">
      {live && <i className="wx-pinned-dot" aria-hidden="true" />}
      <b>{scored ? `${game.away.short || game.away.name} ${game.away.score ?? ''} – ${game.home.score ?? ''} ${game.home.short || game.home.name}` : game.title}</b>
      <span>{live ? game.detail : new Date(game.start).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' })}</span>
      <button onClick={() => setPinnedGame('')} aria-label="Unpin score" title="Unpin">
        ×
      </button>
    </div>
  )
}
