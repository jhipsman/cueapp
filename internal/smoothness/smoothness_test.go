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
	must(s.Record(Report{App: "home", Version: "2.1.9 (351)", Device: stick, Screens: []Screen{
		{Screen: "home", Frames: 1000, Janky: 100, P50ms: 10, P90ms: 30, P99ms: 80},
		{Screen: "title", Frames: 200, Janky: 60, P50ms: 14, P90ms: 50, P99ms: 120},
		{Screen: "bad", Frames: 5, Janky: 9}, // more janky than frames: left out
		{Screen: "", Frames: 10},             // no name: left out
	}}))
	now = now.Add(time.Hour)
	must(s.Record(Report{App: "home", Version: "2.1.9 (351)", Device: stick, Screens: []Screen{
		{Screen: "home", Frames: 3000, Janky: 900, P50ms: 22, P90ms: 50, P99ms: 100},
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
	if home.Frames != 4000 || home.JankyPct != 25 || home.P50ms != 19 || home.P90ms != 45 || home.P99ms != 95 {
		t.Fatalf("home = %+v; want 4000 frames, 25%%, p50 19, p90 45, p99 95", home)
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

func TestSeparateModelsAppsAndBuilds(t *testing.T) {
	s := open(t)
	start := time.Date(2026, 12, 11, 12, 0, 0, 0, time.UTC)
	now := start
	s.SetClock(func() time.Time { return now })
	const tcl = "TCL · Android 12"
	record := func(device, app, version string, late int) {
		t.Helper()
		err := s.Record(Report{Device: device, App: app, Version: version, Screens: []Screen{
			{Screen: "home", Frames: 100, Janky: late},
		}})
		if err != nil {
			t.Fatal(err)
		}
	}
	record(tcl, "tv", "421", 50)
	now = start.Add(time.Hour)
	record(tcl, "tv", "422", 10)
	record(tcl, "home", "422", 30)
	record("Amazon · Android 9", "tv", "422", 20)

	got, err := s.Since(start)
	if err != nil {
		t.Fatal(err)
	}
	want := []struct {
		model, app, version string
		at                  time.Time
		late                float64
	}{
		{"Amazon · Android 9", "tv", "422", now, 20},
		{tcl, "home", "422", now, 30},
		{tcl, "tv", "422", now, 10},
		{tcl, "tv", "421", start, 50},
	}
	if len(got) != len(want) {
		t.Fatalf("want %d groups, got %+v", len(want), got)
	}
	for i, w := range want {
		d := got[i]
		if d.Device != w.model || d.App != w.app || d.Version != w.version || !d.LastAt.Equal(w.at) ||
			len(d.Screens) != 1 || d.Screens[0].Frames != 100 || d.Screens[0].JankyPct != w.late {
			t.Errorf("group %d = %+v, want %+v", i, d, w)
		}
	}
}
