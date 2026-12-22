package api

import (
	"context"
	"net/http"
	"strconv"
	"time"

	"github.com/jhipsman/cueapp/internal/metadata"
	"github.com/jhipsman/cueapp/internal/watch"
)

// A genre on Search: the tiles shown before anything's typed open the most
// popular films or shows of that genre, as Watch cards (with a profile's
// age limit applied, like everywhere else).

// The TV apps' Library view uses it too: genre 0 is every genre, sort is
// popular, newest or rating, and short=1 keeps films under 90 minutes.
//
// GET /api/watch/genre?kind=movie|tv&genre=ID&page=N[&sort=newest][&short=1]
func (s *Server) handleWatchGenre(w http.ResponseWriter, r *http.Request) {
	kind := r.URL.Query().Get("kind")
	genre, _ := strconv.Atoi(r.URL.Query().Get("genre"))
	page, _ := strconv.Atoi(r.URL.Query().Get("page"))
	sort := r.URL.Query().Get("sort")
	if (kind != "movie" && kind != "tv") || genre < 0 || (genre == 0 && r.URL.Query().Get("genre") != "0") || !metadata.ValidSort(sort) {
		writeError(w, http.StatusBadRequest, "Pick films or shows, and a genre.")
		return
	}
	if page < 1 || page > 20 {
		page = 1
	}
	tm := s.TMDB()
	if tm == nil || !tm.HasAPIKey() {
		writeJSON(w, http.StatusOK, []watchCard{})
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 10*time.Second)
	defer cancel()
	cards, err := discoverCards(ctx, tm, watch.CollectionView{Kind: kind, Genre: genre, Sort: sort, Short: r.URL.Query().Get("short") == "1"}, page)
	if err != nil {
		writeUpstreamError(w, "load the titles", err)
		return
	}
	if prof, ok := s.activeProfile(r); ok && prof.MaxRating != "" {
		kept := cards[:0]
		for _, c := range cards {
			if s.titleAllowed(ctx, prof, c.Kind, c.TMDBID) {
				kept = append(kept, c)
			}
		}
		cards = kept
	}
	writeJSON(w, http.StatusOK, cards)
}

// discoverCards is one page of a Library view (a saved one fills a
// collection's Home row the same way), titles without a poster left out.
func discoverCards(ctx context.Context, tm *metadata.Client, v watch.CollectionView, page int) ([]watchCard, error) {
	sort := v.Sort
	if sort == "" {
		sort = metadata.SortPopular
	}
	q := metadata.DiscoverQuery{Genre: v.Genre, Sort: sort, Page: page}
	if sort == metadata.SortNewest {
		q.ReleasedBy = time.Now().UTC().Format("2006-01-02")
	}
	if v.Kind == watch.KindMovie && v.Short {
		q.MaxRuntime = 89
	}
	cards := []watchCard{}
	if v.Kind == watch.KindMovie {
		p, err := tm.DiscoverMovies(ctx, q)
		if err != nil {
			return nil, err
		}
		for _, m := range p.Results {
			if m.PosterPath != "" {
				cards = append(cards, movieCard(m))
			}
		}
		return cards, nil
	}
	p, err := tm.DiscoverTV(ctx, q)
	if err != nil {
		return nil, err
	}
	for _, sh := range p.Results {
		if sh.PosterPath != "" {
			cards = append(cards, showCard(sh))
		}
	}
	return cards, nil
}
