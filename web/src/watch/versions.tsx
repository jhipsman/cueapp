import { useEffect, useRef, useState } from 'react'
import { api, profileToken, type VersionRow, type WatchKind } from '../api'
import { useFocusTrap } from '../useFocusTrap'

// The version list: every version Cue found for a film or an episode, in
// the order Play tries them (the first is what Play picks by itself), each
// with its picture, HDR, sound, size and where it came from, to pick the
// one to play. Opened by Play with Streaming quality > Pick version myself
// on, from the player's Versions menu, and from a title page.

export function versionSize(bytes?: number): string {
  if (!bytes || bytes <= 0) return ''
  return bytes >= 2 ** 30 ? `${(bytes / 2 ** 30).toFixed(1)} GB` : `${Math.round(bytes / 2 ** 20)} MB`
}

// "WEB-DL · HEVC · DD+ Atmos 5.1 · Extended"
export function versionDetails(v: VersionRow): string {
  return [v.kind, v.video, v.audio, v.edition, (v.languages ?? []).join(', ')].filter(Boolean).join(' · ')
}

export function VersionSheet({
  of,
  current,
  web,
  onPick,
  onClose,
}: {
  of: { kind: WatchKind; tmdbId: number; season?: number; episode?: number }
  current?: number // the option playing now
  web: boolean // in a browser: the order Play uses in one
  onPick: (v: VersionRow) => void
  onClose: () => void
}) {
  const [list, setList] = useState<VersionRow[] | null>(null)
  const [title, setTitle] = useState('')
  const [error, setError] = useState('')
  const [fresh, setFresh] = useState(0)
  const box = useRef<HTMLDivElement>(null)
  useFocusTrap(box)
  useEffect(() => {
    const ctl = new AbortController()
    setList(null)
    setError('')
    api
      .playVersions(of.kind, of.tmdbId, of.season ?? 0, of.episode ?? 0, web, fresh > 0, ctl.signal)
      .then((a) => {
        setTitle(a.title)
        setList(a.versions)
      })
      .catch((e) => {
        if (!ctl.signal.aborted) setError(e instanceof Error ? e.message : String(e))
      })
    return () => ctl.abort()
  }, [of.kind, of.tmdbId, of.season, of.episode, web, fresh])
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => e.key === 'Escape' && onClose()
    document.addEventListener('keydown', onKey)
    return () => document.removeEventListener('keydown', onKey)
  }, [onClose])
  // On the one playing, else the best.
  useEffect(() => {
    if (!list?.length) return
    const el = box.current?.querySelector<HTMLButtonElement>(`[data-option="${current ?? 1}"]`) ?? box.current?.querySelector<HTMLButtonElement>('.wx-version')
    el?.focus()
    el?.scrollIntoView({ block: 'nearest' })
  }, [list, current])
  return (
    <div className="wx-report-back" role="dialog" aria-modal="true" aria-labelledby="wx-versions-title" onClick={(e) => e.target === e.currentTarget && onClose()}>
      <div className="wx-report wx-versions" ref={box}>
        <h2 id="wx-versions-title">Choose a version</h2>
        <p className="wx-dim">
          {[title, list ? (list.length === 1 ? '1 version found' : `${list.length} versions found`) : 'Finding every version…'].filter(Boolean).join(' · ')}
        </p>
        {list === null && !error && <div className="wx-skeleton" style={{ height: 160 }} />}
        {list?.length === 0 && <p className="wx-dim">No versions were found.</p>}
        {list && list.length > 0 && (
          <div className="wx-version-list" role="list">
            {list.map((v, i) => {
              const details = versionDetails(v)
              const size = versionSize(v.sizeBytes)
              return (
                <button key={v.id} type="button" role="listitem" className={`wx-version${v.option === current ? ' on' : ''}`} data-option={v.option} onClick={() => onPick(v)}>
                  <span className="wx-version-main">
                    <span className="wx-version-tags">
                      {(v.resolution || v.youtube) && <span className="wx-version-tag">{v.resolution || 'YouTube'}</span>}
                      {v.hdr && <span className="wx-version-tag">{v.hdr}</span>}
                      {i === 0 && <span className="wx-version-mark">Best match</span>}
                      {v.option === current && <span className="wx-version-mark">Playing</span>}
                    </span>
                    {details && <b>{details}</b>}
                    <small>{v.release}</small>
                  </span>
                  <span className="wx-version-side">
                    {size && <b>{size}</b>}
                    <small>{v.source}</small>
                  </span>
                </button>
              )
            })}
          </div>
        )}
        {error && <p className="wx-error">{error}</p>}
        <div className="wx-actions">
          <button className="wx-btn" onClick={() => setFresh((n) => n + 1)} disabled={list === null && !error}>
            Search again
          </button>
          <button className="wx-btn" onClick={onClose}>
            Close
          </button>
        </div>
      </div>
    </div>
  )
}

// This profile's Pick version myself, asked once every few minutes so Play
// doesn't wait on it each time.
let kept: { at: number; profile: string; on: boolean } | null = null

export async function pickVersionYourself(): Promise<boolean> {
  const profile = profileToken()
  if (kept && kept.profile === profile && Date.now() - kept.at < 2 * 60_000) return kept.on
  const on = await Promise.race([
    api.streamPrefs().then((p) => p.pickVersion === 'list'),
    new Promise<boolean | null>((resolve) => setTimeout(() => resolve(null), 2000)),
  ]).catch(() => null)
  if (on === null) return kept?.on ?? false
  kept = { at: Date.now(), profile, on }
  return on
}

// Streaming quality saved: Play goes by it at once.
export function keepPickVersion(on: boolean) {
  kept = { at: Date.now(), profile: profileToken(), on }
}
