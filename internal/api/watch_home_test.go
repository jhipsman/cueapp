package api

import (
	"bufio"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/jhipsman/cueapp/internal/auth"
	"github.com/jhipsman/cueapp/internal/watch"
)

// Exercise the real play route, profile check and flushing middleware. Only
// the signed-in account and upstream metadata are test fixtures.
func homeFixture(t *testing.T, metadata http.HandlerFunc) (*Server, *httptest.Server, watch.Profile) {
	t.Helper()
	s := newBareServer(t)
	tmdb := httptest.NewServer(metadata)
	t.Cleanup(tmdb.Close)
	s.TestSetTMDBBaseURL("test", tmdb.URL)
	if _, err := s.db.Exec("INSERT INTO users (id, username, password_hash, is_admin) VALUES (1, 'viewer', 'x', 0)"); err != nil {
		t.Fatal(err)
	}
	user := &auth.User{ID: 1, Username: "viewer"}
	profiles, err := s.householdProfiles(user)
	if err != nil {
		t.Fatal(err)
	}
	handler := s.busyGuard(noStore(s.protectedRoutes()))
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		handler.ServeHTTP(w, r.WithContext(auth.WithUser(r.Context(), user)))
	}))
	server.Client().Timeout = 5 * time.Second
	t.Cleanup(server.Close)
	return s, server, profiles[0]
}

func requestHome(t *testing.T, server *httptest.Server, query, token string) *http.Response {
	t.Helper()
	req, err := http.NewRequest(http.MethodGet, server.URL+"/api/watch/home"+query, nil)
	if err != nil {
		t.Fatal(err)
	}
	req.Header.Set(profileHeader, token)
	resp, err := server.Client().Do(req)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { resp.Body.Close() })
	return resp
}

func readHomeLine(t *testing.T, reader *bufio.Reader) watchHome {
	t.Helper()
	line, err := reader.ReadBytes('\n')
	if err != nil {
		t.Fatal(err)
	}
	var result watchHome
	if err := json.Unmarshal(line, &result); err != nil || result.Rows == nil {
		t.Fatalf("invalid Home snapshot %q: %v", line, err)
	}
	return result
}

func TestProgressiveHomeBeforeServiceLists(t *testing.T) {
	blocked := make(chan struct{})
	release := make(chan struct{})
	unblock := sync.OnceFunc(func() { close(release) })
	defer unblock()
	const movies = `{"page":1,"results":[
		{"id":981101,"title":"Safe","poster_path":"/p","overview":"Planet","backdrop_path":"/b"},
		{"id":981102,"title":"Mature","poster_path":"/p","overview":"Drama","backdrop_path":"/b"},
		{"id":981103,"title":"Disliked","poster_path":"/p","overview":"News","backdrop_path":"/b"},
		{"id":981104,"title":"Scary","poster_path":"/p","overview":"Ghost","backdrop_path":"/b","genre_ids":[27]}
	]}`
	s, server, owner := homeFixture(t, func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/watch/providers/movie":
			close(blocked)
			select {
			case <-release:
			case <-r.Context().Done():
				return
			}
		case "/trending/movie/week":
			fmt.Fprint(w, movies)
			return
		case "/discover/movie":
			if r.URL.Query().Get("with_watch_providers") == "8" {
				fmt.Fprint(w, movies)
				return
			}
		case "/movie/981101", "/movie/981102", "/movie/981103", "/movie/981104":
			cert := "PG"
			if r.URL.Path == "/movie/981102" {
				cert = "R"
			}
			fmt.Fprintf(w, `{"release_dates":{"results":[{"iso_3166_1":"US","release_dates":[{"type":4,"release_date":"2018-01-01","certification":"%s"}]}]}}`, cert)
			return
		}
		fmt.Fprint(w, `{"results":[]}`)
	})
	// No conversion worker should need to start for the synthetic banner.
	if err := os.MkdirAll(s.previewDir(), 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(s.previewDir(), "movie-981101.mp4"), []byte("stub"), 0600); err != nil {
		t.Fatal(err)
	}
	teen, err := s.WatchRepo.AddProfile(owner.UserID, "Teen", "blue")
	if err != nil {
		t.Fatal(err)
	}
	limit := "PG-13"
	teen, err = s.WatchRepo.UpdateProfile(owner.UserID, teen.ID, watch.ProfileChange{MaxRating: &limit})
	if err != nil {
		t.Fatal(err)
	}
	token, err := s.profileToken(teen)
	if err != nil {
		t.Fatal(err)
	}
	if err := s.WatchRepo.SetMark(teen.ID, "movie", 981103, watch.MarkDown, true); err != nil {
		t.Fatal(err)
	}
	if err := s.WatchRepo.SaveProgress(owner.ID, watch.Progress{Kind: "movie", TMDBID: 981105, Title: "Owner only", Position: 30, Duration: 200}); err != nil {
		t.Fatal(err)
	}

	resp := requestHome(t, server, "?progressive=1", token)
	if resp.StatusCode != 200 || resp.Header.Get("Content-Type") != "application/x-ndjson" || resp.Header.Get("Cache-Control") != "no-store" || resp.Header.Get("X-Accel-Buffering") != "no" {
		t.Fatalf("stream response %d %v", resp.StatusCode, resp.Header)
	}
	reader := bufio.NewReader(resp.Body)
	early := readHomeLine(t, reader)
	select {
	case <-blocked:
	case <-time.After(2 * time.Second):
		t.Fatal("service lookup did not start")
	}
	if !early.Partial || len(early.Top10) != 0 {
		t.Fatal("first result waited on services")
	}
	unblock()
	final := readHomeLine(t, reader)
	if _, err := reader.ReadByte(); err != io.EOF {
		t.Fatalf("expected exactly two lines, got %v", err)
	}
	for _, home := range []watchHome{early, final} {
		if home.Hero == nil || home.Hero.TMDBID != 981101 || len(home.Rows) != 1 || home.Rows[0].Key != "trending-movies" {
			t.Fatalf("unexpected Home %+v", home)
		}
		items := home.Rows[0].Items
		if len(items) != 2 || items[0].TMDBID != 981101 || items[0].Quiet || items[1].TMDBID != 981104 || !items[1].Quiet {
			t.Fatalf("profile or quiet filters lost: %+v", items)
		}
	}
	if final.Partial || len(final.Top10) != 1 || len(final.Top10[0].Items) != 2 || len(final.Top10[0].Movies) != 2 || !final.Hero.Top10 {
		t.Fatalf("filtered Top 10 missing: %+v", final.Top10)
	}
	// Legacy clients must still receive one complete JSON object.
	regular := requestHome(t, server, "", token)
	body, err := io.ReadAll(regular.Body)
	var legacy watchHome
	if err != nil || regular.Header.Get("Content-Type") != "application/json" || json.Unmarshal(body, &legacy) != nil || !reflect.DeepEqual(legacy, final) {
		t.Fatalf("legacy Home differs: %v %s", err, body)
	}
}

func TestProgressiveHomeContinueAndCancel(t *testing.T) {
	started := make(chan struct{})
	canceled := make(chan struct{})
	start := sync.OnceFunc(func() { close(started) })
	cancel := sync.OnceFunc(func() { close(canceled) })
	s, server, owner := homeFixture(t, func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/discover/movie", "/discover/tv":
			if r.URL.Query().Get("with_watch_providers") != "" || r.URL.Query().Get("with_genres") == "" {
				t.Errorf("unexpected service or general shelf %s", r.URL.Path)
			}
			start()
			<-r.Context().Done()
			cancel()
		case "/movie/981201":
			fmt.Fprint(w, `{"release_dates":{"results":[{"iso_3166_1":"US","release_dates":[{"certification":"PG"}]}]}}`)
		default:
			t.Errorf("unexpected metadata request %s", r.URL.Path)
			fmt.Fprint(w, `{"results":[]}`)
		}
	})
	child, err := s.WatchRepo.AddProfile(owner.UserID, "Child", "blue")
	if err != nil {
		t.Fatal(err)
	}
	limit, pin := "PG", "1234"
	child, err = s.WatchRepo.UpdateProfile(owner.UserID, child.ID, watch.ProfileChange{MaxRating: &limit, PIN: &pin})
	if err != nil {
		t.Fatal(err)
	}
	token, err := s.profileToken(child)
	if err != nil {
		t.Fatal(err)
	}
	for _, id := range []int{981201, 981202} {
		if err := s.WatchRepo.SaveProgress(child.ID, watch.Progress{Kind: "movie", TMDBID: id, Title: "Example", Position: 310, Duration: 1000}); err != nil {
			t.Fatal(err)
		}
	}
	if err := s.WatchRepo.SetMark(child.ID, "movie", 981202, watch.MarkHidden, true); err != nil {
		t.Fatal(err)
	}
	denied := requestHome(t, server, "?progressive=1", "invalid")
	if denied.StatusCode != http.StatusConflict || denied.Header.Get("Content-Type") != "application/json" {
		t.Fatalf("missing PIN token gave %d %v", denied.StatusCode, denied.Header)
	}
	resp := requestHome(t, server, "?progressive=1", token)
	first := readHomeLine(t, bufio.NewReader(resp.Body))
	if first.Hero != nil || len(first.Rows) != 1 || first.Rows[0].Key != "continue" || len(first.Rows[0].Items) != 1 || first.Rows[0].Items[0].TMDBID != 981201 {
		t.Fatalf("unexpected child snapshot %+v", first)
	}
	select {
	case <-started:
	case <-time.After(2 * time.Second):
		t.Fatal("no kids' shelves started")
	}
	resp.Body.Close()
	select {
	case <-canceled:
	case <-time.After(2 * time.Second):
		t.Fatal("closing the stream left metadata requests running")
	}
}

func TestHomeQuietUnknown(t *testing.T) {
	s := &Server{}
	row := watchRow{Key: "trending-tv", Items: []watchCard{{Kind: "tv", TMDBID: 981301, Title: "Unknown", BackdropURL: "image", Overview: "show"}}}
	got := s.filterHomeRow(context.Background(), watch.Profile{}, nil, row, false)
	if len(got.Items) != 1 || !got.Items[0].Quiet || homeHero([]watchRow{got}) != nil {
		t.Fatalf("promoted title without confirmed details %+v", got)
	}
}

func TestProgressiveHomeEmpty(t *testing.T) {
	s, server, profile := homeFixture(t, func(w http.ResponseWriter, _ *http.Request) { fmt.Fprint(w, `{"results":[]}`) })
	resp := requestHome(t, server, "?progressive=1", "")
	body, err := io.ReadAll(resp.Body)
	if err != nil || strings.TrimSpace(string(body)) != `{"rows":[]}` {
		t.Fatalf("expected one empty final object, got %s (%v)", body, err)
	}
	if err := s.Auth.SetPermissions(profile.UserID, auth.Permissions{}); err != nil {
		t.Fatal(err)
	}
	denied := requestHome(t, server, "?progressive=1", "")
	if denied.StatusCode != http.StatusForbidden || denied.Header.Get("Content-Type") != "application/json" {
		t.Fatalf("play permission did not guard streaming: %d %v", denied.StatusCode, denied.Header)
	}
}

func TestProgressiveHomeResumesBeforeMetadata(t *testing.T) {
	blocked := make(chan struct{})
	release := make(chan struct{})
	start := sync.OnceFunc(func() { close(blocked) })
	unblock := sync.OnceFunc(func() { close(release) })
	defer unblock()
	s, server, owner := homeFixture(t, func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.URL.Path == "/trending/tv/week":
			fmt.Fprint(w, `{"results":[{"id":981450,"name":"Planet","poster_path":"/p","overview":"Nature","backdrop_path":"/b"}]}`)
		case r.URL.Path == "/trending/movie/week":
			select {
			case <-release:
			case <-r.Context().Done():
				return
			}
			fmt.Fprint(w, `{"results":[{"id":981451,"title":"Ocean","poster_path":"/p","overview":"Nature","backdrop_path":"/b"}]}`)
		case r.URL.Path == "/movie/981451":
			fmt.Fprint(w, `{"release_dates":{"results":[{"iso_3166_1":"US","release_dates":[{"type":4,"release_date":"2018-01-01","certification":"PG"}]}]}}`)
		case r.URL.Path == "/tv/981450":
			fmt.Fprint(w, `{"content_ratings":{"results":[{"iso_3166_1":"US","rating":"TV-PG"}]}}`)
		case strings.HasPrefix(r.URL.Path, "/movie/9814") && !strings.HasSuffix(r.URL.Path, "/recommendations"):
			start()
			select {
			case <-release:
			case <-r.Context().Done():
				return
			}
			fmt.Fprint(w, `{"release_dates":{"results":[{"iso_3166_1":"US","release_dates":[{"certification":"PG"}]}]}}`)
		default:
			fmt.Fprint(w, `{"results":[]}`)
		}
	})
	if err := os.MkdirAll(s.previewDir(), 0700); err != nil {
		t.Fatal(err)
	}
	for _, key := range []string{"tv-981450-1-1", "movie-981410", "movie-981406", "movie-981405"} {
		if err := os.WriteFile(filepath.Join(s.previewDir(), key+".mp4"), []byte("stub"), 0600); err != nil {
			t.Fatal(err)
		}
	}
	now := time.Now().Add(-time.Minute)
	for i := range 11 {
		p := watch.Progress{Kind: "movie", TMDBID: 981400 + i, Title: "Resume", Position: 50, Duration: 100, UpdatedAt: now.Add(time.Duration(i) * time.Second)}
		switch i {
		case 9:
			p.Position = 100
		case 10:
			p.Position = 0
		}
		quietKnown.Delete(quietKey(p.Kind, p.TMDBID))
		if err := s.WatchRepo.SaveProgress(owner.ID, p); err != nil {
			t.Fatal(err)
		}
	}
	for id, mark := range map[int]string{981407: watch.MarkHidden, 981408: watch.MarkDown} {
		if err := s.WatchRepo.SetMark(owner.ID, "movie", id, mark, true); err != nil {
			t.Fatal(err)
		}
	}

	// A quiet lookup has a four-second deadline. Neither partial may wait
	// for it to expire, and the second frame must keep the resume row.
	server.Client().Timeout = 3 * time.Second
	resp := requestHome(t, server, "?progressive=1", "")
	reader := bufio.NewReader(resp.Body)
	resume := readHomeLine(t, reader)
	if !resume.Partial || resume.Hero != nil || len(resume.Rows) != 1 || resume.Rows[0].Key != "continue" || len(resume.Rows[0].Items) != 6 {
		t.Fatalf("first snapshot %+v", resume)
	}
	for i, c := range resume.Rows[0].Items {
		if c.TMDBID != 981406-i || c.Progress != .5 || !c.Quiet {
			t.Fatalf("resume card %d: %+v", i, c)
		}
	}
	trending := readHomeLine(t, reader)
	if !trending.Partial || trending.Hero == nil || trending.Hero.TMDBID != 981450 || len(trending.Rows) != 2 || !reflect.DeepEqual(resume.Rows[0], trending.Rows[0]) {
		t.Fatalf("second snapshot %+v", trending)
	}
	select {
	case <-blocked:
	case <-time.After(time.Second):
		t.Fatal("progress details never requested")
	}
	unblock()
	final := readHomeLine(t, reader)
	if final.Partial || len(final.Rows) != 3 || len(final.Rows[0].Items) != 8 || final.Rows[0].Items[0].TMDBID != 981410 || final.Rows[0].Items[1].TMDBID != 981406 || final.Rows[0].Items[1].Quiet {
		t.Fatalf("full history lost order or metadata %+v", final)
	}
	if final.Rows[1].Key != "trending-movies" || final.Hero == nil || final.Hero.TMDBID != trending.Hero.TMDBID || final.Hero.Kind != trending.Hero.Kind {
		t.Fatalf("the later movie shelf changed the Play target: %+v", final.Hero)
	}
	if _, err := reader.ReadByte(); err != io.EOF {
		t.Fatalf("expected exactly three lines, got %v", err)
	}
}
