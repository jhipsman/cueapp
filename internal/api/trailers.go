package api

import (
	"context"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"sync"
	"time"

	"github.com/jhipsman/cueapp/internal/auth"
	"github.com/jhipsman/cueapp/internal/metadata"
	"github.com/jhipsman/cueapp/internal/watch"
)

// The trailer feed: flip through titles in a mix (For you, Comedy,
// Documentary…), each playing its trailer, with Favorite (My List) and Not
// interested (thumbs down) one press away.
//
// The Fire TV app and the web play the official YouTube trailers, keeping
// the next one loading while one plays. Apple TV can't play YouTube inside
// an app, so it asks for clips cut by Cue instead (clips=1). Flipping only
// feels right when the next clip is already there, so that feed never
// waits on the server: it asks for its mix with where it is (at=), Cue starts
// cutting the next few clips straight away and keeps the whole mix on the
// night's list. Titles whose clip isn't made yet come back pending; the app
// flips past them to ones that are ready and comes back to them later.

// trailerAhead is how many titles after the one on screen get their clips
// started, so the next few flips are ready.
const (
	trailerAhead   = 6
	trailerMixSize = 40
	trailerKeep    = 20 * time.Minute // a mix's order stays put this long, so flipping and asking again agree
)

// trailerMix is one of the feed's mixes: TMDB's genre for films and for shows
// (0: none of that kind), and its tile's colours (as Search's genre tiles).
type trailerMix struct {
	Key   string `json:"key"`
	Title string `json:"title"`
	movie int
	tv    int
	From  string `json:"from"`
	To    string `json:"to"`
}

var trailerMixes = []trailerMix{
	{Key: "for-you", Title: "For you", From: "#E50914", To: "#7A0BC0"},
	{Key: "comedy", Title: "Comedy", movie: 35, tv: 35, From: "#F7B733", To: "#FC4A1A"},
	{Key: "action", Title: "Action", movie: 28, tv: 10759, From: "#FF512F", To: "#DD2476"},
	{Key: "documentary", Title: "Documentary", movie: 99, tv: 99, From: "#11998E", To: "#38EF7D"},
	{Key: "drama", Title: "Drama", movie: 18, tv: 18, From: "#614385", To: "#516395"},
	{Key: "sci-fi", Title: "Sci-Fi", movie: 878, tv: 10765, From: "#00C6FF", To: "#0072FF"},
	{Key: "crime", Title: "Crime", movie: 80, tv: 80, From: "#434343", To: "#8E0E00"},
	{Key: "thriller", Title: "Thriller", movie: 53, From: "#232526", To: "#B31217"},
	{Key: "family", Title: "Family", movie: 10751, tv: 10751, From: "#56AB2F", To: "#A8E063"},
	{Key: "romance", Title: "Romance", movie: 10749, From: "#FF758C", To: "#FF7EB3"},
}

func findTrailerMix(key string) (trailerMix, bool) {
	for _, m := range trailerMixes {
		if m.Key == key {
			return m, true
		}
	}
	return trailerMix{}, false
}

// trailerItem is one title in the feed.
type trailerItem struct {
	watchCard
	// Clip is the made clip's address; Pending, that it's being made (ask
	// again shortly).
	Clip    string `json:"clip,omitempty"`
	Pending bool   `json:"pending,omitempty"`
	// Trailer is the official trailer's YouTube id.
	Trailer string `json:"trailer,omitempty"`
	InList  bool   `json:"inList,omitempty"`
}

// The mixes as last put together, per profile, so asking again while
// flipping gets the same order.
var trailerLists = struct {
	sync.Mutex
	m map[string]trailerList
}{m: map[string]trailerList{}}

type trailerList struct {
	at    time.Time
	cards []watchCard
}

// GET /api/watch/trailers: the mixes.
func (s *Server) handleTrailerMixes(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{"mixes": trailerMixes, "clips": canConvert()})
}

// GET /api/watch/trailers/{mix}?at=N[&clips=1]: the mix's titles, each
// with its official trailer (YouTube: the Fire TV app and the web play
// those). Titles without one are left out.
//
// With clips=1 (Apple TV, which can't play YouTube inside an app) it's
// clips cut by Cue instead: each title comes with its clip when made, the
// clips of the next few titles from at are started now, and the rest are
// kept for the night. Titles whose clip failed lately are left out.
func (s *Server) handleTrailerFeed(w http.ResponseWriter, r *http.Request) {
	mix, ok := findTrailerMix(r.PathValue("mix"))
	if !ok {
		writeError(w, http.StatusNotFound, "There's no such mix.")
		return
	}
	at, _ := strconv.Atoi(r.URL.Query().Get("at"))
	clips := r.URL.Query().Get("clips") == "1"
	prof, hasProf := s.activeProfile(r)
	ctx, cancel := context.WithTimeout(r.Context(), 12*time.Second)
	defer cancel()
	cards := s.trailerCards(ctx, r, mix, prof, hasProf)
	items := make([]trailerItem, 0, len(cards))
	for _, c := range cards {
		it := trailerItem{watchCard: c}
		if hasProf {
			it.InList = s.WatchRepo.InList(prof.ID, c.Kind, c.TMDBID)
		}
		items = append(items, it)
	}
	if !clips {
		s.fillTrailers(ctx, items)
		items = slices.DeleteFunc(items, func(it trailerItem) bool { return it.Trailer == "" })
		writeJSON(w, http.StatusOK, map[string]any{"mix": mix, "items": items})
		return
	}
	var ahead, later []previewWant
	kept := items[:0]
	for _, it := range items {
		want := cardPreview(it.watchCard)
		state := previewStateOf(s, want)
		switch {
		case state.url != "":
			it.Clip = state.url
		case state.failed || !canConvert():
			continue // no clip lately (no version found): it'd only ever be a still
		default:
			it.Pending = true
			if idx := len(kept); idx >= at && idx < at+trailerAhead {
				ahead = append(ahead, want)
			} else {
				later = append(later, want)
			}
		}
		kept = append(kept, it)
	}
	items = kept
	// The next few: made now, nearest first (asked for in reverse, as the
	// newest ask goes first).
	for i := len(ahead) - 1; i >= 0; i-- {
		s.startPreview(r, ahead[i], false)
	}
	addTonight(r, later)
	writeJSON(w, http.StatusOK, map[string]any{"mix": mix, "items": items})
}

type clipState struct {
	url    string
	failed bool
}

// previewStateOf is where want's clip stands: made (its address), or failed
// lately, or neither.
func previewStateOf(s *Server, want previewWant) clipState {
	if fi, err := os.Stat(filepath.Join(s.previewDir(), want.key()+".mp4")); err == nil && fi.Size() > 0 {
		return clipState{url: fmt.Sprintf("/api/watch/preview-file/%s.mp4?v=%d", want.key(), fi.ModTime().Unix())}
	}
	previewState.Lock()
	defer previewState.Unlock()
	if at, ok := previewState.failed[want.key()]; ok && time.Since(at) < previewRetry && !previewState.making[want.key()] {
		return clipState{failed: true}
	}
	return clipState{}
}

// trailerCards is the mix for this profile: kept for a while once put
// together, so the order holds while someone flips through it.
func (s *Server) trailerCards(ctx context.Context, r *http.Request, mix trailerMix, prof watch.Profile, hasProf bool) []watchCard {
	who := "guest"
	if hasProf {
		who = strconv.FormatInt(prof.ID, 10)
	} else if u := auth.UserFromContext(r.Context()); u != nil {
		who = "u" + strconv.FormatInt(u.ID, 10)
	}
	key := who + "/" + mix.Key
	var marks watch.Marks
	if hasProf {
		marks, _ = s.WatchRepo.Marks(prof.ID)
	}
	trailerLists.Lock()
	l, ok := trailerLists.m[key]
	trailerLists.Unlock()
	if !ok || time.Since(l.at) > trailerKeep {
		l = trailerList{at: time.Now(), cards: s.buildTrailerMix(ctx, mix, prof, hasProf, marks)}
		if len(l.cards) > 0 {
			trailerLists.Lock()
			trailerLists.m[key] = l
			trailerLists.Unlock()
		}
	}
	// A Not interested since it was put together drops out at once.
	return slices.DeleteFunc(slices.Clone(l.cards), func(c watchCard) bool {
		_, down := marks.Has(c.Kind, c.TMDBID, watch.MarkDown)
		return down
	})
}

// buildTrailerMix puts a mix together: For you is Search's picks for the
// profile; a genre mix is its most popular films and shows, two films to a
// show. Nothing given a thumbs down, nothing not out yet, nothing past the
// profile's age limit, and nothing kept quiet (horror, anime, adult: those
// get no clips).
func (s *Server) buildTrailerMix(ctx context.Context, mix trailerMix, prof watch.Profile, hasProf bool, marks watch.Marks) []watchCard {
	tm := s.TMDB()
	if tm == nil || !tm.HasAPIKey() {
		return nil
	}
	var cards []watchCard
	if mix.Key == "for-you" {
		cards = s.searchSuggestions(ctx, prof, hasProf).Items
		// Then what's popular, so the mix runs on.
		var films, shows []watchCard
		if p, err := tm.DiscoverMovies(ctx, metadata.DiscoverQuery{Sort: metadata.SortPopular, Page: 1}); err == nil {
			films = movieCards(p.Results)
		}
		if p, err := tm.DiscoverTV(ctx, metadata.DiscoverQuery{Sort: metadata.SortPopular, Page: 1}); err == nil {
			shows = showCards(p.Results)
		}
		cards = append(cards, mixTwoToOne(films, shows)...)
	} else {
		var films, shows []watchCard
		if mix.movie > 0 {
			for page := 1; page <= 2; page++ {
				if p, err := tm.DiscoverMovies(ctx, metadata.DiscoverQuery{Genre: mix.movie, Sort: metadata.SortPopular, Page: page}); err == nil {
					films = append(films, movieCards(p.Results)...)
				}
			}
		}
		if mix.tv > 0 {
			if p, err := tm.DiscoverTV(ctx, metadata.DiscoverQuery{Genre: mix.tv, Sort: metadata.SortPopular, Page: 1}); err == nil {
				shows = showCards(p.Results)
			}
		}
		cards = mixTwoToOne(films, shows)
	}
	// No repeats.
	seen := map[string]bool{}
	cards = slices.DeleteFunc(cards, func(c watchCard) bool {
		k := watch.Key(c.Kind, c.TMDBID)
		if seen[k] {
			return true
		}
		seen[k] = true
		return false
	})
	row := s.filterHomeRow(ctx, prof, marks, watchRow{Key: "trailers-" + mix.Key, Items: cards}, true)
	cards = slices.DeleteFunc(row.Items, func(c watchCard) bool { return c.Quiet || c.InTheaters })
	if len(cards) > trailerMixSize {
		cards = cards[:trailerMixSize]
	}
	return cards
}

// mixTwoToOne takes two films, then a show, and so on, until both run out.
func mixTwoToOne(films, shows []watchCard) []watchCard {
	out := make([]watchCard, 0, len(films)+len(shows))
	f, sh := 0, 0
	for f < len(films) || sh < len(shows) {
		for n := 0; n < 2 && f < len(films); n++ {
			out = append(out, films[f])
			f++
		}
		if sh < len(shows) {
			out = append(out, shows[sh])
			sh++
		}
	}
	return out
}

// trailerKeys is each title's trailer as last looked up ("": none).
var trailerKeys sync.Map

// fillTrailers adds each title's official trailer (YouTube), a few at a
// time, for at most a few seconds: TMDB's details are cached, so it's quick
// after the first time.
func (s *Server) fillTrailers(ctx context.Context, items []trailerItem) {
	tm := s.TMDB()
	if tm == nil {
		return
	}
	ctx, cancel := context.WithTimeout(ctx, 8*time.Second)
	defer cancel()
	var wg sync.WaitGroup
	slots := make(chan struct{}, 8)
	for i := range items {
		if v, ok := trailerKeys.Load(watch.Key(items[i].Kind, items[i].TMDBID)); ok {
			items[i].Trailer = v.(string)
			continue
		}
		wg.Add(1)
		go func(it *trailerItem) {
			defer wg.Done()
			select {
			case slots <- struct{}{}:
			case <-ctx.Done():
				return
			}
			defer func() { <-slots }()
			var ts []metadata.Trailer
			var err error
			if it.Kind == "movie" {
				var d *metadata.MovieDetail
				if d, err = tm.GetMovieDetail(ctx, it.TMDBID); err == nil {
					ts = d.Trailers()
				}
			} else {
				var d *metadata.ShowFull
				if d, err = tm.GetShowFull(ctx, it.TMDBID); err == nil {
					ts = d.Trailers()
				}
			}
			if err != nil {
				return // asked again next time
			}
			if len(ts) > 0 {
				it.Trailer = ts[0].Key
			}
			trailerKeys.Store(watch.Key(it.Kind, it.TMDBID), it.Trailer)
		}(&items[i])
	}
	wg.Wait()
}

// addTonight puts these clips on the night's list for whoever asked, after
// what's there (Home's titles stay first), so a mix someone opened is ready
// the next time.
func addTonight(r *http.Request, wants []previewWant) {
	u := auth.UserFromContext(r.Context())
	if u == nil || len(wants) == 0 {
		return
	}
	tonight.Lock()
	defer tonight.Unlock()
	l, ok := tonight.byUser[u.ID]
	if !ok {
		l = tonightList{ctx: context.WithoutCancel(r.Context()), header: r.Header.Clone()}
	}
	have := map[string]bool{}
	for _, w := range l.wants {
		have[w.key()] = true
	}
	for _, w := range wants {
		if len(l.wants) >= previewTonightMax {
			break
		}
		if !have[w.key()] {
			have[w.key()] = true
			l.wants = append(l.wants, w)
		}
	}
	tonight.byUser[u.ID] = l
}
