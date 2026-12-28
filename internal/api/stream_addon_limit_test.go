package api

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/jhipsman/cueapp/internal/stremio"
)

// ElfHosted's public add-ons give an address 100 lookups, one more a
// minute: the background spends only what Play won't need.
func TestBackgroundLeavesTheAddonAllowanceToPlay(t *testing.T) {
	resetAddonLimits()
	t.Cleanup(resetAddonLimits)
	now := time.Now()
	host := "comet.elfhosted.com"
	n := 0
	for addonMayAsk(host, true, now) {
		n++
		if n > addonPublicBurst {
			t.Fatal("the background never stops")
		}
	}
	if n != addonPublicBurst-addonKeepForPlay {
		t.Fatalf("background got %d lookups, want %d", n, addonPublicBurst-addonKeepForPlay)
	}
	if !addonMayAsk(host, false, now) {
		t.Fatal("Play is kept from asking")
	}
	// A minute and a bit later the allowance has grown by one: Play's again.
	if addonMayAsk(host, true, now.Add(90*time.Second)) {
		t.Fatal("background spent Play's share")
	}
	// Another add-on host isn't counted.
	for range 200 {
		if !addonMayAsk("addon.example", true, now) {
			t.Fatal("a host without a known limit was held back")
		}
	}
	// Once the add-on says its limit is used up, the background waits.
	addonLimitHit("addon.example", now)
	if addonMayAsk("addon.example", true, now.Add(time.Minute)) {
		t.Fatal("background asked straight after the limit")
	}
	if !addonMayAsk("addon.example", false, now.Add(2*time.Minute)) || !addonMayAsk("addon.example", true, now.Add(6*time.Minute)) {
		t.Fatal("still held back after the limit passed")
	}
}

func TestAddonLimitMessage(t *testing.T) {
	for _, st := range []stremio.Stream{
		{Name: "ElfHosted", Title: "Public rate-limit exceeded", URL: "https://elfhosted.com/stremio-addons/guide/rate-limits/"},
		{Name: "[RD]", Description: "Too many requests, try later"},
		{Name: "Comet", URL: "https://docs.elfhosted.com/stremio-addons/guide/public-addon-messages/"},
	} {
		if !addonLimitMessage(st) {
			t.Errorf("not seen as the limit message: %+v", st)
		}
	}
	if addonLimitMessage(stremio.Stream{Name: "[PM+] 1080p", Title: "Dune.2021.1080p", URL: "https://comet.elfhosted.com/playback/abc"}) {
		t.Error("a real stream was taken for the limit message")
	}
}

// The add-on answers only its "limit exceeded" entry: Play says so, plays
// nothing, keeps nothing, and doesn't ask again straight away.
func TestPlaySaysWhenTheAddonLimitIsUsedUp(t *testing.T) {
	resetAddonLimits()
	t.Cleanup(resetAddonLimits)
	s := newBareServer(t)
	s.TestSetTMDBBaseURL("key", fakeTMDBForWatch(t).URL) // movie 550 is tt0137523
	var asked atomic.Int32
	addon := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/cfg/manifest.json":
			_, _ = w.Write([]byte(`{"id":"comet","name":"Comet","version":"2","resources":["stream"],"types":["movie","series"]}`))
		case "/cfg/stream/movie/tt0137523.json":
			asked.Add(1)
			_, _ = w.Write([]byte(`{"streams":[{"name":"ElfHosted","title":"Public rate-limit exceeded","url":"https://elfhosted.com/stremio-addons/guide/rate-limits/"}]}`))
		default:
			http.NotFound(w, r)
		}
	}))
	t.Cleanup(addon.Close)
	playCache = playLists{}
	t.Cleanup(func() { playCache = playLists{} })
	add := httptest.NewRecorder()
	s.handleAddStreamAddon(add, httptest.NewRequest("POST", "/", strings.NewReader(`{"url":"`+addon.URL+`/cfg/manifest.json"}`)))
	if add.Code != http.StatusOK {
		t.Fatalf("add: %d %s", add.Code, add.Body)
	}
	play := func() *httptest.ResponseRecorder {
		r := httptest.NewRequest("GET", "/", nil)
		r.SetPathValue("tmdbId", "550")
		w := httptest.NewRecorder()
		s.handlePlayTMDBMovie(w, r)
		return w
	}
	w := play()
	if w.Code != http.StatusServiceUnavailable || !strings.Contains(w.Body.String(), "too many lookups") {
		t.Fatalf("play: %d %s", w.Code, w.Body)
	}
	if _, ok := playCache.get("movie:550"); ok {
		t.Fatal("the limit message was kept as the film's versions")
	}
	if w := play(); w.Code != http.StatusServiceUnavailable || asked.Load() != 1 {
		t.Fatalf("again: %d, the add-on asked %d times", w.Code, asked.Load())
	}
}

// A press of Play the device gives up on (it asked for another version, or
// closed the player) stops there: the versions left aren't opened, and
// nothing found while giving up is kept against them.
func TestGivenUpPlayCountsNoVersionAsFailed(t *testing.T) {
	resetAddonLimits()
	t.Cleanup(resetAddonLimits)
	linkChecks.Lock()
	linkChecks.m = map[string]linkVerdict{}
	linkChecks.Unlock()
	s := newBareServer(t)
	s.TestSetTMDBBaseURL("key", fakeTMDBForWatch(t).URL)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	var later atomic.Int32
	var addon *httptest.Server
	addon = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/cfg/manifest.json":
			_, _ = w.Write([]byte(`{"id":"comet","name":"Comet","version":"2","resources":["stream"],"types":["movie","series"]}`))
		case "/cfg/stream/movie/tt0137523.json":
			_, _ = w.Write([]byte(`{"streams":[
				{"name":"[PM+] 2160p","title":"Fight.Club.1999.2160p.BluRay","url":"` + addon.URL + `/file/1"},
				{"name":"[PM+] 1080p","title":"Fight.Club.1999.1080p.BluRay","url":"` + addon.URL + `/file/2"},
				{"name":"[PM+] 720p","title":"Fight.Club.1999.720p.BluRay","url":"` + addon.URL + `/file/3"}
			]}`))
		case "/file/1":
			// The phone gives up while the first version is opened.
			cancel()
			<-r.Context().Done()
		default:
			later.Add(1)
			w.Header().Set("Content-Type", "video/x-matroska")
			_, _ = w.Write(make([]byte, 8<<20))
		}
	}))
	t.Cleanup(addon.Close)
	playCache = playLists{}
	t.Cleanup(func() { playCache = playLists{} })
	oldClient := addonLinkClient
	addonLinkClient = func() *http.Client {
		return &http.Client{CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	}
	t.Cleanup(func() { addonLinkClient = oldClient })
	add := httptest.NewRecorder()
	s.handleAddStreamAddon(add, httptest.NewRequest("POST", "/", strings.NewReader(`{"url":"`+addon.URL+`/cfg/manifest.json"}`)))
	if add.Code != http.StatusOK {
		t.Fatalf("add: %d %s", add.Code, add.Body)
	}

	r := httptest.NewRequest("GET", "/", nil).WithContext(ctx)
	r.SetPathValue("tmdbId", "550")
	w := httptest.NewRecorder()
	s.handlePlayTMDBMovie(w, r)
	if w.Body.Len() != 0 {
		t.Fatalf("answered a device that's gone: %d %s", w.Code, w.Body)
	}
	if n := later.Load(); n != 0 {
		t.Fatalf("%d more versions opened after the device gave up", n)
	}
	if _, ok := keptLinkVerdict(addon.URL + "/file/1"); ok {
		t.Fatal("the version being opened was noted as failed")
	}

	// The next press plays the first version as usual.
	r = httptest.NewRequest("GET", "/", nil)
	r.SetPathValue("tmdbId", "550")
	w = httptest.NewRecorder()
	addon.Config.Handler = http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "video/x-matroska")
		_, _ = w.Write(make([]byte, 8<<20))
	})
	s.handlePlayTMDBMovie(w, r)
	var a playAnswer
	_ = json.Unmarshal(w.Body.Bytes(), &a)
	if w.Code != http.StatusOK || a.Option != 1 {
		t.Fatalf("next press: %d %s", w.Code, w.Body)
	}
}

// A lookup that gave up isn't kept as the link's verdict.
func TestCheckLinkKeepsNothingWhenGivenUp(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { <-r.Context().Done() }))
	t.Cleanup(srv.Close)
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if v := checkLink(ctx, srv.URL+"/x", 8); v.ok {
		t.Fatal("a given-up check passed")
	}
	if _, ok := keptLinkVerdict(srv.URL + "/x"); ok {
		t.Fatal("a given-up check was kept")
	}
}
