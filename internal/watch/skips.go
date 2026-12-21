package watch

import (
	"database/sql"
	"errors"
	"fmt"
	"time"
)

// SkipMark is a learned intro (Start to End seconds) or credits (starting
// End seconds before the end) for a show's season or a movie.
type SkipMark struct {
	Start, End float64
	// Marked: the viewer marked it on purpose (OK at the start and the
	// end), rather than Cue learning it from a jump.
	Marked    bool
	UpdatedAt time.Time
}

// SetSkipMark keeps a learned mark, replacing the one before. A learned
// mark never replaces one the viewer marked for the same season.
func (r *Repo) SetSkipMark(kind string, tmdbID, season int, segment string, start, end float64) error {
	_, err := r.db.Exec(`INSERT INTO skip_marks (kind, tmdb_id, season, segment, start_sec, end_sec, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)
		ON CONFLICT(kind, tmdb_id, season, segment) DO UPDATE SET start_sec = excluded.start_sec, end_sec = excluded.end_sec, updated_at = excluded.updated_at
		WHERE skip_marks.marked = 0`,
		kind, tmdbID, season, segment, start, end, time.Now().UTC().Format(time.RFC3339))
	if err != nil {
		return fmt.Errorf("save skip mark: %w", err)
	}
	return nil
}

// MarkSkip keeps a mark the viewer made on purpose, replacing whatever was
// there for the season (learned or marked).
func (r *Repo) MarkSkip(kind string, tmdbID, season int, segment string, start, end float64) error {
	_, err := r.db.Exec(`INSERT INTO skip_marks (kind, tmdb_id, season, segment, start_sec, end_sec, updated_at, marked) VALUES (?, ?, ?, ?, ?, ?, ?, 1)
		ON CONFLICT(kind, tmdb_id, season, segment) DO UPDATE SET start_sec = excluded.start_sec, end_sec = excluded.end_sec, updated_at = excluded.updated_at, marked = 1`,
		kind, tmdbID, season, segment, start, end, time.Now().UTC().Format(time.RFC3339))
	if err != nil {
		return fmt.Errorf("mark skip: %w", err)
	}
	return nil
}

// ForgetSkipMarks drops a show's (or movie's) marks for a segment, in every
// season, learned or marked, so Cue starts over from TheIntroDB.
func (r *Repo) ForgetSkipMarks(kind string, tmdbID int, segment string) error {
	if _, err := r.db.Exec(`DELETE FROM skip_marks WHERE kind = ? AND tmdb_id = ? AND segment = ?`, kind, tmdbID, segment); err != nil {
		return fmt.Errorf("forget skip marks: %w", err)
	}
	return nil
}

// SkipMarkFor is the learned mark for the season, or else the show's most
// recent one from another season (intros rarely change; one the viewer
// marked wins over a learned one there); ok false when none.
func (r *Repo) SkipMarkFor(kind string, tmdbID, season int, segment string) (SkipMark, bool, error) {
	var m SkipMark
	var at string
	err := r.db.QueryRow(`SELECT start_sec, end_sec, marked, updated_at FROM skip_marks WHERE kind = ? AND tmdb_id = ? AND segment = ?
		ORDER BY (season = ?) DESC, marked DESC, updated_at DESC LIMIT 1`, kind, tmdbID, segment, season).Scan(&m.Start, &m.End, &m.Marked, &at)
	if errors.Is(err, sql.ErrNoRows) {
		return SkipMark{}, false, nil
	}
	if err != nil {
		return SkipMark{}, false, err
	}
	m.UpdatedAt, _ = time.Parse(time.RFC3339, at)
	return m, true, nil
}
