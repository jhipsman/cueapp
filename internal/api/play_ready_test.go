package api

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/jhipsman/cueapp/internal/quality"
	"github.com/jhipsman/cueapp/internal/watch"
)

// Never a camera recording of a film that's out properly, nor a sample,
// whether Cue's own search or an add-on found it.
func TestWatchableCandidates(t *testing.T) {
	s := newBareServer(t)
	cands := []playCandidate{
		{Release: "Dune.Part.Two.2024.HDCAM.x264", URL: "https://a/1", Source: "Comet", Tier: quality.TierPreRelease},
		{Release: "Dune.Part.Two.2024.1080p.WEB-DL.Sample", URL: "https://a/2", Source: "Comet", Tier: quality.Tier("1080p")},
		{Release: "Dune.Part.Two.2024.2160p.WEB-DL.DDP5.1", URL: "https://a/3", Source: "Comet", Tier: quality.Tier("2160p")},
	}
	got := s.watchableCandidates(cands, playTarget{label: "Dune: Part Two"})
	if len(got) != 1 || got[0].URL != "https://a/3" {
		t.Fatalf("out properly: %+v", got)
	}
	// Only in theaters: a camera recording is all there is (and it's tagged so).
	got = s.watchableCandidates(cands, playTarget{label: "Dune: Part Two", inTheaters: true})
	if len(got) != 2 || got[0].URL != "https://a/1" {
		t.Fatalf("in theaters: %+v", got)
	}
}

// A version is read a little before it plays: real video that comes fast
// passes; an error, a web page or a trickle doesn't.
func TestCheckLink(t *testing.T) {
	chunk := make([]byte, 64<<10)
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/fast.mkv":
			w.Header().Set("Content-Type", "video/x-matroska")
			w.WriteHeader(http.StatusPartialContent)
			for i := 0; i < checkBytes/len(chunk); i++ {
				_, _ = w.Write(chunk)
			}
		case "/slow.mkv":
			w.Header().Set("Content-Type", "video/x-matroska")
			w.WriteHeader(http.StatusPartialContent)
			for i := 0; i < 40; i++ {
				if _, err := w.Write(chunk); err != nil {
					return
				}
				w.(http.Flusher).Flush()
				time.Sleep(150 * time.Millisecond)
			}
		case "/page.mkv":
			w.Header().Set("Content-Type", "text/html")
			_, _ = w.Write([]byte("<html>not ready</html>"))
		default:
			http.NotFound(w, r)
		}
	}))
	t.Cleanup(srv.Close)
	old := linkClient
	linkClient = func() *http.Client { return srv.Client() }
	t.Cleanup(func() { linkClient = old })
	linkChecks.Lock()
	linkChecks.m = map[string]linkVerdict{}
	linkChecks.Unlock()

	if v := checkLink(context.Background(), srv.URL+"/fast.mkv", checkMinMbps); !v.ok {
		t.Errorf("fast: %+v", v)
	}
	for _, p := range []string{"/slow.mkv", "/page.mkv", "/gone.mkv"} {
		if v := checkLink(context.Background(), srv.URL+p, checkMinMbps); v.ok || v.why == "" {
			t.Errorf("%s: %+v", p, v)
		}
	}
	// Kept: asked again, it isn't read again.
	srv.Close()
	if v := checkLink(context.Background(), srv.URL+"/fast.mkv", checkMinMbps); !v.ok {
		t.Errorf("kept verdict: %+v", v)
	}
	// Needs as fast again and a half as its own bitrate, never under the floor.
	if got := needMbps(playCandidate{Size: 15 << 30}, 7200); got < 20 || got > 30 {
		t.Errorf("need for a 15 GB film: %.1f", got)
	}
	if got := needMbps(playCandidate{}, 7200); got != checkMinMbps {
		t.Errorf("need with no size: %.1f", got)
	}
}

// Rows show only what plays: what's been found not to is left out (the
// banner too), the profile's own rows mark it instead, and what hasn't
// been checked yet still shows.
func TestReadyHome(t *testing.T) {
	s := newBareServer(t)
	keeper = newReadyKeeper()
	t.Cleanup(func() { keeper = newReadyKeeper() })
	now := time.Now()
	card := func(id int, kind string) watchCard {
		return watchCard{Kind: kind, TMDBID: id, Title: "T", BackdropURL: "/b.jpg"}
	}
	keeper.note(readyKey("movie", 1, 0, 0), readyYes, now)
	keeper.note(readyKey("movie", 2, 0, 0), readyNone, now)
	keeper.note(readyKey("movie", 3, 0, 0), readyWaiting, now)
	keeper.note(readyKey("tv", 4, 2, 3), readyNone, now)
	home := watchHome{
		Hero: &watchCard{Kind: "movie", TMDBID: 2, Title: "Hero", BackdropURL: "/h.jpg"},
		Rows: []watchRow{
			{Key: "continue", Items: []watchCard{{Kind: "tv", TMDBID: 4, Season: 2, Episode: 3}}},
			{Key: "trending", Items: []watchCard{card(2, "movie"), card(1, "movie"), card(3, "movie"), card(5, "movie")}},
			{Key: "gone", Items: []watchCard{card(2, "movie")}},
		},
	}
	shared := home.Rows[1].Items
	s.readyHome(1, &home)
	if len(home.Rows) != 2 || home.Rows[0].Key != "continue" || home.Rows[1].Key != "trending" {
		t.Fatalf("rows: %+v", home.Rows)
	}
	if !home.Rows[0].Items[0].NotReady {
		t.Errorf("continue watching should be marked, not dropped: %+v", home.Rows[0].Items)
	}
	var ids []int
	for _, c := range home.Rows[1].Items {
		ids = append(ids, c.TMDBID)
	}
	if len(ids) != 2 || ids[0] != 1 || ids[1] != 5 {
		t.Errorf("trending kept %v, want [1 5] (2 plays nothing, 3 is waiting, 5 unchecked)", ids)
	}
	if home.Hero == nil || home.Hero.TMDBID != 1 {
		t.Errorf("banner should be the first ready title: %+v", home.Hero)
	}
	if len(shared) != 4 {
		t.Errorf("Home's kept answer was changed in place")
	}

	// Turned off for the profile: everything shows, marked.
	u, err := s.Auth.CreateUser("sam", "a-long-enough-password")
	if err != nil {
		t.Fatal(err)
	}
	p, err := s.WatchRepo.AddProfile(u.ID, "Sam", "teal")
	if err != nil {
		t.Fatal(err)
	}
	prefs := watch.DefaultStreamPrefs
	prefs.ReadyOnly = "off"
	if _, err := s.WatchRepo.SetStreamPrefs(u.ID, p.ID, prefs); err != nil {
		t.Fatal(err)
	}
	home = watchHome{Rows: []watchRow{{Key: "trending", Items: []watchCard{card(2, "movie"), card(1, "movie")}}}}
	s.readyHome(p.ID, &home)
	if len(home.Rows) != 1 || len(home.Rows[0].Items) != 2 || !home.Rows[0].Items[0].NotReady || home.Rows[0].Items[1].NotReady {
		t.Errorf("ready-only off: %+v", home.Rows)
	}
}

// The keeper checks the soonest first and doesn't queue a title twice, or
// one whose verdict is still believed.
func TestReadyKeeperQueue(t *testing.T) {
	k := newReadyKeeper()
	now := time.Now()
	k.note(readyKey("movie", 9, 0, 0), readyYes, now)
	k.want([]readyWant{
		{pid: 1, kind: "movie", tmdbID: 7, priority: 5},
		{pid: 1, kind: "movie", tmdbID: 8, priority: 1},
		{pid: 1, kind: "movie", tmdbID: 9, priority: 0}, // checked lately
		{pid: 1, kind: "movie", tmdbID: 7, priority: 9}, // queued sooner already
		{pid: 1, kind: "tv", tmdbID: 3, priority: 2},
	}, now)
	var got []string
	for {
		w, ok := k.next()
		if !ok {
			break
		}
		got = append(got, w.key())
		k.done(w.key())
	}
	if strings.Join(got, ",") != "movie:8,tv:3:1:1,movie:7" {
		t.Errorf("order: %v", got)
	}
	// A verdict lasts as long as it's believed: waiting for an hour.
	k.note("movie:7", readyWaiting, now.Add(-2*time.Hour))
	if _, ok := k.verdictOf("movie:7", now); ok {
		t.Errorf("an old waiting verdict should be checked again")
	}
	// Sends to Premiumize are limited each day.
	n := 0
	for k.mayPrepare(now) {
		n++
	}
	if n != readySendsPerDay {
		t.Errorf("sends a day: %d", n)
	}
}

func TestStreamPrefsReadyOnlyDefault(t *testing.T) {
	if got := (watch.StreamPrefs{}).Clean().ReadyOnly; got != "on" {
		t.Errorf("default ready-only: %q", got)
	}
	if got := (watch.StreamPrefs{ReadyOnly: "off"}).Clean().ReadyOnly; got != "off" {
		t.Errorf("kept off: %q", got)
	}
}

// Play never hands over a camera recording of a film that's out, and a
// version that comes too slowly gives way to the next one that doesn't.
func TestPlaySkipsCamerasAndSlowVersions(t *testing.T) {
	s := newBareServer(t)
	s.TestSetTMDBBaseURL("key", fakeTMDBForWatch(t).URL) // movie 550 is tt0137523
	chunk := make([]byte, 64<<10)
	files := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "video/x-matroska")
		w.WriteHeader(http.StatusPartialContent)
		for i := 0; i < checkBytes/len(chunk); i++ {
			if _, err := w.Write(chunk); err != nil {
				return
			}
			if r.URL.Path == "/slow.mkv" {
				w.(http.Flusher).Flush()
				time.Sleep(200 * time.Millisecond)
			}
		}
	}))
	t.Cleanup(files.Close)
	var addon *httptest.Server
	addon = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/cam":
			http.Redirect(w, r, files.URL+"/cam.mkv", http.StatusFound)
		case "/slow":
			http.Redirect(w, r, files.URL+"/slow.mkv", http.StatusFound)
		case "/fast":
			http.Redirect(w, r, files.URL+"/fast.mkv", http.StatusFound)
		case "/c/manifest.json":
			_, _ = w.Write([]byte(`{"id":"comet","name":"Comet","version":"2","resources":["stream"],"types":["movie"]}`))
		case "/c/stream/movie/tt0137523.json":
			_, _ = w.Write([]byte(`{"streams":[
				{"name":"[PM+] 2160p","description":"Fight.Club.1999.2160p.HDCAM.x264","url":"` + addon.URL + `/cam"},
				{"name":"[PM+] 2160p","description":"Fight.Club.1999.2160p.WEB-DL.x265","url":"` + addon.URL + `/slow"},
				{"name":"[PM+] 1080p","description":"Fight.Club.1999.1080p.BluRay.x264","url":"` + addon.URL + `/fast"}
			]}`))
		default:
			http.NotFound(w, r)
		}
	}))
	t.Cleanup(addon.Close)
	playCache = playLists{}
	t.Cleanup(func() { playCache = playLists{} })
	oldAddon, oldLink := addonLinkClient, linkClient
	addonLinkClient = func() *http.Client {
		return &http.Client{CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	}
	linkClient = func() *http.Client { return files.Client() }
	t.Cleanup(func() { addonLinkClient, linkClient = oldAddon, oldLink })
	linkChecks.Lock()
	linkChecks.m = map[string]linkVerdict{}
	linkChecks.Unlock()

	add := httptest.NewRecorder()
	s.handleAddStreamAddon(add, httptest.NewRequest("POST", "/", strings.NewReader(`{"url":"`+addon.URL+`/c/manifest.json"}`)))
	if add.Code != http.StatusOK {
		t.Fatalf("add: %d %s", add.Code, add.Body)
	}
	r := httptest.NewRequest("GET", "/", nil)
	r.SetPathValue("tmdbId", "550")
	w := httptest.NewRecorder()
	s.handlePlayTMDBMovie(w, r)
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), files.URL+"/fast.mkv") {
		t.Fatalf("play: %d %s", w.Code, w.Body)
	}
	if strings.Contains(w.Body.String(), "HDCAM") {
		t.Errorf("a camera recording was offered: %s", w.Body)
	}
}
