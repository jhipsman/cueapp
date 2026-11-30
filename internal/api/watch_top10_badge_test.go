package api

import "testing"

// A title in a Top 10 today is marked on Home's rows and as the featured
// title, so every app shows its TOP 10 badge; the others aren't.
func TestMarkTop10(t *testing.T) {
	rows := []watchRow{{Key: "trending", Items: []watchCard{{Kind: "movie", TMDBID: 1}, {Kind: "tv", TMDBID: 1}, {Kind: "tv", TMDBID: 2}}}}
	hero := &watchCard{Kind: "tv", TMDBID: 2}
	top := []topList{{Key: "netflix", Items: []watchCard{{Kind: "movie", TMDBID: 1}}, Shows: []watchCard{{Kind: "tv", TMDBID: 2}}}}
	markTop10(rows, hero, top)
	got := []bool{rows[0].Items[0].Top10, rows[0].Items[1].Top10, rows[0].Items[2].Top10, hero.Top10}
	want := []bool{true, false, true, true}
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("marks %v, want %v", got, want)
		}
	}
	if top[0].Items[0].Top10 {
		t.Fatal("the Top 10 list itself is marked")
	}
}
