package api

import (
	"context"
	"errors"
	"net/http"
	"strconv"
	"strings"
	"unicode/utf8"

	"github.com/jhipsman/cueapp/internal/metadata"
	"github.com/jhipsman/cueapp/internal/watch"
)

// Collections: a profile's own lists of films and shows ("Christmas
// films"), picked one by one from title pages, or a saved Library view (a
// genre sorted a way, films maybe under 90 minutes) that fills itself. Each
// is a row on Home unless taken off it, and a pinned one comes first, above
// Continue watching. They're per profile, like My List.

const collectionNameMax = 40

// collectionJSON is a collection as the apps get it.
type collectionJSON struct {
	ID     int64                 `json:"id"`
	Name   string                `json:"name"`
	View   *watch.CollectionView `json:"view,omitempty"`
	OnHome bool                  `json:"onHome"`
	Pinned bool                  `json:"pinned"`
	Count  int                   `json:"count"`
	// Posters: up to four of its newest titles, for its tile.
	Posters []string `json:"posters"`
	// Has, when asked about a title (?kind=&tmdbId=): it's in this one.
	Has bool `json:"has,omitempty"`
	// Items, on GET /api/watch/collections/{id}.
	Items []watchCard `json:"items,omitempty"`
}

func toCollectionJSON(c watch.Collection) collectionJSON {
	out := collectionJSON{ID: c.ID, Name: c.Name, View: c.View, OnHome: c.OnHome, Pinned: c.Pinned, Count: c.Count, Posters: []string{}}
	for _, p := range c.Posters {
		out.Posters = append(out.Posters, metadata.PosterURL(p))
	}
	return out
}

// cleanCollectionName trims a name and says whether it can be used.
func cleanCollectionName(name string) (string, bool) {
	name = strings.Join(strings.Fields(name), " ")
	return name, name != "" && utf8.RuneCountInString(name) <= collectionNameMax
}

func validView(v *watch.CollectionView) bool {
	return v == nil || ((v.Kind == watch.KindMovie || v.Kind == watch.KindTV) && v.Genre >= 0 && metadata.ValidSort(v.Sort))
}

// viewName is a saved view's name when none is given: "Comedy films,
// newest", "Shows, best rated".
func viewName(v watch.CollectionView) string {
	what := "Films"
	if v.Kind == watch.KindTV {
		what = "Shows"
	}
	if g := genreName(v.Kind, v.Genre); g != "" {
		what = g + " " + strings.ToLower(what)
	}
	switch v.Sort {
	case metadata.SortNewest:
		what += ", newest"
	case "rating":
		what += ", best rated"
	}
	if v.Short && v.Kind == watch.KindMovie {
		what += ", under 90 min"
	}
	return what
}

// genreName is TMDB's genre id in a few words, as the Library names it.
func genreName(kind string, id int) string {
	movie := map[int]string{28: "Action", 35: "Comedy", 18: "Drama", 878: "Sci-Fi", 80: "Crime", 53: "Thriller", 27: "Horror",
		10749: "Romance", 16: "Animation", 10751: "Family", 9648: "Mystery", 99: "Documentary", 14: "Fantasy", 10752: "War", 37: "Western",
		12: "Adventure", 36: "History", 10402: "Music"}
	tv := map[int]string{10759: "Action", 35: "Comedy", 18: "Drama", 10765: "Sci-Fi", 80: "Crime", 16: "Animation", 10751: "Family",
		10762: "Kids", 9648: "Mystery", 99: "Documentary", 10764: "Reality", 10768: "War", 37: "Western"}
	if kind == watch.KindTV {
		return tv[id]
	}
	return movie[id]
}

// GET /api/watch/collections[?kind=movie&tmdbId=123]: this profile's
// collections (pinned first); with a title, which of them have it.
func (s *Server) handleListCollections(w http.ResponseWriter, r *http.Request) {
	pid, ok := s.watchProfile(w, r)
	if !ok {
		return
	}
	list, err := s.WatchRepo.Collections(pid)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "Couldn't load your collections.")
		return
	}
	var has map[int64]bool
	if kind, id := r.URL.Query().Get("kind"), r.URL.Query().Get("tmdbId"); kind != "" {
		n, _ := strconv.Atoi(id)
		has = s.WatchRepo.CollectionsWith(pid, kind, n)
	}
	out := make([]collectionJSON, 0, len(list))
	for _, c := range list {
		j := toCollectionJSON(c)
		j.Has = has[c.ID]
		out = append(out, j)
	}
	writeJSON(w, http.StatusOK, out)
}

type collectionReq struct {
	Name   *string               `json:"name"`
	View   *watch.CollectionView `json:"view"`
	OnHome *bool                 `json:"onHome"`
	Pinned *bool                 `json:"pinned"`
	// Add, when making one: a first title to put in it.
	Add *struct {
		Kind   string `json:"kind"`
		TMDBID int    `json:"tmdbId"`
	} `json:"add"`
}

// POST /api/watch/collections {"name", "view"?, "add"?}: a new collection,
// on Home. A saved view without a name is named after what it shows.
func (s *Server) handleCreateCollection(w http.ResponseWriter, r *http.Request) {
	pid, ok := s.watchProfile(w, r)
	if !ok {
		return
	}
	var req collectionReq
	if err := decodeJSON(r, &req); err != nil || !validView(req.View) {
		writeError(w, http.StatusBadRequest, "Couldn't read that collection.")
		return
	}
	name := ""
	if req.Name != nil {
		name = *req.Name
	}
	if strings.TrimSpace(name) == "" && req.View != nil {
		name = viewName(*req.View)
	}
	name, good := cleanCollectionName(name)
	if !good {
		writeError(w, http.StatusBadRequest, "Give it a name of up to 40 letters.")
		return
	}
	var first watch.ListItem
	if req.Add != nil {
		if req.View != nil {
			writeError(w, http.StatusBadRequest, "A saved view fills itself.")
			return
		}
		it, status, msg := s.collectionItem(r.Context(), req.Add.Kind, req.Add.TMDBID)
		if status != 0 {
			writeError(w, status, msg)
			return
		}
		first = it
	}
	c, err := s.WatchRepo.CreateCollection(pid, name, req.View)
	if err != nil {
		writeError(w, http.StatusConflict, "Couldn't make it: "+err.Error()+".")
		return
	}
	if req.Add != nil {
		if err := s.WatchRepo.SetCollectionTitle(pid, c.ID, first, true); err != nil {
			writeError(w, http.StatusInternalServerError, "Made it, but couldn't add the title.")
			return
		}
		c, _ = s.WatchRepo.Collection(pid, c.ID)
	}
	j := toCollectionJSON(c)
	j.Has = req.Add != nil
	writeJSON(w, http.StatusCreated, j)
}

func collectionID(w http.ResponseWriter, r *http.Request) (int64, bool) {
	id, err := strconv.ParseInt(r.PathValue("id"), 10, 64)
	if err != nil || id <= 0 {
		writeError(w, http.StatusBadRequest, "That isn't a valid collection.")
		return 0, false
	}
	return id, true
}

func writeCollectionErr(w http.ResponseWriter, err error) {
	if errors.Is(err, watch.ErrNoCollection) {
		writeError(w, http.StatusNotFound, "That collection is gone.")
		return
	}
	writeError(w, http.StatusInternalServerError, "Couldn't save that.")
}

// PUT /api/watch/collections/{id} {"name"?, "onHome"?, "pinned"?}
func (s *Server) handleUpdateCollection(w http.ResponseWriter, r *http.Request) {
	pid, ok := s.watchProfile(w, r)
	if !ok {
		return
	}
	id, ok := collectionID(w, r)
	if !ok {
		return
	}
	var req collectionReq
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "Couldn't read that.")
		return
	}
	ch := watch.CollectionChange{OnHome: req.OnHome, Pinned: req.Pinned}
	if req.Name != nil {
		name, good := cleanCollectionName(*req.Name)
		if !good {
			writeError(w, http.StatusBadRequest, "Give it a name of up to 40 letters.")
			return
		}
		ch.Name = &name
	}
	if err := s.WatchRepo.UpdateCollection(pid, id, ch); err != nil {
		writeCollectionErr(w, err)
		return
	}
	c, err := s.WatchRepo.Collection(pid, id)
	if err != nil {
		writeCollectionErr(w, err)
		return
	}
	writeJSON(w, http.StatusOK, toCollectionJSON(c))
}

// DELETE /api/watch/collections/{id}
func (s *Server) handleDeleteCollection(w http.ResponseWriter, r *http.Request) {
	pid, ok := s.watchProfile(w, r)
	if !ok {
		return
	}
	id, ok := collectionID(w, r)
	if !ok {
		return
	}
	if err := s.WatchRepo.DeleteCollection(pid, id); err != nil {
		writeCollectionErr(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// GET /api/watch/collections/{id}: the collection with its titles (a saved
// view's first two pages).
func (s *Server) handleGetCollection(w http.ResponseWriter, r *http.Request) {
	prof, ok := s.requireWatchProfile(w, r)
	if !ok {
		return
	}
	id, ok := collectionID(w, r)
	if !ok {
		return
	}
	c, err := s.WatchRepo.Collection(prof.ID, id)
	if err != nil {
		writeCollectionErr(w, err)
		return
	}
	j := toCollectionJSON(c)
	j.Items = s.collectionCards(r.Context(), prof, c, 2)
	if j.Items == nil {
		j.Items = []watchCard{}
	}
	writeJSON(w, http.StatusOK, j)
}

// collectionCards is a collection's titles as cards, within the profile's
// age limit: picked titles newest first, or pages of a saved view.
func (s *Server) collectionCards(ctx context.Context, prof watch.Profile, c watch.Collection, pages int) []watchCard {
	var cards []watchCard
	if c.View == nil {
		items, err := s.WatchRepo.CollectionTitles(c.ID, 0)
		if err != nil {
			return nil
		}
		cards = savedCards(items)
	} else if tm := s.TMDB(); tm != nil && tm.HasAPIKey() {
		seen := map[string]bool{}
		for p := 1; p <= pages; p++ {
			got, err := discoverCards(ctx, tm, *c.View, p)
			if err != nil {
				break
			}
			for _, x := range got {
				if k := watch.Key(x.Kind, x.TMDBID); !seen[k] {
					seen[k] = true
					cards = append(cards, x)
				}
			}
		}
	}
	return s.ageFiltered(ctx, prof, cards)
}

// collectionItem looks a title up on TMDB for a collection.
func (s *Server) collectionItem(ctx context.Context, kind string, tmdbID int) (watch.ListItem, int, string) {
	it := watch.ListItem{Kind: kind, TMDBID: tmdbID}
	if (kind != watch.KindMovie && kind != watch.KindTV) || tmdbID <= 0 {
		return it, http.StatusBadRequest, "That isn't a valid title."
	}
	tm := s.TMDB()
	if tm == nil {
		return it, http.StatusConflict, "Collections need a TMDB key, in Settings."
	}
	if kind == watch.KindMovie {
		d, err := tm.GetMovieDetail(ctx, tmdbID)
		if err != nil {
			return it, http.StatusBadGateway, "Couldn't look the film up on TMDB."
		}
		it.Title, it.Year, it.PosterPath, it.BackdropPath = d.Title, d.Year(), d.PosterPath, d.BackdropPath
	} else {
		d, err := tm.GetShowFull(ctx, tmdbID)
		if err != nil {
			return it, http.StatusBadGateway, "Couldn't look the show up on TMDB."
		}
		it.Title, it.Year, it.PosterPath, it.BackdropPath = d.Name, d.Year(), d.PosterPath, d.BackdropPath
	}
	return it, 0, ""
}

// PUT and DELETE /api/watch/collections/{id}/titles/{kind}/{tmdbId}: put a
// title in a collection, or take it out.
func (s *Server) handleCollectionTitle(w http.ResponseWriter, r *http.Request) {
	pid, ok := s.watchProfile(w, r)
	if !ok {
		return
	}
	id, ok := collectionID(w, r)
	if !ok {
		return
	}
	kind, tmdbID, ok := watchKind(w, r)
	if !ok {
		return
	}
	it := watch.ListItem{Kind: kind, TMDBID: tmdbID}
	on := r.Method == http.MethodPut
	if on {
		c, err := s.WatchRepo.Collection(pid, id)
		if err != nil {
			writeCollectionErr(w, err)
			return
		}
		if c.View != nil {
			writeError(w, http.StatusConflict, "That one is a saved view: it fills itself.")
			return
		}
		if s.ageBlocked(w, r, kind, tmdbID) {
			return
		}
		var status int
		var msg string
		if it, status, msg = s.collectionItem(r.Context(), kind, tmdbID); status != 0 {
			writeError(w, status, msg)
			return
		}
	}
	if err := s.WatchRepo.SetCollectionTitle(pid, id, it, on); err != nil {
		writeCollectionErr(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]bool{"has": on})
}

// collectionRows is the profile's collections that go on Home, as rows
// (each keyed "collection-ID"), pinned ones in pinned.
func (s *Server) collectionRows(ctx context.Context, prof watch.Profile) (pinned, rest []watchRow) {
	list, err := s.WatchRepo.Collections(prof.ID)
	if err != nil {
		return nil, nil
	}
	for _, c := range list {
		if !c.OnHome || ctx.Err() != nil {
			continue
		}
		row := watchRow{Key: "collection-" + strconv.FormatInt(c.ID, 10), Title: c.Name, Items: s.collectionCards(ctx, prof, c, 1)}
		if c.Pinned {
			pinned = append(pinned, row)
		} else {
			rest = append(rest, row)
		}
	}
	return pinned, rest
}
