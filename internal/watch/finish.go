package watch

import (
	"fmt"
	"time"
)

// StoppedFilm is a film someone stopped part-way through.
type StoppedFilm struct {
	ProfileID int64
	Progress
}

// StoppedFilms is every profile's film progress last saved between from
// and to (finished or not; the caller decides what counts).
func (r *Repo) StoppedFilms(from, to time.Time) ([]StoppedFilm, error) {
	rows, err := r.db.Query(`SELECT profile_id, `+progressCols+` FROM watch_progress
		WHERE kind = ? AND updated_at >= ? AND updated_at < ? ORDER BY updated_at`,
		KindMovie, from.UTC().Format(time.RFC3339), to.UTC().Format(time.RFC3339))
	if err != nil {
		return nil, fmt.Errorf("stopped films: %w", err)
	}
	defer rows.Close()
	var out []StoppedFilm
	for rows.Next() {
		var pid int64
		var p Progress
		var at string
		if err := rows.Scan(&pid, &p.Kind, &p.TMDBID, &p.Season, &p.Episode, &p.Position, &p.Duration, &p.Title, &p.EpisodeTitle, &p.PosterPath, &p.BackdropPath, &at); err != nil {
			return nil, err
		}
		p.UpdatedAt, _ = time.Parse(time.RFC3339, at)
		out = append(out, StoppedFilm{ProfileID: pid, Progress: p})
	}
	return out, rows.Err()
}
