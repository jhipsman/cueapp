package api

import (
	"context"
	"testing"
	"time"

	"github.com/jhipsman/cueapp/internal/watch"
)

func TestComingLabel(t *testing.T) {
	now := time.Date(2026, 12, 21, 20, 0, 0, 0, time.UTC) // a Monday
	for day, want := range map[string]string{
		"":           "Coming soon",
		"2026-12-20": "",
		"2026-12-21": "",
		"2026-12-22": "Coming tomorrow",
		"2026-12-25": "Coming Friday",
		"2026-12-28": "Coming Dec 28",
		"2027-01-09": "Coming Jan 9",
		"2027-09-01": "Coming Sep 1, 2027",
	} {
		if got := comingLabel(day, now); got != want {
			t.Errorf("%q: %q, want %q", day, got, want)
		}
	}
}

// The hourly round: an episode is only "out" once it plays, one not out yet
// waits, and one with nothing to play for two weeks is given up on.
func TestEpisodeAlertRound(t *testing.T) {
	s := newBareServer(t)
	a, err := s.Auth.CreateAccount("mum", "a-long-password-1", "Mum", "", "", false)
	if err != nil {
		t.Fatal(err)
	}
	profiles, err := s.WatchRepo.Profiles(a.ID, "Mum")
	if err != nil {
		t.Fatal(err)
	}
	pid := profiles[0].ID
	now := time.Now()
	day := func(d int) string { return now.AddDate(0, 0, d).Format("2006-01-02") }
	add := func(tmdb, ep int, air string) {
		if err := s.WatchRepo.SetEpisodeAlert(watch.EpisodeAlert{ProfileID: pid, TMDBID: tmdb, Season: 2, Episode: ep, ShowTitle: "Show", EpisodeTitle: "Pilot", AirDate: air}, true); err != nil {
			t.Fatal(err)
		}
	}
	add(1, 1, day(3))   // not out yet
	add(1, 2, day(-1))  // aired, plays
	add(1, 3, day(-1))  // aired, nothing yet
	add(1, 4, day(-20)) // aired long ago, never found
	add(1, 5, "")       // no day announced

	asked := map[int]bool{}
	was := episodePlaysFn
	episodePlaysFn = func(_ *Server, _ context.Context, a watch.EpisodeAlert, _ string) (bool, bool) {
		asked[a.Episode] = true
		return a.Episode == 2, false
	}
	t.Cleanup(func() { episodePlaysFn = was })

	told := s.episodeAlertRound(context.Background(), now)
	if !told[pid] {
		t.Fatal("profile not told")
	}
	if !asked[2] || !asked[3] || asked[1] || asked[4] || asked[5] {
		t.Fatalf("looked for %v, want only the aired ones (2, 3)", asked)
	}
	cards := s.readyEpisodeCards(context.Background(), pid)
	if len(cards) != 1 || cards[0].Episode != 2 || !cards[0].OutNow || cards[0].EpisodeTitle != "Pilot" {
		t.Fatalf("out now = %+v", cards)
	}
	left, _ := s.WatchRepo.EpisodeAlerts(pid)
	if len(left) != 4 {
		t.Fatalf("%d alerts left, want 4 (the given-up one gone)", len(left))
	}
	if !s.WatchRepo.AlreadyTold(pid, "ready:ep:1:2:2") || !s.WatchRepo.AlreadyTold(pid, "ep-missing:1:2:4") {
		t.Fatal("alerts not queued")
	}
	// A second round doesn't look for the ready one again, nor tell twice.
	asked = map[int]bool{}
	if told := s.episodeAlertRound(context.Background(), now); told[pid] {
		t.Fatal("told twice")
	}
	if asked[2] {
		t.Fatal("ready episode looked for again")
	}
	// Watching it clears it.
	_ = s.WatchRepo.SetEpisodeAlert(watch.EpisodeAlert{ProfileID: pid, TMDBID: 1, Season: 2, Episode: 2}, false)
	if len(s.readyEpisodeCards(context.Background(), pid)) != 0 {
		t.Fatal("still on Out now after watching")
	}
	if got := s.WatchRepo.ShowEpisodeAlerts(pid, 1); !got[[2]int{2, 1}] || got[[2]int{2, 2}] {
		t.Fatalf("show alerts = %v", got)
	}
}
