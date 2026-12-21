package watch

import (
	"fmt"
	"time"
)

// EpisodeAlert is an episode a profile asked to be told about ("Notify me"
// on an episode not out yet). Ready is set once Cue found it plays.
type EpisodeAlert struct {
	ProfileID    int64
	TMDBID       int
	Season       int
	Episode      int
	ShowTitle    string
	EpisodeTitle string
	AirDate      string
	Created      time.Time
	Ready        time.Time // zero until it plays
}

// SetEpisodeAlert turns "Notify me" on (keeping the episode's name and air
// date, which the alert round reads) or off for an episode.
func (r *Repo) SetEpisodeAlert(a EpisodeAlert, on bool) error {
	if !on {
		_, err := r.db.Exec(`DELETE FROM episode_alerts WHERE profile_id = ? AND tmdb_id = ? AND season = ? AND episode = ?`,
			a.ProfileID, a.TMDBID, a.Season, a.Episode)
		return err
	}
	_, err := r.db.Exec(`INSERT INTO episode_alerts (profile_id, tmdb_id, season, episode, show_title, episode_title, air_date, created_at)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?)
		ON CONFLICT (profile_id, tmdb_id, season, episode) DO UPDATE SET
			show_title = excluded.show_title, episode_title = excluded.episode_title, air_date = excluded.air_date`,
		a.ProfileID, a.TMDBID, a.Season, a.Episode, a.ShowTitle, a.EpisodeTitle, a.AirDate, time.Now().UTC().Format(time.RFC3339))
	return err
}

// UpdateEpisodeAirDate keeps a newer air date for every profile's alert on
// an episode (TMDB moves dates).
func (r *Repo) UpdateEpisodeAirDate(tmdbID, season, episode int, airDate, title string) error {
	_, err := r.db.Exec(`UPDATE episode_alerts SET air_date = ?, episode_title = CASE WHEN ? = '' THEN episode_title ELSE ? END
		WHERE tmdb_id = ? AND season = ? AND episode = ?`, airDate, title, title, tmdbID, season, episode)
	return err
}

// EpisodeReady notes that an alerted episode plays now.
func (r *Repo) EpisodeReady(profileID int64, tmdbID, season, episode int) error {
	_, err := r.db.Exec(`UPDATE episode_alerts SET ready_at = ? WHERE profile_id = ? AND tmdb_id = ? AND season = ? AND episode = ?`,
		time.Now().UTC().Format(time.RFC3339), profileID, tmdbID, season, episode)
	return err
}

// EpisodeAlerts is a profile's episode alerts (every profile's when
// profileID is 0), oldest first.
func (r *Repo) EpisodeAlerts(profileID int64) ([]EpisodeAlert, error) {
	q := `SELECT profile_id, tmdb_id, season, episode, show_title, episode_title, air_date, created_at, ready_at FROM episode_alerts`
	var args []any
	if profileID != 0 {
		q += ` WHERE profile_id = ?`
		args = append(args, profileID)
	}
	rows, err := r.db.Query(q+` ORDER BY created_at, tmdb_id, season, episode`, args...)
	if err != nil {
		return nil, fmt.Errorf("read episode alerts: %w", err)
	}
	defer rows.Close()
	var out []EpisodeAlert
	for rows.Next() {
		var a EpisodeAlert
		var created, ready string
		if err := rows.Scan(&a.ProfileID, &a.TMDBID, &a.Season, &a.Episode, &a.ShowTitle, &a.EpisodeTitle, &a.AirDate, &created, &ready); err != nil {
			return nil, err
		}
		a.Created, _ = time.Parse(time.RFC3339, created)
		a.Ready, _ = time.Parse(time.RFC3339, ready)
		out = append(out, a)
	}
	return out, rows.Err()
}

// ShowEpisodeAlerts is which episodes of a show a profile asked about.
func (r *Repo) ShowEpisodeAlerts(profileID int64, tmdbID int) map[[2]int]bool {
	out := map[[2]int]bool{}
	rows, err := r.db.Query(`SELECT season, episode FROM episode_alerts WHERE profile_id = ? AND tmdb_id = ?`, profileID, tmdbID)
	if err != nil {
		return out
	}
	defer rows.Close()
	for rows.Next() {
		var s, e int
		if rows.Scan(&s, &e) == nil {
			out[[2]int{s, e}] = true
		}
	}
	return out
}
