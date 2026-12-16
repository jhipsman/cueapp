package api

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

// fakeTMDBForSearch knows one actor (Tom Hanks), one topic (zombie), one
// film called "Comedy Club", and answers any discover with a film or show
// tagged with what it was asked for.
func fakeTMDBForSearch(t *testing.T) (*httptest.Server, *[]string) {
	t.Helper()
	var asked []string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		reply := func(v any) { _ = json.NewEncoder(w).Encode(v) }
		q := r.URL.Query()
		asked = append(asked, r.URL.Path+"?"+q.Encode())
		switch r.URL.Path {
		case "/search/multi":
			switch strings.ToLower(q.Get("query")) {
			case "comedy":
				reply(map[string]any{"results": []map[string]any{{"media_type": "movie", "id": 1, "title": "Comedy Club", "poster_path": "/c.jpg"}}})
			case "love is":
				// TMDB's order: the closest words first, whatever's being watched.
				reply(map[string]any{"results": []map[string]any{
					{"media_type": "tv", "id": 70, "name": "Love Is a Many Splendored Thing", "poster_path": "/o.jpg", "popularity": 2, "vote_count": 3, "first_air_date": "1967-09-18"},
					{"media_type": "movie", "id": 71, "title": "Love Is Strange", "poster_path": "/s.jpg", "popularity": 9, "vote_count": 400, "release_date": "2014-08-22"},
					{"media_type": "tv", "id": 72, "name": "Love Is Blind", "poster_path": "/b.jpg", "popularity": 160, "vote_count": 300, "first_air_date": "2020-02-13"},
					{"media_type": "tv", "id": 73, "name": "Lovesick", "poster_path": "/l.jpg", "popularity": 30, "vote_count": 200, "first_air_date": "2014-10-02"},
					{"media_type": "tv", "id": 74, "name": "Love Is Hot", "poster_path": "/k.jpg", "popularity": 120, "vote_count": 20, "first_air_date": "2025-01-10", "original_language": "ko"},
				}})
			case "breaking bad":
				reply(map[string]any{"results": []map[string]any{{"media_type": "tv", "id": 1396, "name": "Breaking Bad", "poster_path": "/b.jpg"}}})
			default:
				reply(map[string]any{"results": []any{}})
			}
		case "/search/person":
			if strings.EqualFold(q.Get("query"), "kim kardashian") {
				reply(map[string]any{"results": []map[string]any{{"id": 40, "name": "Kim Kardashian", "known_for_department": "Acting", "popularity": 30}}})
				return
			}
			if strings.EqualFold(q.Get("query"), "tom hanks") {
				reply(map[string]any{"results": []map[string]any{{"id": 31, "name": "Tom Hanks", "known_for_department": "Acting", "popularity": 40}}})
			} else {
				reply(map[string]any{"results": []any{}})
			}
		case "/person/31":
			reply(map[string]any{"id": 31, "name": "Tom Hanks", "combined_credits": map[string]any{"cast": []map[string]any{
				{"media_type": "movie", "id": 13, "title": "Forrest Gump", "poster_path": "/f.jpg", "vote_count": 27000},
				{"media_type": "movie", "id": 862, "title": "Toy Story", "poster_path": "/t.jpg", "vote_count": 18000},
				{"media_type": "tv", "id": 999, "name": "Late Night Talk", "poster_path": "/l.jpg", "vote_count": 99999, "genre_ids": []int{10767}},
			}}})
		case "/person/40":
			reply(map[string]any{"id": 40, "name": "Kim Kardashian", "combined_credits": map[string]any{"cast": []map[string]any{
				{"media_type": "tv", "id": 120, "name": "Keeping Up with the Kardashians", "poster_path": "/k.jpg", "vote_count": 400, "genre_ids": []int{10764}},
				{"media_type": "tv", "id": 121, "name": "The Kardashians", "poster_path": "/t.jpg", "vote_count": 200, "genre_ids": []int{10764}},
				{"media_type": "tv", "id": 122, "name": "A Talk Show", "poster_path": "/a.jpg", "vote_count": 900, "genre_ids": []int{10767}},
			}}})
		case "/search/keyword":
			if strings.Contains(strings.ToLower(q.Get("query")), "zombie") {
				reply(map[string]any{"results": []map[string]any{{"id": 12377, "name": "zombie"}}})
			} else {
				reply(map[string]any{"results": []any{}})
			}
		case "/discover/movie":
			reply(map[string]any{"results": []map[string]any{{"id": 500, "title": "Found by " + q.Get("with_genres") + "/" + q.Get("with_keywords"), "poster_path": "/d.jpg"}}})
		case "/discover/tv":
			reply(map[string]any{"results": []map[string]any{{"id": 600, "name": "Show by " + q.Get("with_genres") + "/" + q.Get("with_keywords"), "poster_path": "/s.jpg"}}})
		default:
			reply(map[string]any{"results": []any{}})
		}
	}))
	t.Cleanup(srv.Close)
	return srv, &asked
}

func TestSmartSearch(t *testing.T) {
	s := newBareServer(t)
	srv, asked := fakeTMDBForSearch(t)
	s.TestSetTMDBBaseURL("key", srv.URL)
	search := func(q string) watchSearchAnswer {
		t.Helper()
		ans := s.smartSearch(context.Background(), q)
		return ans
	}
	titles := func(sec watchSearchRow) []string {
		var out []string
		for _, c := range sec.Items {
			out = append(out, c.Title)
		}
		return out
	}

	// A person: what they're in (not the talk shows), best known first.
	ans := search("tom hanks")
	if len(ans.Sections) == 0 || ans.Sections[0].Key != "person" || ans.Sections[0].Title != "With Tom Hanks" {
		t.Fatalf("tom hanks: %+v", ans.Sections)
	}
	if got := titles(ans.Sections[0]); strings.Join(got, ",") != "Forrest Gump,Toy Story" {
		t.Errorf("tom hanks: %v", got)
	}

	// A genre: comedies first, then the film named like it.
	ans = search("comedy")
	if len(ans.Sections) < 2 || ans.Sections[0].Key != "intent" || ans.Sections[1].Key != "titles" {
		t.Fatalf("comedy: %+v", ans.Sections)
	}
	if ans.Understood != "Comedy movies and shows" || titles(ans.Sections[0])[0] != "Found by 35/" {
		t.Errorf("comedy: %q %v", ans.Understood, titles(ans.Sections[0]))
	}

	// Genre, decade, kind: one browse of films.
	*asked = nil
	ans = search("funny 90s movies")
	if ans.Understood != "Comedy movies from the 1990s" {
		t.Errorf("funny 90s movies: %q", ans.Understood)
	}
	sawDecade := false
	for _, a := range *asked {
		if strings.HasPrefix(a, "/discover/tv") {
			t.Errorf("asked for shows: %s", a)
		}
		if strings.Contains(a, "primary_release_date.gte=1990-01-01") {
			sawDecade = true
		}
	}
	if !sawDecade {
		t.Errorf("no 1990s browse in %v", *asked)
	}

	// A topic, plural and all.
	ans = search("zombies")
	if len(ans.Sections) == 0 || ans.Sections[0].Key != "topic" || ans.Sections[0].Title != "About zombie" {
		t.Fatalf("zombies: %+v", ans.Sections)
	}
	// A topic with a kind: films tagged with it.
	ans = search("zombie movies")
	if len(ans.Sections) == 0 || titles(ans.Sections[0])[0] != "Found by /12377" {
		t.Errorf("zombie movies: %+v", ans.Sections)
	}

	// A misspelling: the spelling that finds it.
	ans = search("breaking badd")
	if ans.DidYouMean != "breaking bad" || len(ans.Sections) != 1 {
		t.Errorf("breaking badd: %+v", ans)
	}
}

// Reality, as people search for it: a hit show ahead of old ones with a
// closer name, the reality shows a reality star is known for, and new
// reality including new seasons of long-running shows.
func TestSearchReality(t *testing.T) {
	s := newBareServer(t)
	srv, asked := fakeTMDBForSearch(t)
	s.TestSetTMDBBaseURL("key", srv.URL)
	names := func(sec watchSearchRow) string {
		var out []string
		for _, c := range sec.Items {
			out = append(out, c.Title)
		}
		return strings.Join(out, ",")
	}

	// Typing "love is": the show everyone's watching first, not the 1967 soap.
	ans := s.smartSearch(context.Background(), "love is")
	if len(ans.Sections) == 0 || ans.Sections[0].Key != "titles" {
		t.Fatalf("love is: %+v", ans.Sections)
	}
	// (A popular Korean show named like it comes after the English ones.)
	if got := names(ans.Sections[0]); !strings.HasPrefix(got, "Love Is Blind,Love Is Strange,Love Is a Many Splendored Thing,Love Is Hot") {
		t.Errorf("love is: %s", got)
	}

	// A reality star: their reality shows (not the talk show).
	ans = s.smartSearch(context.Background(), "kim kardashian")
	if len(ans.Sections) == 0 || ans.Sections[0].Key != "person" {
		t.Fatalf("kim kardashian: %+v", ans.Sections)
	}
	if got := names(ans.Sections[0]); got != "Keeping Up with the Kardashians,The Kardashians" {
		t.Errorf("kim kardashian: %s", got)
	}

	// "reality": reality shows with a low floor of votes, the most watched first.
	*asked = nil
	s.smartSearch(context.Background(), "reality")
	saw := false
	for _, a := range *asked {
		if strings.HasPrefix(a, "/discover/tv") && strings.Contains(a, "with_genres=10764") {
			saw = true
			if !strings.Contains(a, "vote_count.gte=20") || !strings.Contains(a, "sort_by=popularity.desc") || !strings.Contains(a, "with_original_language=en") {
				t.Errorf("reality: %s", a)
			}
		}
	}
	if !saw {
		t.Errorf("reality: no browse of reality shows in %v", *asked)
	}

	// "new reality shows": anything with an episode this year (new seasons too).
	*asked = nil
	s.smartSearch(context.Background(), "new reality shows")
	saw = false
	for _, a := range *asked {
		if strings.HasPrefix(a, "/discover/tv") && strings.Contains(a, "with_genres=10764") {
			saw = true
			if !strings.Contains(a, "air_date.gte=") || strings.Contains(a, "first_air_date.gte=") || !strings.Contains(a, "vote_count.gte=1&") {
				t.Errorf("new reality shows: %s", a)
			}
		}
	}
	if !saw {
		t.Errorf("new reality shows: no browse in %v", *asked)
	}
}

func TestTitleTier(t *testing.T) {
	for _, c := range []struct {
		title, q string
		want     int
	}{
		{"Love Is Blind", "love is blind", 3},
		{"Love Is Blind", "love is", 2},
		{"Love Island", "love isl", 2},
		{"Too Hot to Handle", "hot handle", 1},
		{"The Bachelor", "bachelorette", 0},
	} {
		if got := titleTier(c.title, searchNorm(c.q)); got != c.want {
			t.Errorf("titleTier(%q, %q) = %d, want %d", c.title, c.q, got, c.want)
		}
	}
}
