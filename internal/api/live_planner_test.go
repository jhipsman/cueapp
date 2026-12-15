package api

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/jhipsman/cueapp/internal/auth"
	"github.com/jhipsman/cueapp/internal/watch"
)

func TestRecordingClashes(t *testing.T) {
	now := time.Date(2026, 12, 15, 18, 0, 0, 0, time.UTC)
	rec := func(id int64, title string, from, to int) watch.Recording {
		return watch.Recording{ID: id, Title: title, Status: watch.RecScheduled,
			Start: now.Add(time.Duration(from) * time.Minute), Stop: now.Add(time.Duration(to) * time.Minute)}
	}
	list := []watch.Recording{
		rec(1, "News", 60, 120),
		rec(2, "Match", 90, 210),
		rec(3, "Film", 240, 360), // after both: no clash
	}
	got := recordingClashes(list, 1, now)
	if len(got) != 2 || !strings.Contains(got[1], "Match") || !strings.Contains(got[2], "News") || got[3] != "" {
		t.Fatalf("one at a time: %v", got)
	}
	if got := recordingClashes(list, 2, now); len(got) != 0 {
		t.Fatalf("two at a time: %v", got)
	}
	// Padding counts: News ending at 120 with 2 minutes late, Film from 121.
	list = []watch.Recording{rec(1, "News", 60, 120), rec(4, "Film", 121, 180)}
	list[0].PadAfter = 120
	if got := recordingClashes(list, 1, now); len(got) != 2 {
		t.Fatalf("padding: %v", got)
	}
	// A finished one never clashes.
	list[0].Status = watch.RecDone
	if got := recordingClashes(list, 1, now); len(got) != 0 {
		t.Fatalf("done: %v", got)
	}
}

func TestRecordingPadding(t *testing.T) {
	n := func(v int) *int { return &v }
	if b, a, ok := recordingPadding(nil, nil); !ok || b != int(recordEarly/time.Second) || a != int(recordLate/time.Second) {
		t.Fatalf("defaults: %d %d %v", b, a, ok)
	}
	if b, a, ok := recordingPadding(n(5), n(30)); !ok || b != 300 || a != 1800 {
		t.Fatalf("5 and 30: %d %d %v", b, a, ok)
	}
	for _, bad := range [][2]*int{{n(-1), nil}, {n(31), nil}, {nil, n(121)}} {
		if _, _, ok := recordingPadding(bad[0], bad[1]); ok {
			t.Fatalf("allowed %v %v", *firstNonNil(bad[0], bad[1]), bad)
		}
	}
}

func firstNonNil(a, b *int) *int {
	if a != nil {
		return a
	}
	return b
}

func TestRecordingPlanner(t *testing.T) {
	if !canConvert() {
		t.Skip("no ffmpeg here")
	}
	s := newBareServer(t)
	s.cfg.ConfigDir = t.TempDir()
	prov := fakeIPTV(t)
	user := &auth.User{ID: 1, Username: "a"}
	if _, err := s.db.Exec(`INSERT INTO users (id, username, password_hash) VALUES (1, 'a', 'x')`); err != nil {
		t.Fatal(err)
	}
	call := func(method, body string, h http.HandlerFunc, pathValues ...string) *httptest.ResponseRecorder {
		t.Helper()
		r := httptest.NewRequest(method, "/", strings.NewReader(body)).WithContext(auth.WithUser(context.Background(), user))
		for i := 0; i+1 < len(pathValues); i += 2 {
			r.SetPathValue(pathValues[i], pathValues[i+1])
		}
		w := httptest.NewRecorder()
		h(w, r)
		return w
	}
	if w := call("PUT", `{"server":"`+prov.URL+`","username":"me","password":"pw"}`, s.handlePutIPTV); w.Code != http.StatusOK {
		t.Fatalf("save login: %d %s", w.Code, w.Body)
	}
	_ = call("GET", "", s.handleLiveChannels)
	deadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		if g, _ := s.liveGuide(); len(g["news24"]) > 0 {
			break
		}
		time.Sleep(50 * time.Millisecond)
	}

	type plannerAnswer struct {
		Recordings []recordingView `json:"recordings"`
		Repeats    []ruleView      `json:"repeats"`
	}
	planner := func() plannerAnswer {
		t.Helper()
		var p plannerAnswer
		w := call("GET", "", s.handleLivePlanner)
		if err := json.Unmarshal(w.Body.Bytes(), &p); err != nil || w.Code != http.StatusOK {
			t.Fatalf("planner: %d %s", w.Code, w.Body)
		}
		return p
	}

	// Every Weather (named in another case), 5 minutes early and 30 late.
	w := call("PUT", `{"kind":"show","title":"  weather ","channelId":"10","earlyMin":5,"lateMin":30}`, s.handlePutRecordingRule)
	var rule ruleView
	if err := json.Unmarshal(w.Body.Bytes(), &rule); err != nil || w.Code != http.StatusOK || rule.Coming != 1 || rule.Next == nil || !rule.AnyChannel {
		t.Fatalf("repeat: %d %s", w.Code, w.Body)
	}
	p := planner()
	if len(p.Recordings) != 1 || p.Recordings[0].Title != "Weather" || p.Recordings[0].RuleID != rule.ID ||
		p.Recordings[0].PadBefore != 300 || p.Recordings[0].PadAfter != 1800 || p.Recordings[0].Channel != "News 24" {
		t.Fatalf("scheduled: %+v", p.Recordings)
	}
	weather := p.Recordings[0].ID

	// Skipping the episode keeps it off when the repeat runs again.
	if w := call("DELETE", "", s.handleDeleteLiveRecording, "id", fmt.Sprint(weather)); w.Code != http.StatusNoContent {
		t.Fatalf("skip: %d %s", w.Code, w.Body)
	}
	s.applyRecordingRules(time.Now())
	p = planner()
	if len(p.Recordings) != 1 || p.Recordings[0].Status != watch.RecSkipped {
		t.Fatalf("skipped: %+v", p.Recordings)
	}
	var plain []recordingView
	_ = json.Unmarshal(call("GET", "", s.handleLiveRecordings).Body.Bytes(), &plain)
	if len(plain) != 0 {
		t.Fatalf("recordings list shows the skipped one: %+v", plain)
	}
	// Recording it by hand puts it back.
	ep := p.Recordings[0]
	body := fmt.Sprintf(`{"channelId":"10","title":"Weather","start":%q,"stop":%q}`, ep.Start.Format(time.RFC3339), ep.Stop.Format(time.RFC3339))
	if w := call("PUT", body, s.handleAddLiveRecording); w.Code != http.StatusOK {
		t.Fatalf("record again: %d %s", w.Code, w.Body)
	}
	if rec, _ := s.WatchRepo.Recording(weather); rec.Status != watch.RecScheduled {
		t.Fatalf("not back: %+v", rec)
	}

	// A time slot: News 24 in two hours, every day, an hour long. It
	// overlaps nothing; one at the same time as Weather clashes (the
	// provider doesn't say, so one at a time).
	later := time.Now().Add(2 * time.Hour).In(time.Local)
	slot := fmt.Sprintf(`{"kind":"slot","channelId":"10","days":127,"time":"%02d:%02d","minutes":60}`, later.Hour(), later.Minute())
	w = call("PUT", slot, s.handlePutRecordingRule)
	if err := json.Unmarshal(w.Body.Bytes(), &rule); err != nil || w.Code != http.StatusOK || rule.Coming < 1 {
		t.Fatalf("slot: %d %s", w.Code, w.Body)
	}
	slotID := rule.ID
	clash := time.Now().Add(40 * time.Minute)
	body = fmt.Sprintf(`{"channelId":"11","title":"Other","start":%q,"stop":%q}`, clash.Format(time.RFC3339), clash.Add(20*time.Minute).Format(time.RFC3339))
	var added recordingView
	w = call("PUT", body, s.handleAddLiveRecording)
	if err := json.Unmarshal(w.Body.Bytes(), &added); err != nil || !strings.Contains(added.Clash, "Weather") {
		t.Fatalf("clash warning: %d %s", w.Code, w.Body)
	}

	// Bad repeats say why.
	for _, bad := range []string{`{"kind":"show"}`, `{"kind":"slot","channelId":"10","days":127,"time":"25:00","minutes":60}`,
		`{"kind":"slot","channelId":"10","days":0,"time":"20:00","minutes":60}`, `{"kind":"slot","channelId":"nope","days":1,"time":"20:00","minutes":60}`,
		`{"kind":"show","title":"x","lateMin":500}`, `{"kind":"weekly"}`} {
		if w := call("PUT", bad, s.handlePutRecordingRule); w.Code != http.StatusBadRequest {
			t.Errorf("%s: %d %s", bad, w.Code, w.Body)
		}
	}

	// Stopping the slot takes off what it scheduled.
	if w := call("DELETE", "", s.handleDeleteRecordingRule, "id", fmt.Sprint(slotID)); w.Code != http.StatusNoContent {
		t.Fatalf("stop: %d %s", w.Code, w.Body)
	}
	for _, rec := range planner().Recordings {
		if rec.RuleID == slotID {
			t.Fatalf("slot's recording stayed: %+v", rec)
		}
	}
	if p := planner(); len(p.Repeats) != 1 {
		t.Fatalf("repeats: %+v", p.Repeats)
	}
}
