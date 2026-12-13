package smoothness

import (
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/jhipsman/cueapp/internal/store"
)

func open(t *testing.T) *Store {
	t.Helper()
	db, err := store.Open(filepath.Join(t.TempDir(), "test.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	return Open(db)
}

// Reports add up per device and screen, roughest screen first; nonsense is
// left out; reports older than a month go.
func TestReportsAddUpPerScreen(t *testing.T) {
	s := open(t)
	now := time.Date(2026, 12, 11, 12, 0, 0, 0, time.UTC)
	s.SetClock(func() time.Time { return now })
	stick := "Amazon AFTKA · Android 9"
	must := func(err error) {
		t.Helper()
		if err != nil {
			t.Fatal(err)
		}
	}
	must(s.Record(Report{App: "home", Version: "2.1.9 (350)", Device: stick, Screens: []Screen{
		{Screen: "home", Frames: 1000, Janky: 100, P50ms: 10, P90ms: 30, P99ms: 80},
		{Screen: "title", Frames: 200, Janky: 60, P50ms: 14, P90ms: 50, P99ms: 120},
		{Screen: "bad", Frames: 5, Janky: 9}, // more janky than frames: left out
		{Screen: "", Frames: 10},             // no name: left out
	}}))
	now = now.Add(time.Hour)
	must(s.Record(Report{App: "home", Version: "2.1.9 (351)", Device: stick, Screens: []Screen{
		{Screen: "home", Frames: 1000, Janky: 300, P50ms: 20, P90ms: 50, P99ms: 100},
	}}))

	devs, err := s.Since(now.Add(-7 * 24 * time.Hour))
	must(err)
	if len(devs) != 1 || devs[0].Device != stick || devs[0].Version != "2.1.9 (351)" || len(devs[0].Screens) != 2 {
		t.Fatalf("devices = %+v", devs)
	}
	title, home := devs[0].Screens[0], devs[0].Screens[1]
	if title.Screen != "title" || title.JankyPct != 30 {
		t.Fatalf("roughest first: got %+v", devs[0].Screens)
	}
	if home.Frames != 2000 || home.JankyPct != 20 || home.P50ms != 15 || home.P90ms != 40 || home.P99ms != 90 {
		t.Fatalf("home = %+v; want 2000 frames, 20%%, p50 15, p90 40, p99 90", home)
	}
	if txt := Text(devs, 7, "2.1.9"); !strings.Contains(txt, "title") || !strings.Contains(txt, "30.0% janky") {
		t.Fatalf("text:\n%s", txt)
	}

	// A month on, the old reports are dropped by the next one.
	now = now.Add(31 * 24 * time.Hour)
	must(s.Record(Report{App: "home", Device: stick, Screens: []Screen{{Screen: "search", Frames: 10}}}))
	devs, err = s.Since(time.Time{})
	must(err)
	if len(devs) != 1 || len(devs[0].Screens) != 1 || devs[0].Screens[0].Screen != "search" {
		t.Fatalf("after a month = %+v", devs)
	}
}
