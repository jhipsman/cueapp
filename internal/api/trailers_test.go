package api

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestMixTwoToOne(t *testing.T) {
	c := func(names ...string) []watchCard {
		var out []watchCard
		for _, n := range names {
			out = append(out, watchCard{Title: n})
		}
		return out
	}
	var got []string
	for _, x := range mixTwoToOne(c("f1", "f2", "f3", "f4", "f5"), c("s1")) {
		got = append(got, x.Title)
	}
	if strings.Join(got, ",") != "f1,f2,s1,f3,f4,f5" {
		t.Errorf("mix: %v", got)
	}
}

func TestTrailerFeed(t *testing.T) {
	s := newBareServer(t)
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		reply := func(v any) { _ = json.NewEncoder(w).Encode(v) }
		switch r.URL.Path {
		case "/discover/movie":
			if r.URL.Query().Get("with_genres") != "99" || r.URL.Query().Get("page") != "1" {
				reply(map[string]any{"results": []any{}})
				return
			}
			reply(map[string]any{"results": []map[string]any{
				{"id": 98011, "title": "Doc A", "poster_path": "/a.jpg", "release_date": "2020-01-01", "genre_ids": []int{99}, "original_language": "en"},
				{"id": 98012, "title": "Doc B", "poster_path": "/b.jpg", "release_date": "2020-01-01", "genre_ids": []int{99}, "original_language": "en"},
			}})
		case "/discover/tv":
			reply(map[string]any{"results": []map[string]any{
				{"id": 98021, "name": "Docuseries", "poster_path": "/c.jpg", "genre_ids": []int{99}, "original_language": "en"},
			}})
		case "/movie/98011":
			_, _ = w.Write([]byte(`{"id":98011,"release_date":"2020-01-01","genres":[{"id":99}],"original_language":"en","release_dates":{"results":[{"iso_3166_1":"US","release_dates":[{"type":4,"release_date":"2020-01-01","certification":"PG"}]}]},
				"videos":{"results":[{"site":"YouTube","type":"Trailer","official":true,"key":"yt11"}]}}`))
		case "/movie/98012": // no trailer: left out
			_, _ = w.Write([]byte(`{"id":98012,"release_date":"2020-01-01","genres":[{"id":99}],"original_language":"en","release_dates":{"results":[{"iso_3166_1":"US","release_dates":[{"type":4,"release_date":"2020-01-01","certification":"PG"}]}]},"videos":{"results":[]}}`))
		case "/tv/98021":
			_, _ = w.Write([]byte(`{"id":98021,"genres":[{"id":99}],"original_language":"en","content_ratings":{"results":[{"iso_3166_1":"US","rating":"TV-PG"}]},
				"videos":{"results":[{"site":"YouTube","type":"Teaser","key":"yt21"}]}}`))
		default:
			reply(map[string]any{"results": []any{}})
		}
	}))
	t.Cleanup(srv.Close)
	s.TestSetTMDBBaseURL("key", srv.URL)

	mux := http.NewServeMux()
	mux.HandleFunc("GET /api/watch/trailers", s.handleTrailerMixes)
	mux.HandleFunc("GET /api/watch/trailers/{mix}", s.handleTrailerFeed)

	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, httptest.NewRequest("GET", "/api/watch/trailers", nil))
	if !strings.Contains(rec.Body.String(), `"key":"documentary"`) {
		t.Fatalf("mixes: %s", rec.Body.String())
	}

	rec = httptest.NewRecorder()
	mux.ServeHTTP(rec, httptest.NewRequest("GET", "/api/watch/trailers/documentary", nil))
	var feed struct {
		Items []trailerItem `json:"items"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &feed); err != nil {
		t.Fatalf("%d %s", rec.Code, rec.Body.String())
	}
	var got []string
	for _, it := range feed.Items {
		got = append(got, it.Title+"="+it.Trailer)
	}
	// Two films to a show; the film without a trailer left out.
	if strings.Join(got, ",") != "Doc A=yt11,Docuseries=yt21" {
		t.Errorf("feed: %v", got)
	}

	rec = httptest.NewRecorder()
	mux.ServeHTTP(rec, httptest.NewRequest("GET", "/api/watch/trailers/nope", nil))
	if rec.Code != http.StatusNotFound {
		t.Errorf("unknown mix: %d", rec.Code)
	}
}
