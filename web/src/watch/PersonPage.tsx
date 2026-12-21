import { useEffect, useState } from 'react'
import { useParams } from 'react-router-dom'
import { api, type WatchCard, type WatchPersonPage } from '../api'
import { useDocumentTitle } from '../documentTitle'
import { Pills, type KindFilter } from './browse'
import { Card, shortDate } from './parts'

// A person's page (from a cast photo): their photo and story, and what else
// they're in, everything playable, most popular first.
export default function PersonPage() {
  const id = Number(useParams().id)
  const [p, setP] = useState<WatchPersonPage | null>(null)
  const [error, setError] = useState('')
  const [kind, setKind] = useState<KindFilter>('all')
  const [more, setMore] = useState(false)
  // Known for (most popular), every role by year, or only what's in Cue.
  const [view, setView] = useState<'known' | 'all' | 'cue'>('known')
  const [inCue, setInCue] = useState<Set<string> | null>(null)
  const [allAwards, setAllAwards] = useState(false)
  useDocumentTitle(p?.name ?? 'Cast')
  useEffect(() => {
    let live = true
    api
      .watchPerson(id)
      .then((x) => live && setP(x))
      .catch((e) => live && setError(e instanceof Error ? e.message : String(e)))
    api
      .watchPersonInCue(id)
      .then((x) => live && setInCue(new Set(x.keys)))
      .catch(() => live && setInCue(new Set()))
    return () => {
      live = false
    }
  }, [id])
  if (error) {
    return (
      <div className="wx-page">
        <p className="wx-error">{error}</p>
      </div>
    )
  }
  if (!p) return <div className="wx-page"><div className="wx-person-head wx-skeleton" style={{ height: 220 }} /></div>
  const ofKind = (cs: WatchCard[]) => (kind === 'all' ? cs : cs.filter((c) => c.kind === kind))
  const credits = ofKind(p.credits)
  const roles = ofKind(p.roles ?? []).filter((c) => view !== 'cue' || inCue?.has(`${c.kind}-${c.tmdbId}`))
  const inCueCount = inCue ? (p.roles ?? []).filter((c) => inCue.has(`${c.kind}-${c.tmdbId}`)).length : null
  const awards = p.awards ? [...p.awards.wins, ...p.awards.nominations] : []
  const age = p.born ? ageOf(p.born, p.died) : 0
  const bio = p.biography ?? ''
  return (
    <div className="wx-page wx-person">
      <header className="wx-person-head">
        <div className="wx-person-pic">{p.photo ? <img src={p.photo.replace('/w185/', '/w300/')} alt="" /> : <span>{p.name.slice(0, 1)}</span>}</div>
        <div>
          <h1>{p.name}</h1>
          <p className="wx-dim">
            {[p.knownFor === 'Acting' ? 'Actor' : p.knownFor, p.born && `Born ${shortDate(p.born)}${p.died ? '' : age ? ` (${age})` : ''}`, p.died && `Died ${shortDate(p.died)}`, p.birthplace]
              .filter(Boolean)
              .join(' · ')}
          </p>
          {p.awards?.summary && <p className="wx-person-awards">🏆 {p.awards.summary}</p>}
          {bio && (
            <p className={`wx-person-bio${more ? ' open' : ''}`}>
              {bio}
              {bio.length > 420 && (
                <button className="wx-linkish" onClick={() => setMore((m) => !m)}>
                  {more ? ' Less' : ' More'}
                </button>
              )}
            </p>
          )}
        </div>
      </header>
      {awards.length > 0 && (
        <section className="wx-person-award-list">
          <h2>Awards</h2>
          <ul>
            {(allAwards ? awards : awards.slice(0, 8)).map((a, i) => (
              <li key={i} className={a.won ? 'won' : ''}>
                <b>{a.won ? 'Won' : 'Nominated'}{a.year ? ` · ${a.year}` : ''}</b>
                <span>{a.name}</span>
                {a.work && <small>{a.work}</small>}
              </li>
            ))}
          </ul>
          {awards.length > 8 && (
            <button className="wx-linkish" onClick={() => setAllAwards((x) => !x)}>
              {allAwards ? 'Fewer' : `All ${awards.length}`}
            </button>
          )}
        </section>
      )}
      <div className="wx-search-top">
        <div className="wx-pills" role="tablist">
          <button role="tab" aria-selected={view === 'known'} className={`wx-pill${view === 'known' ? ' on' : ''}`} onClick={() => setView('known')}>Known for</button>
          <button role="tab" aria-selected={view === 'all'} className={`wx-pill${view === 'all' ? ' on' : ''}`} onClick={() => setView('all')}>Every role</button>
          <button role="tab" aria-selected={view === 'cue'} className={`wx-pill${view === 'cue' ? ' on' : ''}`} disabled={inCueCount === null}
            title="In your library or on your services" onClick={() => setView('cue')}>
            In Cue{inCueCount === null ? ' · checking…' : ` · ${inCueCount}`}
          </button>
        </div>
        <Pills value={kind} onChange={setKind} />
      </div>
      {view === 'known' ? (
        credits.length === 0 ? (
          <p className="wx-dim">Nothing here to watch.</p>
        ) : (
          <div className="wx-grid">
            {credits.map((c) => (
              <div key={`${c.kind}-${c.tmdbId}`} className="wx-person-credit">
                <Card card={{ ...c, episodeTitle: undefined }} />
                {c.episodeTitle && <small>{c.episodeTitle}</small>}
              </div>
            ))}
          </div>
        )
      ) : roles.length === 0 ? (
        <p className="wx-dim">{view === 'cue' ? 'None of their films or shows are in Cue yet.' : 'No roles listed.'}</p>
      ) : (
        byYear(roles).map(([year, list]) => (
          <section key={year}>
            <h2 className="wx-person-year">{year}</h2>
            <div className="wx-grid">
              {list.map((c) => (
                <div key={`${c.kind}-${c.tmdbId}`} className="wx-person-credit">
                  <Card card={{ ...c, episodeTitle: undefined }} />
                  {c.episodeTitle && <small>{c.episodeTitle}</small>}
                </div>
              ))}
            </div>
          </section>
        ))
      )}
    </div>
  )
}

// [["Coming", ...], ["2024", ...], ...] in the order the roles came (newest first).
function byYear(roles: WatchCard[]): [string, WatchCard[]][] {
  const out: [string, WatchCard[]][] = []
  for (const c of roles) {
    const y = c.soon || !c.year ? 'Coming' : String(c.year)
    const last = out[out.length - 1]
    if (last && last[0] === y) last[1].push(c)
    else out.push([y, [c]])
  }
  return out
}

function ageOf(born: string, died?: string): number {
  const b = new Date(born)
  const e = died ? new Date(died) : new Date()
  let a = e.getFullYear() - b.getFullYear()
  if (e.getMonth() < b.getMonth() || (e.getMonth() === b.getMonth() && e.getDate() < b.getDate())) a--
  return a > 0 && a < 120 ? a : 0
}
