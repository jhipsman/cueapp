package watch

import (
	"database/sql"
	"errors"
	"fmt"
	"time"
)

// Recording states.
const (
	RecScheduled = "scheduled"
	RecRecording = "recording"
	RecDone      = "done"
	RecFailed    = "failed"
	// RecSkipped: one episode of a repeat taken off (kept so the repeat
	// doesn't add it back; it goes once the show is over).
	RecSkipped = "skipped"
)

// Recording is a Live TV show Cue records (or recorded) on the server.
type Recording struct {
	ID        int64     `json:"id"`
	ProfileID int64     `json:"-"`
	StreamID  string    `json:"channelId"`
	Channel   string    `json:"channel"`
	Title     string    `json:"title"`
	Start     time.Time `json:"start"`
	Stop      time.Time `json:"stop"`
	Status    string    `json:"status"`
	File      string    `json:"-"`
	Size      int64     `json:"size"`
	Problem   string    `json:"problem,omitempty"`
	Created   time.Time `json:"created"`
	// PadBefore and PadAfter: seconds it starts before the show and runs
	// on after it.
	PadBefore int `json:"padBefore"`
	PadAfter  int `json:"padAfter"`
	// RuleID is the repeat it came from (0: set by hand).
	RuleID int64 `json:"ruleId,omitempty"`
}

// From and Until are when it really records: the show with its padding.
func (rec Recording) From() time.Time {
	return rec.Start.Add(-time.Duration(rec.PadBefore) * time.Second)
}
func (rec Recording) Until() time.Time {
	return rec.Stop.Add(time.Duration(rec.PadAfter) * time.Second)
}

// ErrRecordingNotFound is returned for a recording that doesn't exist.
var ErrRecordingNotFound = errors.New("that recording doesn't exist")

const recCols = `id, profile_id, stream_id, channel, title, start_at, stop_at, status, file, size, problem, created_at, pad_before, pad_after, rule_id`

func scanRecording(sc interface{ Scan(...any) error }) (Recording, error) {
	var rec Recording
	var start, stop, created string
	if err := sc.Scan(&rec.ID, &rec.ProfileID, &rec.StreamID, &rec.Channel, &rec.Title, &start, &stop, &rec.Status, &rec.File, &rec.Size, &rec.Problem, &created, &rec.PadBefore, &rec.PadAfter, &rec.RuleID); err != nil {
		return rec, err
	}
	rec.Start, _ = time.Parse(time.RFC3339, start)
	rec.Stop, _ = time.Parse(time.RFC3339, stop)
	rec.Created, _ = time.Parse(time.RFC3339, created)
	return rec, nil
}

// AddRecording schedules a show. The same show again takes the new padding
// while it's still to come, and puts back an episode a repeat skipped.
func (r *Repo) AddRecording(rec Recording) (Recording, error) {
	_, err := r.db.Exec(`INSERT INTO live_recordings (profile_id, stream_id, channel, title, start_at, stop_at, created_at, pad_before, pad_after, rule_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
		ON CONFLICT(stream_id, start_at) DO UPDATE SET
			pad_before = CASE WHEN status IN ('scheduled', 'skipped') THEN excluded.pad_before ELSE pad_before END,
			pad_after  = CASE WHEN status IN ('scheduled', 'skipped', 'recording') THEN excluded.pad_after ELSE pad_after END,
			status     = CASE WHEN status = 'skipped' THEN 'scheduled' ELSE status END`,
		rec.ProfileID, rec.StreamID, rec.Channel, rec.Title, rec.Start.UTC().Format(time.RFC3339), rec.Stop.UTC().Format(time.RFC3339), time.Now().UTC().Format(time.RFC3339),
		rec.PadBefore, rec.PadAfter, rec.RuleID)
	if err != nil {
		return Recording{}, fmt.Errorf("schedule recording: %w", err)
	}
	return scanRecording(r.db.QueryRow(`SELECT `+recCols+` FROM live_recordings WHERE stream_id = ? AND start_at = ?`, rec.StreamID, rec.Start.UTC().Format(time.RFC3339)))
}

// AddRuleRecording schedules a show a repeat found, unless it's there
// already (skipped included). It says whether it added it.
func (r *Repo) AddRuleRecording(rec Recording) (bool, error) {
	res, err := r.db.Exec(`INSERT OR IGNORE INTO live_recordings (profile_id, stream_id, channel, title, start_at, stop_at, created_at, pad_before, pad_after, rule_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
		rec.ProfileID, rec.StreamID, rec.Channel, rec.Title, rec.Start.UTC().Format(time.RFC3339), rec.Stop.UTC().Format(time.RFC3339), time.Now().UTC().Format(time.RFC3339),
		rec.PadBefore, rec.PadAfter, rec.RuleID)
	if err != nil {
		return false, fmt.Errorf("schedule recording: %w", err)
	}
	n, _ := res.RowsAffected()
	return n > 0, nil
}

// Recordings is every recording, newest show first (skipped ones left out).
func (r *Repo) Recordings() ([]Recording, error) {
	return r.recordings(`SELECT `+recCols+` FROM live_recordings WHERE status != ? ORDER BY start_at DESC`, RecSkipped)
}

// AllRecordings is every recording, skipped ones too, newest show first.
func (r *Repo) AllRecordings() ([]Recording, error) {
	return r.recordings(`SELECT ` + recCols + ` FROM live_recordings ORDER BY start_at DESC`)
}

// RecordingsDue is the scheduled ones whose padded start is before now and
// whose padded end hasn't come.
func (r *Repo) RecordingsDue(now time.Time) ([]Recording, error) {
	list, err := r.recordings(`SELECT `+recCols+` FROM live_recordings WHERE status = ? AND start_at <= ? ORDER BY start_at`,
		RecScheduled, now.Add(maxPadBefore).UTC().Format(time.RFC3339))
	if err != nil {
		return nil, err
	}
	out := list[:0]
	for _, rec := range list {
		if !rec.From().After(now) && rec.Until().After(now) {
			out = append(out, rec)
		}
	}
	return out, nil
}

// maxPadBefore is the most a recording may start early.
const maxPadBefore = 30 * time.Minute

func (r *Repo) recordings(q string, args ...any) ([]Recording, error) {
	rows, err := r.db.Query(q, args...)
	if err != nil {
		return nil, fmt.Errorf("list recordings: %w", err)
	}
	defer rows.Close()
	out := []Recording{}
	for rows.Next() {
		rec, err := scanRecording(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, rec)
	}
	return out, rows.Err()
}

// Recording is one recording.
func (r *Repo) Recording(id int64) (Recording, error) {
	rec, err := scanRecording(r.db.QueryRow(`SELECT `+recCols+` FROM live_recordings WHERE id = ?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return Recording{}, ErrRecordingNotFound
	}
	return rec, err
}

// SetRecordingState records how a recording is going.
func (r *Repo) SetRecordingState(id int64, status, file string, size int64, problem string) error {
	_, err := r.db.Exec(`UPDATE live_recordings SET status = ?, file = ?, size = ?, problem = ? WHERE id = ?`, status, file, size, problem, id)
	return err
}

// DeleteRecording forgets a recording (its file is the caller's to remove).
func (r *Repo) DeleteRecording(id int64) error {
	_, err := r.db.Exec(`DELETE FROM live_recordings WHERE id = ?`, id)
	return err
}

// InterruptedRecordings is the ones left "recording" (Cue stopped during
// them).
func (r *Repo) InterruptedRecordings() ([]Recording, error) {
	return r.recordings(`SELECT `+recCols+` FROM live_recordings WHERE status = ?`, RecRecording)
}

// MissedRecordings is the scheduled ones whose show (and padding) ended
// without them.
func (r *Repo) MissedRecordings(now time.Time) ([]Recording, error) {
	list, err := r.recordings(`SELECT `+recCols+` FROM live_recordings WHERE status = ? AND stop_at <= ?`, RecScheduled, now.UTC().Format(time.RFC3339))
	if err != nil {
		return nil, err
	}
	out := list[:0]
	for _, rec := range list {
		if !rec.Until().After(now) {
			out = append(out, rec)
		}
	}
	return out, nil
}

// SkipRecording takes one episode of a repeat off, so it isn't added back.
func (r *Repo) SkipRecording(id int64) error {
	_, err := r.db.Exec(`UPDATE live_recordings SET status = ? WHERE id = ? AND status = ?`, RecSkipped, id, RecScheduled)
	return err
}

// ClearSkipped forgets skipped episodes whose show is over.
func (r *Repo) ClearSkipped(now time.Time) error {
	_, err := r.db.Exec(`DELETE FROM live_recordings WHERE status = ? AND stop_at < ?`, RecSkipped, now.UTC().Format(time.RFC3339))
	return err
}

// DropRuleRecordings takes off the episodes a repeat scheduled that haven't
// started (stopping the repeat). Ones recording or recorded stay.
func (r *Repo) DropRuleRecordings(ruleID int64) error {
	_, err := r.db.Exec(`DELETE FROM live_recordings WHERE rule_id = ? AND status IN (?, ?)`, ruleID, RecScheduled, RecSkipped)
	return err
}

// ---- Repeats

// RecordingRule is a repeat: a show every time it airs, or a channel's
// time slot on the days picked.
type RecordingRule struct {
	ID         int64     `json:"id"`
	ProfileID  int64     `json:"-"`
	Kind       string    `json:"kind"` // RuleShow or RuleSlot
	Title      string    `json:"title"`
	StreamID   string    `json:"channelId"`
	AnyChannel bool      `json:"anyChannel"`
	Days       int       `json:"days"` // bit 0 Sunday ... bit 6 Saturday
	At         string    `json:"time,omitempty"`
	Minutes    int       `json:"minutes,omitempty"`
	TZ         string    `json:"tz,omitempty"`
	PadBefore  int       `json:"padBefore"`
	PadAfter   int       `json:"padAfter"`
	Created    time.Time `json:"created"`
}

// The kinds of repeat.
const (
	RuleShow = "show"
	RuleSlot = "slot"
)

// ErrRuleNotFound is returned for a repeat that doesn't exist.
var ErrRuleNotFound = errors.New("that repeat doesn't exist")

const ruleCols = `id, profile_id, kind, title, stream_id, any_channel, days, at_time, minutes, tz, pad_before, pad_after, created_at`

func scanRule(sc interface{ Scan(...any) error }) (RecordingRule, error) {
	var x RecordingRule
	var created string
	err := sc.Scan(&x.ID, &x.ProfileID, &x.Kind, &x.Title, &x.StreamID, &x.AnyChannel, &x.Days, &x.At, &x.Minutes, &x.TZ, &x.PadBefore, &x.PadAfter, &created)
	x.Created, _ = time.Parse(time.RFC3339, created)
	return x, err
}

// AddRecordingRule saves a repeat. The same show (or the same slot) again
// changes the one there is.
func (r *Repo) AddRecordingRule(x RecordingRule) (RecordingRule, error) {
	var id int64
	err := r.db.QueryRow(`SELECT id FROM live_recording_rules WHERE kind = ? AND (
			(kind = 'show' AND lower(title) = lower(?)) OR
			(kind = 'slot' AND stream_id = ? AND at_time = ? AND minutes = ?))`,
		x.Kind, x.Title, x.StreamID, x.At, x.Minutes).Scan(&id)
	switch {
	case err == nil:
		_, err = r.db.Exec(`UPDATE live_recording_rules SET title = ?, stream_id = ?, any_channel = ?, days = ?, tz = ?, pad_before = ?, pad_after = ? WHERE id = ?`,
			x.Title, x.StreamID, x.AnyChannel, x.Days, x.TZ, x.PadBefore, x.PadAfter, id)
	case errors.Is(err, sql.ErrNoRows):
		var res sql.Result
		res, err = r.db.Exec(`INSERT INTO live_recording_rules (profile_id, kind, title, stream_id, any_channel, days, at_time, minutes, tz, pad_before, pad_after, created_at)
			VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
			x.ProfileID, x.Kind, x.Title, x.StreamID, x.AnyChannel, x.Days, x.At, x.Minutes, x.TZ, x.PadBefore, x.PadAfter, time.Now().UTC().Format(time.RFC3339))
		if err == nil {
			id, err = res.LastInsertId()
		}
	}
	if err != nil {
		return RecordingRule{}, fmt.Errorf("save repeat: %w", err)
	}
	return r.RecordingRule(id)
}

// RecordingRule is one repeat.
func (r *Repo) RecordingRule(id int64) (RecordingRule, error) {
	x, err := scanRule(r.db.QueryRow(`SELECT `+ruleCols+` FROM live_recording_rules WHERE id = ?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return RecordingRule{}, ErrRuleNotFound
	}
	return x, err
}

// RecordingRules is every repeat, oldest first.
func (r *Repo) RecordingRules() ([]RecordingRule, error) {
	rows, err := r.db.Query(`SELECT ` + ruleCols + ` FROM live_recording_rules ORDER BY id`)
	if err != nil {
		return nil, fmt.Errorf("list repeats: %w", err)
	}
	defer rows.Close()
	out := []RecordingRule{}
	for rows.Next() {
		x, err := scanRule(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, x)
	}
	return out, rows.Err()
}

// DeleteRecordingRule stops a repeat: the episodes it scheduled that haven't
// started go too.
func (r *Repo) DeleteRecordingRule(id int64) error {
	if err := r.DropRuleRecordings(id); err != nil {
		return err
	}
	_, err := r.db.Exec(`DELETE FROM live_recording_rules WHERE id = ?`, id)
	return err
}
