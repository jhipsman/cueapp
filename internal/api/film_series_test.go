package api

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/jhipsman/cueapp/internal/auth"
)

// A series of four films (the last not out yet): where a film sits in it,
// how many were watched, which one Continue goes to, and the next film on
// Continue Watching once one is finished.
func TestFilmSeriesProgress(t *testing.T) {
	tmdb := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		reply := func(v any) { _ = json.NewEncoder(w).Encode(v) }
		film := func(id int, title, date string) map[string]any {
			return map[string]any{"id": id, "title": title, "release_date": date, "poster_path": "/p.jpg", "backdrop_path": "/b.jpg"}
		}
		parts := []any{film(103, "Three", "2010-01-01"), film(101, "One", "2000-01-01"), film(104, "Four", "2099-01-01"), film(102, "Two", "2005-01-01")}
		switch p := r.URL.Path; {
		case p == "/collection/9":
			reply(map[string]any{"id": 9, "name": "Numbers Collection", "parts": parts})
		case strings.HasPrefix(p, "/movie/10") && !strings.Contains(p[1:], "/r") && strings.Count(p, "/") == 2:
			id := p[len("/movie/"):]
			m := map[string]any{"id": id, "title": "Film " + id, "release_date": "2000-01-01", "poster_path": "/p.jpg", "runtime": 100,
				"belongs_to_collection": map[string]any{"id": 9, "name": "Numbers Collection"}}
			b, _ := json.Marshal(m)
			b = []byte(strings.Replace(string(b), `"id":"`+id+`"`, `"id":`+id, 1))
			_, _ = w.Write(b)
		default:
			reply(map[string]any{"results": []any{}, "page": 1, "total_pages": 1})
		}
	}))
	defer tmdb.Close()
	s := newBareServer(t)
	s.TestSetTMDBBaseURL("key", tmdb.URL)
	user := &auth.User{ID: 1, Username: "a"}
	if _, err := s.db.Exec(`INSERT INTO users (id, username, password_hash) VALUES (1, 'a', 'x')`); err != nil {
		t.Fatal(err)
	}
	call := func(method, body string, h http.HandlerFunc, pathValues ...string) *httptest.ResponseRecorder {
		t.Helper()
		r := httptest.NewRequest(method, "/", strings.NewReader(body)).WithContext(auth.WithUser(context.Background(), user))
		for i := 0; i+1 < len(pathValues); i += 2 {
			r.SetPathValue(pathValues[i], pathValues[i+1])
		}
		w := httptest.NewRecorder()
		h(w, r)
		return w
	}
	page := func(id string) watchCollection {
		t.Helper()
		var title watchTitle
		_ = json.Unmarshal(call("GET", "", s.handleWatchMovie, "tmdbId", id).Body.Bytes(), &title)
		if title.Collection == nil {
			t.Fatalf("movie %s has no series", id)
		}
		return *title.Collection
	}

	// Nothing watched: the third film says to start with the first.
	c := page("103")
	if c.Part != 3 || c.Count != 4 || c.Watched != 0 || c.Label != "Part 3 of 4" || c.Continue == nil || c.Continue.TMDBID != 101 || c.ContinueLabel != "Start with Part 1" {
		t.Fatalf("unwatched series = %+v", c)
	}

	// The first one finished: Part 2 next, here and on Continue Watching.
	if w := call("PUT", `{"kind":"movie","tmdbId":101,"position":6000,"duration":6000}`, s.handlePutWatchProgress); w.Code != http.StatusNoContent {
		t.Fatalf("save: %d %s", w.Code, w.Body)
	}
	c = page("103")
	if c.Watched != 1 || c.Label != "Part 3 of 4 · 1 watched" || c.Continue.TMDBID != 102 || c.ContinueLabel != "Continue with Part 2" || !c.Parts[0].Watched || c.Parts[1].Part != 2 {
		t.Fatalf("after Part 1 = %+v", c)
	}
	var h watchHome
	_ = json.Unmarshal(call("GET", "", s.handleWatchHome).Body.Bytes(), &h)
	if len(h.Rows) == 0 || h.Rows[0].Key != "continue" || len(h.Rows[0].Items) != 1 || h.Rows[0].Items[0].TMDBID != 102 || h.Rows[0].Items[0].EpisodeTitle != "Up next · Part 2 of 4" {
		t.Fatalf("continue watching = %+v", h.Rows)
	}

	// Part 2 started: Resume it; it's on Continue Watching by itself.
	if w := call("PUT", `{"kind":"movie","tmdbId":102,"position":1200,"duration":6000}`, s.handlePutWatchProgress); w.Code != http.StatusNoContent {
		t.Fatalf("save: %d", w.Code)
	}
	c = page("101")
	if c.Continue.TMDBID != 102 || c.ContinueLabel != "Resume Part 2" || c.Parts[1].Progress < 0.19 {
		t.Fatalf("part way through Part 2 = %+v", c)
	}
	_ = json.Unmarshal(call("GET", "", s.handleWatchHome).Body.Bytes(), &h)
	if n := len(h.Rows[0].Items); n != 1 || h.Rows[0].Items[0].Progress == 0 {
		t.Fatalf("continue watching = %+v", h.Rows[0])
	}

	// Every film that's out watched: no Continue, "all watched".
	for _, id := range []string{"102", "103"} {
		call("PUT", `{"kind":"movie","tmdbId":`+id+`,"position":6000,"duration":6000}`, s.handlePutWatchProgress)
	}
	if c = page("102"); c.Continue != nil || c.Label != "Part 2 of 4 · all watched" {
		t.Fatalf("all watched = %+v", c)
	}
}
