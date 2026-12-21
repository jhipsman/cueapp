package api

import (
	"context"
	"net/http"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/jhipsman/cueapp/internal/metadata"
	"github.com/jhipsman/cueapp/internal/watch"
)

// People: a title's cast with their photos, each opening a page of who they
// are and what else they've been in (all playable, most popular first).

type watchPerson struct {
	ID        int    `json:"id"`
	Name      string `json:"name"`
	Character string `json:"character,omitempty"`
	Photo     string `json:"photo,omitempty"`
}

func castPeople(cs []metadata.CastMember) []watchPerson {
	out := []watchPerson{}
	for _, c := range cs {
		if c.ID > 0 {
			out = append(out, watchPerson{ID: c.ID, Name: c.Name, Character: c.Character, Photo: metadata.ProfileURL(c.ProfilePath)})
		}
	}
	return out
}

type personPage struct {
	watchPerson
	Biography  string      `json:"biography,omitempty"`
	Born       string      `json:"born,omitempty"`
	Died       string      `json:"died,omitempty"`
	Birthplace string      `json:"birthplace,omitempty"`
	KnownFor   string      `json:"knownFor,omitempty"` // Acting, Directing...
	Credits    []watchCard `json:"credits"`
	// Roles is everything they've been in, newest first, each card's
	// episodeTitle their part ("Captain Rhee", "Director") and Soon set for
	// what isn't out yet; the apps group it by year.
	Roles []watchCard `json:"roles"`
	// Awards they won and were nominated for (none when Wikidata lists none
	// or can't be reached).
	Awards *metadata.Awards `json:"awards,omitempty"`
}

// GET /api/watch/person/{id}
func (s *Server) handleWatchPerson(w http.ResponseWriter, r *http.Request) {
	id, err := strconv.Atoi(r.PathValue("id"))
	if err != nil || id <= 0 {
		writeError(w, http.StatusBadRequest, "That isn't a person.")
		return
	}
	tm := s.TMDB()
	if tm == nil || !tm.HasAPIKey() {
		writeError(w, http.StatusServiceUnavailable, "Cue needs its movie info key for this.")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 10*time.Second)
	defer cancel()
	p, err := tm.GetPerson(ctx, id)
	if err != nil {
		writeUpstreamError(w, "look that person up", err)
		return
	}
	page := personPage{watchPerson: watchPerson{ID: p.ID, Name: p.Name, Photo: metadata.ProfileURL(p.ProfilePath)},
		Biography: p.Biography, Born: p.Birthday, Died: p.Deathday, Birthplace: p.Birthplace, KnownFor: p.KnownFor}
	page.Credits = personCredits(p)
	page.Roles = personRoles(p, time.Now())
	if qid := p.ExternalIDs.WikidataID; qid != "" {
		actx, acancel := context.WithTimeout(ctx, 4*time.Second)
		if a, err := tm.PersonAwards(actx, qid); err == nil && (len(a.Wins) > 0 || len(a.Nominations) > 0) {
			page.Awards = &a
		}
		acancel()
	}
	if prof, ok := s.activeProfile(r); ok && prof.MaxRating != "" {
		page.Credits = s.ageFiltered(ctx, prof, page.Credits)
		page.Roles = s.ageFiltered(ctx, prof, page.Roles)
	}
	writeJSON(w, http.StatusOK, page)
}

// personRoles is everything a person was in, as cast and as director or
// writer, newest first (what's announced without a date at the top), once
// each, no adult titles and no appearances as themselves; at most 300.
func personRoles(p *metadata.Person, now time.Time) []watchCard {
	type role struct {
		card watchCard
		date string
	}
	at := map[string]int{}
	var roles []role
	today := now.Format("2006-01-02")
	add := func(c metadata.PersonCredit, part string) {
		if c.Adult || (c.MediaType != "movie" && c.MediaType != "tv") {
			return
		}
		if c.MediaType == "tv" && (c.Character == "Self" || c.Character == "Himself" || c.Character == "Herself") {
			return
		}
		key := c.MediaType + strconv.Itoa(c.ID)
		if i, ok := at[key]; ok {
			// Both in it and behind it: "Captain Rhee · Director".
			if part != "" && !strings.Contains(roles[i].card.EpisodeTitle, part) {
				roles[i].card.EpisodeTitle = strings.TrimPrefix(roles[i].card.EpisodeTitle+" · "+part, " · ")
			}
			return
		}
		var card watchCard
		date := c.ReleaseDate
		if c.MediaType == "movie" {
			card = movieCard(c.Movie())
		} else {
			card = showCard(c.Show())
			date = c.FirstAirDate
		}
		if part == "" {
			part = c.Character
		}
		card.EpisodeTitle = part
		card.Soon = date == "" || date > today
		at[key] = len(roles)
		roles = append(roles, role{card, date})
	}
	for _, c := range p.Credits.Cast {
		add(c, "")
	}
	for _, c := range p.Credits.Crew {
		if c.Job == "Director" || c.Job == "Creator" || c.Job == "Screenplay" || c.Job == "Writer" {
			add(c, c.Job)
		}
	}
	sort.SliceStable(roles, func(i, j int) bool {
		a, b := roles[i].date, roles[j].date
		if (a == "") != (b == "") {
			return a == ""
		}
		return a > b
	})
	out := make([]watchCard, 0, min(len(roles), 300))
	for _, r := range roles {
		out = append(out, r.card)
		if len(out) == 300 {
			break
		}
	}
	return out
}

// GET /api/watch/person/{id}/in-cue: which of a person's films and shows
// are in Cue already for this profile, in its library or on one of its
// services, as "movie-603" and "tv-1399" keys, for the page's In Cue
// filter. Asked apart from the page, which shows without waiting for it.
func (s *Server) handleWatchPersonInCue(w http.ResponseWriter, r *http.Request) {
	prof, ok := s.requireWatchProfile(w, r)
	if !ok {
		return
	}
	id, err := strconv.Atoi(r.PathValue("id"))
	if err != nil || id <= 0 {
		writeError(w, http.StatusBadRequest, "That isn't a person.")
		return
	}
	tm := s.TMDB()
	if tm == nil || !tm.HasAPIKey() {
		writeError(w, http.StatusServiceUnavailable, "Cue needs its movie info key for this.")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 10*time.Second)
	defer cancel()
	p, err := tm.GetPerson(ctx, id)
	if err != nil {
		writeUpstreamError(w, "look that person up", err)
		return
	}
	roles := personRoles(p, time.Now())
	keys := s.inCue(ctx, roles, s.WatchRepo.ProfileStreamPrefs(prof.ID).Services)
	writeJSON(w, http.StatusOK, map[string]any{"keys": keys})
}

// inCue is the cards in Cue's library, or (for the 80 best known that
// are out) on one of services, as "kind-id" keys.
func (s *Server) inCue(ctx context.Context, cards []watchCard, services []string) []string {
	in := make([]bool, len(cards))
	var ask []int
	for i, c := range cards {
		if c.Soon {
			continue
		}
		if s.inLibrary(c.Kind, c.TMDBID) {
			in[i] = true
		} else if len(services) > 0 && len(ask) < 80 {
			ask = append(ask, i)
		}
	}
	slots := make(chan struct{}, 6)
	var wg sync.WaitGroup
	for _, i := range ask {
		wg.Go(func() {
			select {
			case slots <- struct{}{}:
				defer func() { <-slots }()
			case <-ctx.Done():
				return
			}
			in[i] = s.onMyService(ctx, cards[i].Kind, cards[i].TMDBID, services)
		})
	}
	wg.Wait()
	keys := []string{}
	for i, c := range cards {
		if in[i] {
			keys = append(keys, c.Kind+"-"+strconv.Itoa(c.TMDBID))
		}
	}
	return keys
}

func (s *Server) inLibrary(kind string, tmdbID int) bool {
	if s.MovieRepo == nil {
		return false
	}
	if kind == watch.KindMovie {
		_, ok, _ := s.MovieRepo.GetByTMDBID(tmdbID)
		return ok
	}
	_, ok, _ := s.MovieRepo.GetSeriesByTMDBID(tmdbID)
	return ok
}

// personCredits is what a person was in: as cast, then (for a director or
// writer) as crew; once each, with a poster, no adult titles, no talk-show
// or awards appearances (shows they were in for an episode or two as
// themselves), most popular first, at most 60.
func personCredits(p *metadata.Person) []watchCard {
	type hit struct {
		card watchCard
		pop  float64
	}
	seen := map[string]bool{}
	var hits []hit
	add := func(c metadata.PersonCredit, role string) {
		if c.PosterPath == "" || c.Adult || (c.MediaType != "movie" && c.MediaType != "tv") {
			return
		}
		if c.MediaType == "tv" && (c.Character == "Self" || c.Character == "Himself" || c.Character == "Herself" || (c.EpisodeCount > 0 && c.EpisodeCount < 3 && role == "")) {
			return
		}
		key := c.MediaType + strconv.Itoa(c.ID)
		if seen[key] {
			return
		}
		seen[key] = true
		var card watchCard
		if c.MediaType == "movie" {
			card = movieCard(c.Movie())
		} else {
			card = showCard(c.Show())
		}
		card.EpisodeTitle = role
		if role == "" {
			card.EpisodeTitle = c.Character
		}
		hits = append(hits, hit{card, c.Popularity + float64(c.VoteCount)/1000})
	}
	for _, c := range p.Credits.Cast {
		add(c, "")
	}
	for _, c := range p.Credits.Crew {
		if c.Job == "Director" || c.Job == "Creator" || c.Job == "Screenplay" || c.Job == "Writer" {
			add(c, c.Job)
		}
	}
	sort.SliceStable(hits, func(i, j int) bool { return hits[i].pop > hits[j].pop })
	out := []watchCard{}
	for _, h := range hits {
		out = append(out, h.card)
		if len(out) == 60 {
			break
		}
	}
	return out
}
