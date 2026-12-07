package api

import (
	"testing"
	"time"

	"github.com/jhipsman/cueapp/internal/watch"
)

// New episodes leaves out a show taken off Continue Watching (until it's
// watched again) and a show given a thumbs down, as Continue Watching does.
func TestNewEpisodeShowsLeavesOutHiddenAndThumbsDown(t *testing.T) {
	now := time.Date(2026, 12, 7, 12, 0, 0, 0, time.UTC)
	hiddenAt := now.Add(-48 * time.Hour)
	recent := []watch.Progress{
		{Kind: watch.KindTV, TMDBID: 1, Title: "Marshals", UpdatedAt: now.Add(-72 * time.Hour)},     // hidden after watching
		{Kind: watch.KindTV, TMDBID: 2, Title: "Watched again", UpdatedAt: now.Add(-1 * time.Hour)}, // hidden, then watched
		{Kind: watch.KindTV, TMDBID: 3, Title: "Thumbs down", UpdatedAt: now.Add(-1 * time.Hour)},
		{Kind: watch.KindTV, TMDBID: 4, Title: "Plain", UpdatedAt: now.Add(-1 * time.Hour)},
		{Kind: watch.KindTV, TMDBID: 5, Title: "Long ago", UpdatedAt: now.Add(-200 * 24 * time.Hour)},
		{Kind: watch.KindMovie, TMDBID: 6, Title: "A film", UpdatedAt: now},
	}
	list := []watch.ListItem{
		{Kind: watch.KindTV, TMDBID: 1, Title: "Marshals"}, // on My List too: still hidden
		{Kind: watch.KindTV, TMDBID: 7, Title: "Listed"},
	}
	marks := watch.Marks{
		watch.Key(watch.KindTV, 1): {watch.MarkHidden: hiddenAt},
		watch.Key(watch.KindTV, 2): {watch.MarkHidden: hiddenAt},
		watch.Key(watch.KindTV, 3): {watch.MarkDown: hiddenAt},
	}
	cont := []watchCard{{Kind: watch.KindTV, TMDBID: 4}} // already on Continue Watching

	var got []string
	for _, sh := range newEpisodeShows(recent, list, marks, cont, now) {
		got = append(got, sh.title)
	}
	want := []string{"Watched again", "Listed"}
	if len(got) != len(want) {
		t.Fatalf("got %v, want %v", got, want)
	}
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("got %v, want %v", got, want)
		}
	}
}
