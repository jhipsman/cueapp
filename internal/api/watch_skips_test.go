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

func TestSkipsLearnedFromTheHousehold(t *testing.T) {
	s := newBareServer(t)
	if _, err := s.db.Exec(`INSERT INTO users (id, username, password_hash, is_admin) VALUES (1, 'dad', 'x', 1)`); err != nil {
		t.Fatal(err)
	}
	owner := &auth.User{ID: 1, Username: "dad", IsAdmin: true}
	routes := s.protectedRoutes()
	do := func(method, target, body string) *httptest.ResponseRecorder {
		w := httptest.NewRecorder()
		routes.ServeHTTP(w, httptest.NewRequest(method, target, strings.NewReader(body)).WithContext(auth.WithUser(context.Background(), owner)))
		return w
	}
	get := func(target string) skipsAnswer {
		w := do("GET", target, "")
		if w.Code != http.StatusOK {
			t.Fatalf("%s: %d %s", target, w.Code, w.Body)
		}
		var a skipsAnswer
		_ = json.Unmarshal(w.Body.Bytes(), &a)
		return a
	}
	if a := get("/api/watch/skips/tv/42?season=1&episode=3&duration=1500"); a.Intro != nil || a.CreditsStart != 0 {
		t.Fatalf("nothing known yet: %+v", a)
	}
	// Jumped from 0:31 to 1:52 in episode 2; pressed Next with 1:30 to go.
	for _, body := range []string{
		`{"kind":"tv","tmdbId":42,"season":1,"segment":"intro","start":31,"end":112}`,
		`{"kind":"tv","tmdbId":42,"season":1,"segment":"credits","start":1410,"duration":1500}`,
		`{"kind":"tv","tmdbId":42,"season":1,"segment":"intro","start":900,"end":1000}`, // not an intro: ignored
	} {
		if w := do("POST", "/api/watch/skips/learn", body); w.Code != http.StatusNoContent {
			t.Fatalf("learn %s: %d %s", body, w.Code, w.Body)
		}
	}
	a := get("/api/watch/skips/tv/42?season=1&episode=3&duration=1440")
	if a.Intro == nil || a.Intro.Start != 31 || a.Intro.End != 112 || a.CreditsStart != 1350 || a.Source != "learned" {
		t.Fatalf("learned: %+v %+v", a, a.Intro)
	}
	// Another season uses the show's intro; without a length, credits say
	// how long before the end.
	a = get("/api/watch/skips/tv/42?season=2&episode=1")
	if a.Intro == nil || a.Intro.End != 112 || a.CreditsFromEnd != 90 {
		t.Fatalf("other season: %+v", a)
	}
	// Next pressed with 9 minutes to go isn't the credits: not learned, and
	// a mark that far back saved before is ignored.
	if w := do("POST", "/api/watch/skips/learn", `{"kind":"tv","tmdbId":43,"season":1,"segment":"credits","start":960,"duration":1500}`); w.Code != http.StatusNoContent {
		t.Fatalf("learn far: %d", w.Code)
	}
	if a = get("/api/watch/skips/tv/43?season=1&episode=1&duration=1500"); a.CreditsStart != 0 || a.CreditsFromEnd != 0 {
		t.Fatalf("9 minutes before the end was learned as the credits: %+v", a)
	}
	if err := s.WatchRepo.SetSkipMark("tv", 44, 1, "credits", 0, 540); err != nil {
		t.Fatal(err)
	}
	if a = get("/api/watch/skips/tv/44?season=1&episode=1"); a.CreditsFromEnd != 0 {
		t.Fatalf("an old 9-minute mark is still used: %+v", a)
	}
}

func TestLearnedIntroStart(t *testing.T) {
	for _, c := range []struct{ start, end, want float64 }{
		{105, 120, 70}, // jumped near the end: shows from 50 s before
		{40, 120, 40},  // learned from the start: as learned
		{20, 45, 0},    // never before the episode starts
	} {
		if got := learnedIntroStart(c.start, c.end); got != c.want {
			t.Errorf("learned %.0f-%.0f: shows from %.0f, want %.0f", c.start, c.end, got, c.want)
		}
	}
}

func TestSkipsMarkedByTheViewer(t *testing.T) {
	s := newBareServer(t)
	if _, err := s.db.Exec(`INSERT INTO users (id, username, password_hash, is_admin) VALUES (1, 'dad', 'x', 1)`); err != nil {
		t.Fatal(err)
	}
	owner := &auth.User{ID: 1, Username: "dad", IsAdmin: true}
	routes := s.protectedRoutes()
	do := func(method, target, body string) *httptest.ResponseRecorder {
		w := httptest.NewRecorder()
		routes.ServeHTTP(w, httptest.NewRequest(method, target, strings.NewReader(body)).WithContext(auth.WithUser(context.Background(), owner)))
		return w
	}
	get := func(target string) skipsAnswer {
		w := do("GET", target, "")
		if w.Code != http.StatusOK {
			t.Fatalf("%s: %d %s", target, w.Code, w.Body)
		}
		var a skipsAnswer
		_ = json.Unmarshal(w.Body.Bytes(), &a)
		return a
	}
	post := func(path, body string, want int) {
		t.Helper()
		if w := do("POST", path, body); w.Code != want {
			t.Fatalf("%s %s: %d %s", path, body, w.Code, w.Body)
		}
	}
	// A jump teaches a rough intro; marking it replaces that, after a
	// 10-minute cold open (too late for a jump to count), used exactly.
	post("/api/watch/skips/learn", `{"kind":"tv","tmdbId":50,"season":1,"segment":"intro","start":100,"end":130}`, http.StatusNoContent)
	post("/api/watch/skips/learn", `{"kind":"tv","tmdbId":50,"season":1,"segment":"intro","start":600,"end":640,"marked":true}`, http.StatusNoContent)
	a := get("/api/watch/skips/tv/50?season=1&episode=2")
	if a.Intro == nil || a.Intro.Start != 600 || a.Intro.End != 640 || !a.IntroMarked {
		t.Fatalf("marked intro: %+v %+v", a, a.Intro)
	}
	// A later jump doesn't replace what was marked.
	post("/api/watch/skips/learn", `{"kind":"tv","tmdbId":50,"season":1,"segment":"intro","start":20,"end":90}`, http.StatusNoContent)
	if a = get("/api/watch/skips/tv/50?season=1&episode=3"); a.Intro == nil || a.Intro.Start != 600 {
		t.Fatalf("a jump replaced the marked intro: %+v", a.Intro)
	}
	// Other seasons use it too.
	if a = get("/api/watch/skips/tv/50?season=3&episode=1"); a.Intro == nil || a.Intro.End != 640 {
		t.Fatalf("other season: %+v", a.Intro)
	}
	// Marked credits may be longer than learned ones (a scene after them).
	post("/api/watch/skips/learn", `{"kind":"tv","tmdbId":50,"season":1,"segment":"credits","start":2700,"duration":3000,"marked":true}`, http.StatusNoContent)
	if a = get("/api/watch/skips/tv/50?season=1&episode=2&duration=3000"); a.CreditsStart != 2700 || !a.CreditsMarked {
		t.Fatalf("marked credits: %+v", a)
	}
	// Nonsense is refused, so the TV can say so.
	post("/api/watch/skips/learn", `{"kind":"tv","tmdbId":50,"season":1,"segment":"intro","start":10,"end":12,"marked":true}`, http.StatusBadRequest)
	post("/api/watch/skips/learn", `{"kind":"tv","tmdbId":50,"season":1,"segment":"credits","start":100,"duration":3000,"marked":true}`, http.StatusBadRequest)
	// Forget: back to nothing known, in every season.
	post("/api/watch/skips/forget", `{"kind":"tv","tmdbId":50,"segment":"intro"}`, http.StatusNoContent)
	if a = get("/api/watch/skips/tv/50?season=1&episode=2"); a.Intro != nil || a.CreditsFromEnd != 300 {
		t.Fatalf("after forgetting the intro: %+v", a)
	}
	post("/api/watch/skips/forget", `{"kind":"tv","tmdbId":50,"segment":"opening"}`, http.StatusBadRequest)
}
