package api

import (
	"context"
	"testing"
	"time"

	"github.com/jhipsman/cueapp/internal/watch"
)

func TestCollectionsRepoAndRows(t *testing.T) {
	s := newBareServer(t)
	a, err := s.Auth.CreateAccount("mum", "a-long-password-1", "Mum", "", "", false)
	if err != nil {
		t.Fatal(err)
	}
	profiles, err := s.WatchRepo.Profiles(a.ID, "Mum")
	if err != nil {
		t.Fatal(err)
	}
	prof := profiles[0]
	pid := prof.ID
	xmas, err := s.WatchRepo.CreateCollection(pid, "Christmas films", nil)
	if err != nil {
		t.Fatal(err)
	}
	add := func(id int, title string) {
		if err := s.WatchRepo.SetCollectionTitle(pid, xmas.ID, watch.ListItem{Kind: watch.KindMovie, TMDBID: id, Title: title, PosterPath: "/p.jpg"}, true); err != nil {
			t.Fatal(err)
		}
		time.Sleep(2 * time.Millisecond)
	}
	add(1, "Elf")
	add(2, "Home Alone")
	add(2, "Home Alone") // twice is once
	// A saved view takes no titles.
	view, err := s.WatchRepo.CreateCollection(pid, "", &watch.CollectionView{Kind: watch.KindMovie, Genre: 35, Sort: "newest"})
	if err != nil {
		t.Fatal(err)
	}
	if err := s.WatchRepo.SetCollectionTitle(pid, view.ID, watch.ListItem{Kind: watch.KindMovie, TMDBID: 3}, true); err == nil {
		t.Fatal("a saved view took a title")
	}
	// Another profile can't touch it.
	if err := s.WatchRepo.SetCollectionTitle(pid+99, xmas.ID, watch.ListItem{Kind: watch.KindMovie, TMDBID: 4}, true); err == nil {
		t.Fatal("another profile changed it")
	}

	got, err := s.WatchRepo.Collection(pid, xmas.ID)
	if err != nil || got.Count != 2 || !got.OnHome || got.Pinned {
		t.Fatalf("collection = %+v, %v", got, err)
	}
	if has := s.WatchRepo.CollectionsWith(pid, watch.KindMovie, 1); !has[xmas.ID] || len(has) != 1 {
		t.Fatalf("with = %v", has)
	}

	// Pinned comes first on Home; off Home is left out.
	pin, off := true, false
	if err := s.WatchRepo.UpdateCollection(pid, xmas.ID, watch.CollectionChange{Pinned: &pin}); err != nil {
		t.Fatal(err)
	}
	if err := s.WatchRepo.UpdateCollection(pid, view.ID, watch.CollectionChange{OnHome: &off}); err != nil {
		t.Fatal(err)
	}
	pinned, rest := s.collectionRows(context.Background(), prof)
	if len(pinned) != 1 || len(rest) != 0 || pinned[0].Title != "Christmas films" {
		t.Fatalf("rows = %+v / %+v", pinned, rest)
	}
	if items := pinned[0].Items; len(items) != 2 || items[0].Title != "Home Alone" {
		t.Fatalf("items = %+v, want newest first", items)
	}
	list, _ := s.WatchRepo.Collections(pid)
	if len(list) != 2 || list[0].ID != xmas.ID || len(list[0].Posters) != 2 {
		t.Fatalf("list = %+v", list)
	}

	if err := s.WatchRepo.DeleteCollection(pid, xmas.ID); err != nil {
		t.Fatal(err)
	}
	if left, _ := s.WatchRepo.CollectionTitles(xmas.ID, 0); len(left) != 0 {
		t.Fatal("titles left behind")
	}
}

func TestViewName(t *testing.T) {
	for v, want := range map[watch.CollectionView]string{
		{Kind: "movie", Genre: 35, Sort: "newest"}:               "Comedy films, newest",
		{Kind: "tv", Genre: 0, Sort: "rating"}:                   "Shows, best rated",
		{Kind: "movie", Genre: 99, Sort: "popular", Short: true}: "Documentary films, under 90 min",
	} {
		if got := viewName(v); got != want {
			t.Errorf("%+v: %q, want %q", v, got, want)
		}
	}
}

// Stopped a film halfway about a day ago: reminded once, in the day, and
// it leads Continue watching tagged with what's left.
func TestFinishRound(t *testing.T) {
	s := newBareServer(t)
	a, err := s.Auth.CreateAccount("mum", "a-long-password-1", "Mum", "", "", false)
	if err != nil {
		t.Fatal(err)
	}
	profiles, _ := s.WatchRepo.Profiles(a.ID, "Mum")
	pid := profiles[0].ID
	now := time.Date(2026, 12, 21, 15, 0, 0, 0, time.Local)
	save := func(id int, pos, dur float64, ago time.Duration) watch.Progress {
		p := watch.Progress{Kind: watch.KindMovie, TMDBID: id, Title: "Film", Position: pos, Duration: dur, UpdatedAt: now.Add(-ago).Truncate(time.Second)}
		if err := s.WatchRepo.SaveProgress(pid, p); err != nil {
			t.Fatal(err)
		}
		return p
	}
	half := save(1, 3000, 6000, 26*time.Hour) // halfway, yesterday: told
	save(2, 600, 6000, 26*time.Hour)          // a peek: not
	save(3, 5800, 6000, 26*time.Hour)         // finished: not
	save(4, 3000, 6000, 2*time.Hour)          // too soon: not
	save(5, 3000, 6000, 5*24*time.Hour)       // too long ago: not

	if told := s.finishRound(now.Add(-12 * time.Hour)); len(told) != 0 {
		t.Fatal("told at night")
	}
	if told := s.finishRound(now); !told[pid] {
		t.Fatal("not told")
	}
	if !s.WatchRepo.AlreadyTold(pid, finishKey(half)) {
		t.Fatal("no alert for the halfway film")
	}
	if told := s.finishRound(now); told[pid] {
		t.Fatal("told twice")
	}
	recent, _ := s.WatchRepo.Recent(pid, 20)
	row := watchRow{Items: []watchCard{{Kind: "movie", TMDBID: 4}, {Kind: "movie", TMDBID: 1}}}
	row = s.nudgeContinue(pid, recent, row)
	if row.Items[0].TMDBID != 1 || row.Items[0].FinishNudge != "50 min left" || row.Items[1].FinishNudge != "" {
		t.Fatalf("continue = %+v", row.Items)
	}
}
