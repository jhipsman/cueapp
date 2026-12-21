package api

import (
	"context"
	"log/slog"
	"math"
	"net/http"
	"strconv"
	"sync"
	"time"

	"github.com/jhipsman/cueapp/internal/introdb"
	"github.com/jhipsman/cueapp/internal/watch"
)

// Skip intro and Next episode during the credits. The times come from
// TheIntroDB when its users have submitted them, and otherwise from what this
// household has skipped before in the same show (a jump over the intro,
// Next episode pressed during the credits), kept per season.

// maxEpisodeCredits is the longest an episode's end credits are taken to be,
// in seconds. Anything earlier (Next pressed with 9 minutes to go, a time
// for another cut) is a guess that offers the next episode mid-scene, so it
// is neither learned nor used.
const maxEpisodeCredits = 240

var introDBOnce = sync.OnceValue(func() *introdb.Client { return introdb.New("") })

// skipsAnswer is in seconds. Credits are where they start, or how long
// before the end (when only that was learned and the video's length isn't
// known yet).
type skipsAnswer struct {
	Intro          *introdb.Segment `json:"intro,omitempty"`
	Recap          *introdb.Segment `json:"recap,omitempty"`
	CreditsStart   float64          `json:"creditsStart,omitempty"`
	CreditsFromEnd float64          `json:"creditsFromEnd,omitempty"`
	Source         string           `json:"source,omitempty"` // "theintrodb", "learned" or both
	// The viewer marked these on purpose (Mark the intro / Credits start
	// here): the TV offers to forget them, and takes marked credits as
	// they are, however long.
	IntroMarked   bool `json:"introMarked,omitempty"`
	CreditsMarked bool `json:"creditsMarked,omitempty"`
}

// Marking by hand: how far in an intro can start (after a long cold open),
// how long it can be, and how long marked credits can be (with a scene
// after them, say).
const (
	maxMarkedIntroStart = 1200
	minMarkedIntro      = 5
	maxMarkedIntro      = 300
	maxMarkedCredits    = 900
)

// GET /api/watch/skips/{kind}/{tmdbId}?season=&episode=&duration=
func (s *Server) handleWatchSkips(w http.ResponseWriter, r *http.Request) {
	kind, tmdbID, ok := watchKind(w, r)
	if !ok {
		return
	}
	season, _ := strconv.Atoi(r.URL.Query().Get("season"))
	episode, _ := strconv.Atoi(r.URL.Query().Get("episode"))
	duration, _ := strconv.ParseFloat(r.URL.Query().Get("duration"), 64)
	if kind == watch.KindMovie {
		season, episode = 0, 0
	}
	ctx, cancel := context.WithTimeout(r.Context(), 4*time.Second)
	defer cancel()

	var out skipsAnswer
	// What this household skipped in the show comes first: it's from the
	// same files, where TheIntroDB's times may be for another cut.
	if kind == watch.KindTV {
		if m, ok, err := s.WatchRepo.SkipMarkFor(kind, tmdbID, season, "intro"); err == nil && ok {
			start := learnedIntroStart(m.Start, m.End)
			if m.Marked {
				start = m.Start // where they said it starts
			}
			out.Intro = &introdb.Segment{Start: start, End: m.End}
			out.IntroMarked = m.Marked
			out.Source = "learned"
		}
	}
	if m, ok, err := s.WatchRepo.SkipMarkFor(kind, tmdbID, season, "credits"); err == nil && ok && (m.Marked || kind != watch.KindTV || m.End <= maxEpisodeCredits) {
		out.CreditsMarked = m.Marked
		if duration > 0 {
			out.CreditsStart = duration - m.End
		} else {
			out.CreditsFromEnd = m.End
		}
		out.Source = "learned"
	}
	// TheIntroDB, only with the video's length: without it the times can
	// be for another cut, minutes off.
	if duration >= 300 && (out.Intro == nil || out.CreditsStart == 0) {
		seg, err := introDBOnce().Get(ctx, tmdbID, season, episode, duration)
		if err != nil {
			slog.Info("watch: TheIntroDB", "err", err)
		}
		used := false
		if out.Intro == nil && seg.Intro != nil && seg.Intro.End > 0 && seg.Intro.End < duration {
			out.Intro = &introdb.Segment{Start: max(seg.Intro.Start, 0), End: seg.Intro.End}
			used = true
		}
		if out.Intro != nil && seg.Recap != nil && seg.Recap.End > 0 && seg.Recap.End <= out.Intro.Start+5 {
			out.Recap = &introdb.Segment{Start: max(seg.Recap.Start, 0), End: seg.Recap.End}
			used = true
		} else if out.Intro == nil && seg.Recap != nil && seg.Recap.End > 0 && seg.Recap.End < duration {
			out.Recap = &introdb.Segment{Start: max(seg.Recap.Start, 0), End: seg.Recap.End}
			used = true
		}
		if out.CreditsStart == 0 && out.CreditsFromEnd == 0 && seg.Credits != nil && seg.Credits.Start > duration/2 && seg.Credits.Start < duration &&
			(kind != watch.KindTV || duration-seg.Credits.Start <= maxEpisodeCredits) {
			out.CreditsStart = seg.Credits.Start
			used = true
		}
		if used {
			if out.Source != "" {
				out.Source += "+theintrodb"
			} else {
				out.Source = "theintrodb"
			}
		}
	}
	writeJSON(w, http.StatusOK, out)
}

// POST /api/watch/skips/learn {"kind","tmdbId","season","segment","start","end","duration","marked"}:
// the household skipped an intro (start to end) or the credits (pressed
// Next at start, of duration). Implausible ones are ignored. With marked,
// the viewer marked it on purpose (OK at the intro's start and end, or
// Credits start here): it replaces what was there, and a later jump never
// replaces it.
func (s *Server) handleLearnSkip(w http.ResponseWriter, r *http.Request) {
	if _, ok := s.watchProfile(w, r); !ok {
		return
	}
	var req struct {
		Kind     string  `json:"kind"`
		TMDBID   int     `json:"tmdbId"`
		Season   int     `json:"season"`
		Segment  string  `json:"segment"`
		Start    float64 `json:"start"`
		End      float64 `json:"end"`
		Duration float64 `json:"duration"`
		Marked   bool    `json:"marked"`
	}
	if err := decodeJSON(r, &req); err != nil || (req.Kind != watch.KindMovie && req.Kind != watch.KindTV) || req.TMDBID <= 0 {
		writeError(w, http.StatusBadRequest, "That request couldn't be read.")
		return
	}
	if req.Kind == watch.KindMovie {
		req.Season = 0
	}
	var err error
	switch {
	case req.Marked && req.Segment == "intro" && req.Kind == watch.KindTV && req.Start >= 0 && req.Start < maxMarkedIntroStart &&
		req.End-req.Start >= minMarkedIntro && req.End-req.Start <= maxMarkedIntro:
		err = s.WatchRepo.MarkSkip(req.Kind, req.TMDBID, req.Season, "intro", req.Start, req.End)
	case req.Marked && req.Segment == "credits" && req.Duration > 0 && req.Start >= req.Duration/2 &&
		req.Duration-req.Start >= minMarkedIntro && req.Duration-req.Start <= maxMarkedCredits:
		err = s.WatchRepo.MarkSkip(req.Kind, req.TMDBID, req.Season, "credits", 0, req.Duration-req.Start)
	case req.Marked:
		writeError(w, http.StatusBadRequest, "That doesn't look like an intro or credits.")
		return
	case req.Segment == "intro" && req.Kind == watch.KindTV && req.Start >= 0 && req.Start < 480 && req.End-req.Start >= 15 && req.End-req.Start <= 200:
		// A jump over the intro starts wherever the viewer was when they
		// jumped, often part-way through it. The same intro learned again
		// keeps the earliest start seen, so Skip intro creeps back to where
		// the intro really begins.
		if m, ok, err := s.WatchRepo.SkipMarkFor(req.Kind, req.TMDBID, req.Season, "intro"); err == nil && ok && !m.Marked && math.Abs(m.End-req.End) <= 8 {
			req.Start = math.Min(req.Start, m.Start)
		}
		err = s.WatchRepo.SetSkipMark(req.Kind, req.TMDBID, req.Season, "intro", req.Start, req.End)
	case req.Segment == "credits" && req.Duration > 0 && req.Duration-req.Start >= 15 && req.Duration-req.Start <= 900 &&
		(req.Kind != watch.KindTV || req.Duration-req.Start <= maxEpisodeCredits):
		err = s.WatchRepo.SetSkipMark(req.Kind, req.TMDBID, req.Season, "credits", 0, req.Duration-req.Start)
	default:
		w.WriteHeader(http.StatusNoContent) // not a skip worth keeping
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, "Couldn't save that.")
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// POST /api/watch/skips/forget {"kind","tmdbId","segment"}: drop what Cue
// knows of a show's (or movie's) intro or credits, marked or learned, in
// every season, so Skip intro goes back to TheIntroDB's times (or none).
func (s *Server) handleForgetSkip(w http.ResponseWriter, r *http.Request) {
	if _, ok := s.watchProfile(w, r); !ok {
		return
	}
	var req struct {
		Kind    string `json:"kind"`
		TMDBID  int    `json:"tmdbId"`
		Segment string `json:"segment"`
	}
	if err := decodeJSON(r, &req); err != nil || (req.Kind != watch.KindMovie && req.Kind != watch.KindTV) || req.TMDBID <= 0 ||
		(req.Segment != "intro" && req.Segment != "credits") {
		writeError(w, http.StatusBadRequest, "That request couldn't be read.")
		return
	}
	if err := s.WatchRepo.ForgetSkipMarks(req.Kind, req.TMDBID, req.Segment); err != nil {
		writeError(w, http.StatusInternalServerError, "Couldn't forget that.")
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// learnedIntroStart is when Skip intro shows for a learned intro. What was
// learned is where a jump over it started, which is often part-way through
// the intro (the viewer watched a little, then skipped), so the button
// shows at least 50 seconds before the intro ends: most opening sequences
// are shorter, and it never shows before the episode starts.
func learnedIntroStart(start, end float64) float64 {
	return math.Max(0, math.Min(start, end-50))
}
