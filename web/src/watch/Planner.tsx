import { useCallback, useEffect, useMemo, useState } from 'react'
import { api, type LiveChannel, type LivePlanner, type LiveRecording, type RecordingRule } from '../api'
import Icon from '../components/Icon'
import ChannelLogo from './ChannelLogo'
import RecordingsList, { when } from './RecordingsList'
import { tvRemote } from './tv'

// The recordings Planner (Live TV's Recordings group): what's coming up
// (recordings with their padding and any clash, reminders), the repeats,
// a time slot to add, then what's recorded.

const DAY_NAMES = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat']
const EARLY = [0, 1, 2, 5, 10, 15, 30]
const LATE = [0, 2, 5, 10, 15, 30, 60, 120]

// usePlanner loads the Planner and keeps it fresh while it shows.
function usePlanner(onChange?: () => void) {
  const [plan, setPlan] = useState<LivePlanner | null>(null)
  const [error, setError] = useState('')
  const load = useCallback(() => {
    api
      .livePlanner()
      .then((p) => {
        setPlan(p)
        setError('')
      })
      .catch((e) => setError(e instanceof Error ? e.message : String(e)))
  }, [])
  useEffect(() => {
    load()
    const t = setInterval(load, 30_000)
    return () => clearInterval(t)
  }, [load])
  const act = async (f: () => Promise<unknown>) => {
    try {
      await f()
      setError('')
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e))
    }
    load()
    onChange?.()
  }
  return { plan, error, load, act }
}

// daysText says which days a slot repeats on.
function daysText(days: number): string {
  if ((days & 127) === 127) return 'Every day'
  if (days === 0b0111110) return 'Weekdays'
  if (days === 0b1000001) return 'Weekends'
  return DAY_NAMES.filter((_, i) => days & (1 << i)).join(', ')
}

function minutes(sec?: number): number {
  return Math.round((sec ?? 0) / 60)
}

function ruleText(r: RecordingRule): string {
  if (r.kind === 'show') return r.anyChannel ? 'Every episode, on any channel' : `Every episode on ${r.channel || 'its channel'}`
  return `${r.channel} · ${daysText(r.days)} at ${r.time} · ${r.minutes} min`
}

function padText(r: { padBefore?: number; padAfter?: number }): string {
  const a = minutes(r.padBefore)
  const b = minutes(r.padAfter)
  return `starts ${a} min early, runs ${b} min late`
}

export default function Planner({ channels, onChange }: { channels: LiveChannel[]; onChange?: () => void }) {
  const { plan, error, act } = usePlanner(onChange)
  const now = Date.now()
  const coming = useMemo(
    () =>
      (plan?.recordings ?? [])
        .filter((r) => (r.status === 'scheduled' || r.status === 'recording' || r.status === 'skipped') && Date.parse(r.stop) > now)
        .sort((a, b) => Date.parse(a.start) - Date.parse(b.start)),
    [plan, now],
  )
  const recorded = useMemo(() => (plan?.recordings ?? []).filter((r) => r.status === 'done' || r.status === 'failed'), [plan])
  const clashes = coming.filter((r) => r.clash && r.status !== 'skipped')

  if (!plan) {
    return <div className="wx-recs-empty">{error ? <p>{error}</p> : <p className="wx-dim">Loading the Planner…</p>}</div>
  }

  const setPadding = (r: LiveRecording, early: number, late: number) =>
    act(() => api.addLiveRecording({ channelId: r.channelId, start: r.start, stop: r.stop, title: r.title, earlyMin: early, lateMin: late }))
  const cancel = (r: LiveRecording) => {
    const what = r.ruleId ? `Skip this episode of ${r.title}?` : 'Cancel this recording?'
    if (tvRemote() || window.confirm(what)) void act(() => api.removeLiveRecording(r.id))
  }

  return (
    <div className="wx-planner">
      {error && <p className="wx-planner-error">{error}</p>}
      {!plan.canRecord && <p className="wx-planner-error">This server can't record (ffmpeg isn't installed). Reminders still work.</p>}
      {clashes.length > 0 && (
        <div className="wx-planner-clash" role="alert">
          <Icon name="warning" size={18} />
          <span>
            {clashes.length === 1 ? 'A recording overlaps others' : `${clashes.length} recordings overlap others`}: your provider plays{' '}
            {plan.connections === 1 ? 'one channel' : `${plan.connections} channels`} at a time, and watching takes one too. Skip one, or shorten its
            padding.
          </span>
        </div>
      )}

      <section>
        <h3>
          <Icon name="calendar" size={16} /> Coming up
        </h3>
        {coming.length === 0 && plan.reminders.length === 0 && (
          <p className="wx-dim">
            Nothing coming up. Pick a show in the guide for <b>Record</b>, <b>Every episode</b> or <b>Remind me</b>, or add a time slot below.
          </p>
        )}
        <div className="wx-recs">
          {coming.map((r) => (
            <div key={`r${r.id}`} className={`wx-rec ${r.status}${r.clash && r.status !== 'skipped' ? ' clash' : ''}`}>
              <span className="wx-rec-logo">
                <ChannelLogo name={r.channel} src={r.logo} />
              </span>
              <div className="wx-rec-body">
                <b>{r.title}</b>
                <small>
                  {r.channel} · {when(r.start)} · {padText(r)}
                </small>
                <span className={`wx-rec-status ${r.status}`}>
                  {r.status === 'recording' && <i />}
                  {r.status === 'recording' ? 'Recording now' : r.status === 'skipped' ? 'Skipped' : 'Recording'}
                  {r.ruleId ? ' · repeat' : ''}
                </span>
                {r.clash && r.status !== 'skipped' && <span className="wx-rec-clash">{r.clash}</span>}
              </div>
              <div className="wx-rec-actions">
                {r.status === 'scheduled' && (
                  <>
                    <label className="wx-planner-pad">
                      Early
                      <select value={minutes(r.padBefore)} onChange={(e) => void setPadding(r, Number(e.target.value), minutes(r.padAfter))}>
                        {EARLY.map((m) => (
                          <option key={m} value={m}>
                            {m} min
                          </option>
                        ))}
                      </select>
                    </label>
                    <label className="wx-planner-pad">
                      Late
                      <select value={minutes(r.padAfter)} onChange={(e) => void setPadding(r, minutes(r.padBefore), Number(e.target.value))}>
                        {LATE.map((m) => (
                          <option key={m} value={m}>
                            {m} min
                          </option>
                        ))}
                      </select>
                    </label>
                  </>
                )}
                {r.status === 'scheduled' && !r.ruleId && (
                  <button className="wx-btn small" onClick={() => void act(() => api.addRecordingRule({ kind: 'show', title: r.title, channelId: r.channelId }))}>
                    <Icon name="refresh" size={14} /> Every episode
                  </button>
                )}
                {r.status === 'skipped' ? (
                  <button className="wx-btn small" onClick={() => void setPadding(r, minutes(r.padBefore), minutes(r.padAfter))}>
                    <Icon name="plus" size={14} /> Record it after all
                  </button>
                ) : (
                  <button className="wx-btn small" onClick={() => cancel(r)}>
                    <Icon name="x" size={14} /> {r.status === 'recording' ? 'Stop' : r.ruleId ? 'Skip' : 'Cancel'}
                  </button>
                )}
              </div>
            </div>
          ))}
          {plan.reminders.map((m) => (
            <div key={`m${m.channelId}${m.start}`} className="wx-rec reminder">
              <span className="wx-rec-logo">
                <ChannelLogo name={m.channel ?? ''} src={m.logo} />
              </span>
              <div className="wx-rec-body">
                <b>{m.title}</b>
                <small>
                  {m.channel} · {when(m.start)}
                </small>
                <span className="wx-rec-status">
                  <Icon name="clock" size={12} /> Reminder{m.switch ? ' · switches to it' : ''}
                </span>
              </div>
              <div className="wx-rec-actions">
                <button className="wx-btn small" onClick={() => void act(() => api.removeLiveReminder(m.channelId, m.start))}>
                  <Icon name="x" size={14} /> Remove
                </button>
              </div>
            </div>
          ))}
        </div>
      </section>

      <section>
        <h3>
          <Icon name="refresh" size={16} /> Repeats
        </h3>
        {plan.repeats.length === 0 && (
          <p className="wx-dim">
            A repeat records a show every time it airs (even when it moves channel), or the same time slot on the days you pick. Cue looks a day and a
            half ahead.
          </p>
        )}
        <div className="wx-recs">
          {plan.repeats.map((r) => (
            <div key={r.id} className="wx-rec">
              <div className="wx-rec-body">
                <b>{r.title || r.channel}</b>
                <small>
                  {ruleText(r)} · {padText(r)}
                </small>
                <span className="wx-rec-status">{r.next ? `Next: ${when(r.next)}${r.coming > 1 ? ` · ${r.coming} coming up` : ''}` : 'Nothing in the guide yet'}</span>
              </div>
              <div className="wx-rec-actions">
                <button
                  className="wx-btn small"
                  onClick={() => {
                    if (tvRemote() || window.confirm(`Stop recording ${r.title || r.channel}? What's recorded stays.`))
                      void act(() => api.removeRecordingRule(r.id))
                  }}
                >
                  <Icon name="x" size={14} /> Stop
                </button>
              </div>
            </div>
          ))}
        </div>
        <SlotForm channels={channels} onAdd={(slot) => act(() => api.addRecordingRule(slot))} />
      </section>

      <section>
        <h3>
          <Icon name="disc" size={16} /> Recorded
        </h3>
        <RecordingsList list={recorded} onRemove={(id) => void act(() => api.removeLiveRecording(id))} />
      </section>
    </div>
  )
}

type Slot = { kind: 'slot'; channelId: string; days: number; time: string; minutes: number; tz?: string; earlyMin?: number; lateMin?: number }

function SlotForm({ channels, onAdd }: { channels: LiveChannel[]; onAdd: (s: Slot) => Promise<void> }) {
  const list = useMemo(() => channels.filter((c) => !c.divider && !c.copyOf), [channels])
  const [open, setOpen] = useState(false)
  const [channelId, setChannelId] = useState('')
  const [days, setDays] = useState(127)
  const [time, setTime] = useState('20:00')
  const [mins, setMins] = useState(60)
  const [early, setEarly] = useState(1)
  const [late, setLate] = useState(2)
  if (!open) {
    return (
      <button className="wx-btn small wx-planner-add" onClick={() => setOpen(true)}>
        <Icon name="plus" size={14} /> Record a time slot
      </button>
    )
  }
  const tz = Intl.DateTimeFormat().resolvedOptions().timeZone
  return (
    <form
      className="wx-planner-slot"
      onSubmit={(e) => {
        e.preventDefault()
        if (!channelId) return
        void onAdd({ kind: 'slot', channelId, days, time, minutes: mins, tz, earlyMin: early, lateMin: late }).then(() => setOpen(false))
      }}
    >
      <label>
        Channel
        <select value={channelId} onChange={(e) => setChannelId(e.target.value)} required>
          <option value="">Pick a channel</option>
          {list.map((c) => (
            <option key={c.id} value={c.id}>
              {c.num ? `${c.num}  ` : ''}
              {c.name}
            </option>
          ))}
        </select>
      </label>
      <fieldset>
        <legend>Days</legend>
        {DAY_NAMES.map((d, i) => (
          <label key={d} className="wx-planner-day">
            <input type="checkbox" checked={!!(days & (1 << i))} onChange={() => setDays(days ^ (1 << i))} />
            {d}
          </label>
        ))}
      </fieldset>
      <label>
        At
        <input type="time" value={time} onChange={(e) => setTime(e.target.value)} required />
      </label>
      <label>
        For
        <select value={mins} onChange={(e) => setMins(Number(e.target.value))}>
          {[15, 30, 45, 60, 90, 120, 150, 180, 240].map((m) => (
            <option key={m} value={m}>
              {m < 60 ? `${m} min` : `${m / 60} h`}
            </option>
          ))}
        </select>
      </label>
      <label>
        Early
        <select value={early} onChange={(e) => setEarly(Number(e.target.value))}>
          {EARLY.map((m) => (
            <option key={m} value={m}>
              {m} min
            </option>
          ))}
        </select>
      </label>
      <label>
        Late
        <select value={late} onChange={(e) => setLate(Number(e.target.value))}>
          {LATE.map((m) => (
            <option key={m} value={m}>
              {m} min
            </option>
          ))}
        </select>
      </label>
      <div className="wx-planner-slot-actions">
        <button className="wx-btn small play" type="submit" disabled={!channelId || days === 0}>
          Record it
        </button>
        <button className="wx-btn small" type="button" onClick={() => setOpen(false)}>
          Cancel
        </button>
      </div>
    </form>
  )
}
