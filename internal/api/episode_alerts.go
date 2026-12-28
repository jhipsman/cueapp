package api

import (
	"context"
	"fmt"
	"log/slog"
	"net/http"
	"strconv"
	"time"

	"github.com/jhipsman/cueapp/internal/metadata"
	"github.com/jhipsman/cueapp/internal/watch"
)

// Episodes not out yet. Each says when it's coming ("Coming Friday",
// "Coming Jan 9"), and the show's page names the next one; any of them can
// be marked Notify me (per profile). Being told on the air date isn't
// enough: an episode that aired at 9 PM often has nothing to play until the
// next morning. So the hourly alert round (push.go) looks for each one once
// its day has come, and only when it actually plays here (on a service the
// profile has, or a version found to stream, sent to Premiumize ahead of
// time when it isn't there yet) does it go on Home's "Out now" row, with a
// phone alert where those are on. Watching it clears it.

const (
	// episodeAlertChecks: at most this many aired episodes are looked for
	// in one round (each is a search of the add-ons and indexers).
	episodeAlertChecks = 8
	// episodeAlertGiveUp: an episode with nothing to play this long after
	// it aired stops being looked for (and the profile is told).
	episodeAlertGiveUp = 14 * 24 * time.Hour
)

// comingLabel is what an episode not out yet says about its day: "Coming
// tomorrow", "Coming Friday" (this week), "Coming Jan 9", or "Coming soon"
// when TMDB has no day yet. "" for one already out.
func comingLabel(date string, now time.Time) string {
	if date == "" {
		return "Coming soon"
	}
	day, err := time.ParseInLocation("2006-01-02", date, now.Location())
	if err != nil {
		return "Coming soon"
	}
	today := time.Date(now.Year(), now.Month(), now.Day(), 0, 0, 0, 0, now.Location())
	days := int(day.Sub(today).Hours()/24 + 0.5)
	switch {
	case days <= 0:
		return ""
	case days == 1:
		return "Coming tomorrow"
	case days < 7:
		return "Coming " + day.Weekday().String()
	case day.Year() == now.Year() || days < 120:
		return "Coming " + day.Format("Jan 2")
	default:
		return "Coming " + day.Format("Jan 2, 2006")
	}
}

// episodeCode is "S2:E3", as the apps write it.
func episodeCode(season, episode int) string {
	return fmt.Sprintf("S%d:E%d", season, episode)
}

// PUT and DELETE /api/watch/notify/tv/{tmdbId}/{season}/{episode}: tell this
// profile when the episode can be watched here (or not any more).
func (s *Server) handleEpisodeNotify(w http.ResponseWriter, r *http.Request) {
	pid, ok := s.watchProfile(w, r)
	if !ok {
		return
	}
	tmdbID, err1 := strconv.Atoi(r.PathValue("tmdbId"))
	season, err2 := strconv.Atoi(r.PathValue("season"))
	episode, err3 := strconv.Atoi(r.PathValue("episode"))
	if err1 != nil || err2 != nil || err3 != nil || tmdbID <= 0 || season < 0 || episode < 1 {
		writeError(w, http.StatusBadRequest, "That isn't a valid episode.")
		return
	}
	on := r.Method == http.MethodPut
	a := watch.EpisodeAlert{ProfileID: pid, TMDBID: tmdbID, Season: season, Episode: episode}
	if on {
		if s.ageBlocked(w, r, watch.KindTV, tmdbID) {
			return
		}
		tm := s.TMDB()
		if tm == nil {
			writeError(w, http.StatusConflict, "Notify me needs a TMDB key, in Settings.")
			return
		}
		d, err := tm.GetShowFull(r.Context(), tmdbID)
		if err != nil {
			writeUpstreamError(w, "look the show up on TMDB", err)
			return
		}
		a.ShowTitle = d.Name
		found := false
		if eps, err := tm.GetSeasonCached(r.Context(), tmdbID, season); err == nil {
			for _, e := range eps {
				if e.Episode == episode {
					a.EpisodeTitle, a.AirDate, found = e.Name, e.AirDate, true
				}
			}
		}
		// The next episode is sometimes announced before its season's list
		// has it.
		if n := d.NextEpisodeToAir; !found && n != nil && n.Season == season && n.Episode == episode {
			a.EpisodeTitle, a.AirDate, found = n.Name, n.AirDate, true
		}
		if !found {
			writeError(w, http.StatusNotFound, "TMDB doesn't list that episode.")
			return
		}
	}
	if err := s.WatchRepo.SetEpisodeAlert(a, on); err != nil {
		writeError(w, http.StatusInternalServerError, "Couldn't save that.")
		return
	}
	writeJSON(w, http.StatusOK, map[string]bool{"notify": on})
}

// nextUp is the show's next episode not out yet, for its page ("S3:E4 ·
// Coming Friday"), with whether this profile asked to be told. nil when
// none is announced.
func (s *Server) nextUp(d *metadata.ShowFull, pid int64, now time.Time) *watchEpisode {
	n := d.NextEpisodeToAir
	if n == nil || n.Episode < 1 || aired(n.AirDate) {
		return nil
	}
	e := &watchEpisode{Season: n.Season, Episode: n.Episode, Title: n.Name, AirDate: n.AirDate, Coming: comingLabel(n.AirDate, now)}
	e.Notify = s.WatchRepo.ShowEpisodeAlerts(pid, d.TMDBID)[[2]int{n.Season, n.Episode}]
	return e
}

// readyEpisodeCards is a profile's alerted episodes that play now, as cards
// for the "Out now" row (newest first).
func (s *Server) readyEpisodeCards(ctx context.Context, pid int64) []watchCard {
	alerts, err := s.WatchRepo.EpisodeAlerts(pid)
	if err != nil {
		return nil
	}
	tm := s.TMDB()
	var out []watchCard
	for i := len(alerts) - 1; i >= 0; i-- {
		a := alerts[i]
		if a.Ready.IsZero() {
			continue
		}
		c := watchCard{Kind: watch.KindTV, TMDBID: a.TMDBID, Title: a.ShowTitle}
		if tm != nil {
			if d, err := tm.GetShowFull(ctx, a.TMDBID); err == nil {
				c = showCard(d.Show)
			}
		}
		c.Season, c.Episode, c.EpisodeTitle, c.New, c.OutNow = a.Season, a.Episode, a.EpisodeTitle, true, true
		out = append(out, c)
	}
	return out
}

// episodeAlertRound, hourly: every profile's alerted episodes whose day has
// come are looked for, and those that play now are put on Out now, with a
// phone alert. It reports the profiles told, to wake their devices.
func (s *Server) episodeAlertRound(ctx context.Context, now time.Time) map[int64]bool {
	told := map[int64]bool{}
	alerts, err := s.WatchRepo.EpisodeAlerts(0)
	if err != nil || len(alerts) == 0 {
		return told
	}
	tm := s.TMDB()
	today := now.Format("2006-01-02")
	checks := 0
	for _, a := range alerts {
		if ctx.Err() != nil {
			break
		}
		if !a.Ready.IsZero() {
			continue
		}
		// TMDB moves days, and fills in ones not announced.
		if tm != nil {
			if eps, err := tm.GetSeasonCached(ctx, a.TMDBID, a.Season); err == nil {
				for _, e := range eps {
					if e.Episode == a.Episode && e.AirDate != "" && e.AirDate != a.AirDate {
						a.AirDate = e.AirDate
						_ = s.WatchRepo.UpdateEpisodeAirDate(a.TMDBID, a.Season, a.Episode, e.AirDate, e.Name)
					}
				}
			}
		}
		if a.AirDate == "" || a.AirDate > today {
			continue
		}
		link := fmt.Sprintf("/watch/tv/%d", a.TMDBID)
		code := episodeCode(a.Season, a.Episode)
		if day, err := time.ParseInLocation("2006-01-02", a.AirDate, now.Location()); err == nil && now.Sub(day) > episodeAlertGiveUp {
			key := fmt.Sprintf("ep-missing:%d:%d:%d", a.TMDBID, a.Season, a.Episode)
			if ok, _ := s.WatchRepo.QueueAlert(a.ProfileID, key, "Cue couldn't find "+code+" of "+a.ShowTitle,
				"It aired "+niceDate(a.AirDate, now)+", but nothing to play has turned up. Try Play on its page.", link); ok {
				told[a.ProfileID] = true
			}
			_ = s.WatchRepo.SetEpisodeAlert(a, false)
			continue
		}
		if checks >= episodeAlertChecks {
			continue
		}
		checks++
		plays, onService := s.episodePlays(ctx, a, link)
		if !plays {
			continue
		}
		if err := s.WatchRepo.EpisodeReady(a.ProfileID, a.TMDBID, a.Season, a.Episode); err != nil {
			continue
		}
		body := "Ready to watch on Cue."
		if onService {
			body = "Out now on your streaming service."
		}
		if a.EpisodeTitle != "" {
			body = a.EpisodeTitle + " · " + body
		}
		// The same key as Get it ready's alert (play_prepare.go): told once.
		key := fmt.Sprintf("ready:ep:%d:%d:%d", a.TMDBID, a.Season, a.Episode)
		if ok, _ := s.WatchRepo.QueueAlert(a.ProfileID, key, code+" of "+a.ShowTitle+" is out", body, link); ok {
			told[a.ProfileID] = true
		}
	}
	return told
}

// episodePlays says whether an aired episode can be watched now: on a
// service the profile has, or with a version to stream here. One found but
// not in Premiumize's cloud yet is sent there (and plays by a later round).
var episodePlaysFn = func(s *Server, ctx context.Context, a watch.EpisodeAlert, link string) (plays, onService bool) {
	if s.onMyService(ctx, watch.KindTV, a.TMDBID, s.WatchRepo.ProfileStreamPrefs(a.ProfileID).Services) {
		return true, true
	}
	t, status, _ := s.tmdbEpisodeTarget(ctx, a.TMDBID, a.Season, a.Episode)
	if status != 0 {
		return false, false
	}
	if e, ok := playCache.get(t.key); ok && len(e.candidates) > 0 {
		return true, false
	}
	lctx, cancel := context.WithTimeout(inBackground(ctx), 90*time.Second)
	defer cancel()
	pm := s.premiumizeClient()
	if pm != nil {
		st, err := s.startPrepare(lctx, t, a.ProfileID, link)
		if err != nil {
			slog.Info("alerts: episode", "title", t.label, "err", err)
		}
		return err == nil && st.State == "ready", false
	}
	if len(s.savedAddons()) == 0 {
		return false, false
	}
	entry, err := playLookups.do(t.key, func() (playEntry, error) { return s.findStreamable(lctx, nil, t) })
	if err != nil || len(entry.candidates) == 0 || entry.limited {
		return false, false
	}
	playCache.put(t.key, entry)
	return true, false
}

func (s *Server) episodePlays(ctx context.Context, a watch.EpisodeAlert, link string) (bool, bool) {
	return episodePlaysFn(s, ctx, a, link)
}
