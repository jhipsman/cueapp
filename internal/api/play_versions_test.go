package api

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/jhipsman/cueapp/internal/indexers"
	"github.com/jhipsman/cueapp/internal/library"
	"github.com/jhipsman/cueapp/internal/settings"
	"github.com/jhipsman/cueapp/internal/watch"
)

func TestVersionListAndPickedVersionPlays(t *testing.T) {
	s := newBareServer(t)
	s.premiumizeBase = fakePremiumizeCache(t).URL
	if err := s.Settings.Set(settings.KeyPremiumizeAPIKey, "k", true); err != nil {
		t.Fatal(err)
	}
	if _, err := s.IndexerRepo.Create(indexers.Instance{Name: "T", BaseURL: fakeTorznab(t).URL, APIKey: "x", Protocol: indexers.ProtocolTorrent, Enabled: true}, nil); err != nil {
		t.Fatal(err)
	}
	if _, err := s.MovieRepo.Add(library.Movie{TMDBID: 1, Title: "Some Movie", Year: 2020, Status: library.StatusMissing}); err != nil {
		t.Fatal(err)
	}
	playCache = playLists{}
	t.Cleanup(func() { playCache = playLists{} })
	// Both cached releases, as a search would have kept them.
	playCache.put("movie:1", playEntry{candidates: []playCandidate{
		{Release: "Some.Movie.2020.1080p.BluRay.x264-GRP", Hash: hash1080, Size: 10 * gigabytes},
		{Release: "Some.Movie.2020.720p.WEB.x264-GRP", Hash: hash720, Size: 4 * gigabytes},
	}})

	r := httptest.NewRequest(http.MethodGet, "/api/play/versions/movie/1", nil)
	r.SetPathValue("tmdbId", "1")
	w := httptest.NewRecorder()
	s.handleVersionsMovie(w, r)
	if w.Code != http.StatusOK {
		t.Fatalf("versions: %d %s", w.Code, w.Body)
	}
	var list versionList
	if err := json.Unmarshal(w.Body.Bytes(), &list); err != nil {
		t.Fatal(err)
	}
	if len(list.Versions) != 2 {
		t.Fatalf("versions = %+v: want the two cached ones", list.Versions)
	}
	for i, v := range list.Versions {
		if v.Option != i+1 || v.ID == "" || v.Source != "Cue" || v.Resolution == "" {
			t.Fatalf("version %d = %+v", i, v)
		}
	}

	play := func(query string) playAnswer {
		r := httptest.NewRequest(http.MethodGet, "/api/play/tmdb/movie/1"+query, nil)
		r.SetPathValue("tmdbId", "1")
		w := httptest.NewRecorder()
		s.handlePlayTMDBMovie(w, r)
		if w.Code != http.StatusOK {
			t.Fatalf("play %s: %d %s", query, w.Code, w.Body)
		}
		var a playAnswer
		_ = json.Unmarshal(w.Body.Bytes(), &a)
		return a
	}
	if a := play(""); a.Release != list.Versions[0].Release {
		t.Fatalf("Play by itself played %q, the list's first is %q", a.Release, list.Versions[0].Release)
	}
	second := list.Versions[1]
	if a := play(fmt.Sprintf("?pick=%s&option=%d", second.ID, second.Option)); a.Release != second.Release || a.Option != 2 {
		t.Fatalf("picked %q, played %q (option %d)", second.Release, a.Release, a.Option)
	}
	// A list searched again in another order still plays the one picked.
	if a := play("?pick=" + second.ID); a.Release != second.Release {
		t.Fatalf("picked %q by id only, played %q", second.Release, a.Release)
	}
}

func TestDescribeVersion(t *testing.T) {
	cases := []struct {
		name                   string
		res, hdr, audio, video string
		kind                   string
	}{
		{"Movie.2023.2160p.WEB-DL.DDP5.1.Atmos.DV.HDR.H.265-GRP", "4K", "Dolby Vision", "DD+ Atmos 5.1", "HEVC", "WEB-DL"},
		{"Movie.2023.2160p.UHD.BluRay.REMUX.HDR10.TrueHD.7.1.Atmos-GRP", "4K", "HDR", "TrueHD Atmos 7.1", "", "Remux"},
		{"Movie 2023 1080p BluRay x264 DTS-HD MA 5.1-GRP", "1080p", "", "DTS-HD MA 5.1", "H.264", "BluRay"},
		{"Movie.2023.1080p.WEB.h264.AAC2.0-GRP", "1080p", "", "AAC 2.0", "H.264", "WEB"},
		{"Movie.2023.2160p.WEB-DL.HDR10+.DDP5.1.HEVC-GRP", "4K", "HDR10+", "DD+ 5.1", "HEVC", "WEB-DL"},
	}
	for _, c := range cases {
		v := describeVersion(playCandidate{Release: c.name}, 1)
		if v.Resolution != c.res || v.HDR != c.hdr || v.Audio != c.audio || v.Video != c.video || v.Kind != c.kind {
			t.Errorf("%s: got %q %q %q %q %q", c.name, v.Resolution, v.HDR, v.Audio, v.Video, v.Kind)
		}
	}
}

func TestPickVersionSettingKeptByOlderApps(t *testing.T) {
	if got := (watch.StreamPrefs{}).Clean().PickVersion; got != "auto" {
		t.Fatalf("default = %q", got)
	}
	if got := (watch.StreamPrefs{PickVersion: "list"}).Clean().PickVersion; got != "list" {
		t.Fatalf("list = %q", got)
	}
}
