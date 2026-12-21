package api

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/jhipsman/cueapp/internal/watch"
)

func TestSearchMoreLikeAndShows(t *testing.T) {
	s := newBareServer(t)
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		reply := func(v any) { _ = json.NewEncoder(w).Encode(v) }
		q := strings.ToLower(r.URL.Query().Get("query"))
		switch r.URL.Path {
		case "/search/multi":
			if q == "the office" {
				// A page of films called so, and not the show.
				reply(map[string]any{"results": []map[string]any{
					{"media_type": "movie", "id": 1, "title": "The Office", "poster_path": "/a.jpg", "popularity": 1},
				}})
				return
			}
		case "/search/tv":
			if q == "the office" {
				reply(map[string]any{"results": []map[string]any{
					{"id": 2316, "name": "The Office", "poster_path": "/o.jpg", "popularity": 300, "vote_count": 4000, "original_language": "en"},
					{"id": 9, "name": "Unrelated Show", "poster_path": "/u.jpg", "popularity": 900},
				}})
				return
			}
		case "/tv/2316/recommendations":
			reply(map[string]any{"results": []map[string]any{
				{"id": 8592, "name": "Parks and Recreation", "poster_path": "/p.jpg"},
				{"id": 1400, "name": "Seinfeld", "poster_path": "/s.jpg"},
				{"id": 48891, "name": "Brooklyn Nine-Nine", "poster_path": "/b.jpg"},
				{"id": 2316, "name": "The Office", "poster_path": "/o.jpg"},
				{"id": 1421, "name": "Modern Family", "poster_path": "/m.jpg"},
			}})
			return
		}
		reply(map[string]any{"results": []any{}})
	}))
	t.Cleanup(srv.Close)
	s.TestSetTMDBBaseURL("key", srv.URL)

	ans := s.smartSearch(context.Background(), "the office")
	if len(ans.Sections) != 2 || ans.Sections[0].Key != "titles" || ans.Sections[1].Key != "related" {
		t.Fatalf("sections: %+v", ans.Sections)
	}
	var got []string
	for _, c := range ans.Sections[0].Items {
		got = append(got, c.Kind+":"+c.Title)
	}
	// The show, found on its own search, first (watched far more); the show
	// that isn't named so left out.
	if strings.Join(got, ",") != "tv:The Office,movie:The Office" {
		t.Errorf("titles: %v", got)
	}
	rel := ans.Sections[1]
	if rel.Title != "More like The Office" || len(rel.Items) != 4 || rel.Items[0].Title != "Parks and Recreation" {
		t.Errorf("related: %+v", rel)
	}
	for _, c := range rel.Items {
		if c.TMDBID == 2316 {
			t.Error("the title itself is in More like it")
		}
	}

	// A search that names no title: no More like row.
	if ans := s.smartSearch(context.Background(), "nothing here"); len(ans.Sections) != 0 {
		t.Errorf("nothing: %+v", ans.Sections)
	}
}

func TestSearchSuggestions(t *testing.T) {
	s := newBareServer(t)
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		reply := func(v any) { _ = json.NewEncoder(w).Encode(v) }
		switch r.URL.Path {
		case "/trending/movie/week":
			reply(map[string]any{"results": []map[string]any{
				{"id": 11, "title": "Film A", "poster_path": "/a.jpg", "release_date": "2020-01-01"},
				{"id": 12, "title": "Film B", "poster_path": "/b.jpg", "release_date": "2020-01-01"},
			}})
		case "/trending/tv/week":
			reply(map[string]any{"results": []map[string]any{
				{"id": 21, "name": "Show A", "poster_path": "/c.jpg"},
				{"id": 22, "name": "Show B", "poster_path": "/d.jpg"},
			}})
		case "/movie/11", "/movie/12":
			_, _ = w.Write([]byte(`{"release_date":"2020-01-01","release_dates":{"results":[{"iso_3166_1":"US","release_dates":[{"type":4,"release_date":"2020-01-01","certification":"PG"}]}]}}`))
		default:
			reply(map[string]any{"results": []any{}})
		}
	}))
	t.Cleanup(srv.Close)
	s.TestSetTMDBBaseURL("key", srv.URL)

	row := s.searchSuggestions(context.Background(), watch.Profile{}, false)
	var got []string
	for _, c := range row.Items {
		got = append(got, c.Title)
	}
	// Nothing watched yet: what's popular, films and shows taking turns.
	if row.Title != "Popular right now" || strings.Join(got, ",") != "Film A,Show A,Film B,Show B" {
		t.Errorf("suggestions: %q %v", row.Title, got)
	}
}
