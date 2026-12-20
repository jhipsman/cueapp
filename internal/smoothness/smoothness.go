// Package smoothness keeps how smoothly the TV apps draw, as they report it
// from the household's own TVs: per screen, frames drawn, how many were late
// and how long frames took. Settings > System > Problems shows the last week,
// so the screens that stutter on real hardware can be found and fixed (the
// nightly runs only have an emulator that draws in software).
package smoothness

import (
	"cmp"
	"database/sql"
	"fmt"
	"sort"
	"strings"
	"time"
	"unicode/utf8"
)

const (
	timeFormat = "2006-01-02T15:04:05Z"
	// keepFor is how long reports are kept.
	keepFor = 30 * 24 * time.Hour
	// maxScreens caps the screens in one report.
	maxScreens = 40
)

// Screen is one screen's frames in a report.
type Screen struct {
	Screen string `json:"screen"`
	Frames int    `json:"frames"`
	Janky  int    `json:"janky"`
	P50ms  int    `json:"p50ms"`
	P90ms  int    `json:"p90ms"`
	P99ms  int    `json:"p99ms"`
}

// Report is what a TV app sends.
type Report struct {
	App     string   `json:"app"`
	Version string   `json:"version"`
	Device  string   `json:"device"`
	Screens []Screen `json:"screens"`
}

// Row is one screen on one device over the period asked for.
type Row struct {
	Screen   string  `json:"screen"`
	Frames   int     `json:"frames"`
	JankyPct float64 `json:"jankyPct"`
	P50ms    int     `json:"p50ms"` // frame-weighted averages of the reports'
	P90ms    int     `json:"p90ms"`
	P99ms    int     `json:"p99ms"`
}

// Device holds screens for one TV model, app and build, roughest first.
type Device struct {
	Device  string    `json:"device"`
	App     string    `json:"app"`
	Version string    `json:"version"`
	LastAt  time.Time `json:"lastAt"`
	Screens []Row     `json:"screens"`
}

// Store is the kept reports.
type Store struct {
	db  *sql.DB
	now func() time.Time
}

// Open returns the store in db, which must have the tv_frames table.
func Open(db *sql.DB) *Store { return &Store{db: db, now: time.Now} }

// SetClock replaces the clock (tests).
func (s *Store) SetClock(now func() time.Time) { s.now = now }

func clip(v string, n int) string {
	v = strings.TrimSpace(v)
	for len(v) > n {
		_, size := utf8.DecodeLastRuneInString(v)
		v = v[:len(v)-size]
	}
	return v
}

// Record keeps a report; screens with no frames, or numbers out of range,
// are left out. Reports older than a month are dropped.
func (s *Store) Record(r Report) error {
	at := s.now().UTC()
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback() //nolint:errcheck // no-op after commit
	n := 0
	for _, sc := range r.Screens {
		if n >= maxScreens {
			break
		}
		name := clip(sc.Screen, 40)
		if name == "" || sc.Frames <= 0 || sc.Frames > 10_000_000 || sc.Janky < 0 || sc.Janky > sc.Frames {
			continue
		}
		ms := func(v int) int { return min(max(v, 0), 60_000) }
		if _, err := tx.Exec(`INSERT INTO tv_frames (app, version, device, screen, frames, janky, p50_ms, p90_ms, p99_ms, at)
			VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
			clip(r.App, 20), clip(r.Version, 40), clip(r.Device, 120), name, sc.Frames, sc.Janky,
			ms(sc.P50ms), ms(sc.P90ms), ms(sc.P99ms), at.Format(timeFormat)); err != nil {
			return fmt.Errorf("keep frames: %w", err)
		}
		n++
	}
	if _, err := tx.Exec(`DELETE FROM tv_frames WHERE at < ?`, at.Add(-keepFor).Format(timeFormat)); err != nil {
		return err
	}
	return tx.Commit()
}

// Since keeps different apps and builds separate even on the same TV model.
// Most recent groups come first, each with its roughest screen first.
func (s *Store) Since(t time.Time) ([]Device, error) {
	rows, err := s.db.Query(`SELECT app, version, device, screen, frames, janky, p50_ms, p90_ms, p99_ms, at
		FROM tv_frames WHERE at >= ?`, t.UTC().Format(timeFormat))
	if err != nil {
		return nil, fmt.Errorf("read frames: %w", err)
	}
	defer rows.Close()
	type acc struct {
		frames, janky    int
		p50w, p90w, p99w int64 // frame-weighted sums
	}
	type group struct{ device, app, version string }
	devs := map[group]*Device{}
	accs := map[group]map[string]*acc{}
	for rows.Next() {
		var app, version, device, screen, at string
		var frames, janky, p50, p90, p99 int
		if err := rows.Scan(&app, &version, &device, &screen, &frames, &janky, &p50, &p90, &p99, &at); err != nil {
			return nil, err
		}
		key := group{device, app, version}
		d := devs[key]
		if d == nil {
			d = &Device{Device: device, App: app, Version: version}
			devs[key] = d
			accs[key] = map[string]*acc{}
		}
		if when, err := time.Parse(timeFormat, at); err == nil && when.After(d.LastAt) {
			d.LastAt = when
		}
		a := accs[key][screen]
		if a == nil {
			a = &acc{}
			accs[key][screen] = a
		}
		a.frames += frames
		a.janky += janky
		a.p50w += int64(p50) * int64(frames)
		a.p90w += int64(p90) * int64(frames)
		a.p99w += int64(p99) * int64(frames)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	out := make([]Device, 0, len(devs))
	for key, d := range devs {
		for screen, a := range accs[key] {
			f := int64(max(a.frames, 1))
			d.Screens = append(d.Screens, Row{
				Screen: screen, Frames: a.frames,
				JankyPct: float64(int(1000*float64(a.janky)/float64(f))) / 10,
				P50ms:    int(a.p50w / f), P90ms: int(a.p90w / f), P99ms: int(a.p99w / f),
			})
		}
		sort.Slice(d.Screens, func(i, j int) bool {
			if d.Screens[i].JankyPct != d.Screens[j].JankyPct {
				return d.Screens[i].JankyPct > d.Screens[j].JankyPct
			}
			return d.Screens[i].Screen < d.Screens[j].Screen
		})
		out = append(out, *d)
	}
	sort.Slice(out, func(i, j int) bool {
		a, b := &out[i], &out[j]
		return cmp.Or(b.LastAt.Compare(a.LastAt), cmp.Compare(a.Device, b.Device),
			cmp.Compare(a.App, b.App), cmp.Compare(a.Version, b.Version)) < 0
	})
	return out, nil
}

// Text is the report as plain text, to paste to Claude (or anyone) when
// asking which screens to make smoother.
func Text(devs []Device, days int, serverVersion string) string {
	var b strings.Builder
	fmt.Fprintf(&b, "Cue TV smoothness, last %d days (server %s).\n", days, serverVersion)
	b.WriteString("Grouped by TV model, app and build. Janky frames are frames Android marked late.\n")
	b.WriteString("Frame times in ms are frame-weighted averages of each report's p50, p90 and p99 estimates.\n")
	if len(devs) == 0 {
		b.WriteString("\nNo reports yet.\n")
	}
	for _, d := range devs {
		fmt.Fprintf(&b, "\n%s — Cue %s %s, last report %s\n", d.Device, d.App, d.Version, d.LastAt.Format("2 Jan 15:04"))
		for _, r := range d.Screens {
			fmt.Fprintf(&b, "  %-22s %7d frames  %5.1f%% janky  p50 %d  p90 %d  p99 %d\n", r.Screen, r.Frames, r.JankyPct, r.P50ms, r.P90ms, r.P99ms)
		}
	}
	return b.String()
}
