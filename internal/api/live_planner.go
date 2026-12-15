package api

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"net/url"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"

	"github.com/jhipsman/cueapp/internal/iptv"
	"github.com/jhipsman/cueapp/internal/watch"
)

// The recordings Planner: everything coming up in one place (recordings,
// reminders and repeats), with a warning where more recordings overlap than
// the provider plays at once.
//
// Repeats record a show every time it airs (found by its name, on any
// channel unless pinned to one, so a show that moves isn't lost), or a
// channel's time slot on the days picked. They're applied every few
// minutes over the next day and a half of guide. Taking one episode off
// skips it; stopping a repeat takes off what it scheduled that hasn't
// started.

const (
	rulesEvery  = 5 * time.Minute // how often the repeats are applied
	ruleAhead   = 36 * time.Hour  // how far ahead they schedule
	maxPadLate  = 120             // minutes a recording may run on
	maxPadEarly = 30              // minutes it may start early
)

// recordingPadding is the padding in seconds for minutes asked (nil: the
// defaults), and whether it's allowed.
func recordingPadding(early, late *int) (before, after int, ok bool) {
	before, after = int(recordEarly/time.Second), int(recordLate/time.Second)
	if early != nil {
		if *early < 0 || *early > maxPadEarly {
			return 0, 0, false
		}
		before = *early * 60
	}
	if late != nil {
		if *late < 0 || *late > maxPadLate {
			return 0, 0, false
		}
		after = *late * 60
	}
	return before, after, true
}

// connectionsAllowed is how many channels the provider plays at once (1
// when it doesn't say).
func (s *Server) connectionsAllowed() int {
	s.live.mu.Lock()
	n := s.live.status.MaxConnections
	s.live.mu.Unlock()
	return max(n, 1)
}

// recordingClashes finds the recordings to come that overlap more others
// than allowed at once, with what to say for each.
func recordingClashes(list []watch.Recording, allowed int, now time.Time) map[int64]string {
	var live []watch.Recording
	for _, rec := range list {
		if (rec.Status == watch.RecScheduled || rec.Status == watch.RecRecording) && rec.Until().After(now) {
			live = append(live, rec)
		}
	}
	out := map[int64]string{}
	for _, a := range live {
		// The recordings running at some moment of a's, counted at each start
		// inside it (the most at once is reached at one of them).
		points := []time.Time{a.From()}
		for _, b := range live {
			if b.From().After(a.From()) && b.From().Before(a.Until()) {
				points = append(points, b.From())
			}
		}
		var worst []watch.Recording
		for _, t := range points {
			var on []watch.Recording
			for _, b := range live {
				if b.ID != a.ID && !b.From().After(t) && b.Until().After(t) {
					on = append(on, b)
				}
			}
			if len(on)+1 > allowed && len(on) > len(worst) {
				worst = on
			}
		}
		if len(worst) == 0 {
			continue
		}
		names := make([]string, 0, len(worst))
		for _, b := range worst {
			names = append(names, b.Title)
		}
		plays := "1 channel"
		if allowed > 1 {
			plays = fmt.Sprintf("%d channels", allowed)
		}
		out[a.ID] = fmt.Sprintf("Overlaps %s, and your provider plays %s at a time, so not all of them will record.", joinNames(names), plays)
	}
	return out
}

func joinNames(n []string) string {
	switch len(n) {
	case 0:
		return ""
	case 1:
		return n[0]
	}
	return strings.Join(n[:len(n)-1], ", ") + " and " + n[len(n)-1]
}

// recordingViews is recordings with their channel's logo and any clash.
func (s *Server) recordingViews(list []watch.Recording) []recordingView {
	s.live.mu.Lock()
	byID := s.live.byID
	s.live.mu.Unlock()
	all, err := s.WatchRepo.Recordings()
	if err != nil {
		all = list
	}
	clashes := recordingClashes(all, s.connectionsAllowed(), time.Now())
	out := make([]recordingView, 0, len(list))
	for _, rec := range list {
		v := recordingView{Recording: rec, Clash: clashes[rec.ID]}
		if ch, ok := byID[rec.StreamID]; ok && ch.Logo != "" {
			v.Logo = "/api/live/logo/" + url.PathEscape(ch.ID)
		}
		out = append(out, v)
	}
	return out
}

// withClash is one recording as recordingViews shows it.
func (s *Server) withClash(rec watch.Recording) recordingView {
	return s.recordingViews([]watch.Recording{rec})[0]
}

// ---- Applying the repeats

func sameShowTitle(a, b string) bool {
	return strings.EqualFold(strings.Join(strings.Fields(a), " "), strings.Join(strings.Fields(b), " "))
}

// applyRecordingRules schedules what every repeat finds from now over the
// next day and a half.
func (s *Server) applyRecordingRules(now time.Time) {
	rules, err := s.WatchRepo.RecordingRules()
	if err != nil || len(rules) == 0 {
		return
	}
	s.live.mu.Lock()
	chans := s.live.chans
	byID := s.live.byID
	s.live.mu.Unlock()
	if len(chans) == 0 {
		return
	}
	guide, _ := s.liveGuide()
	for _, x := range rules {
		for _, rec := range ruleShows(x, chans, byID, guide, now) {
			_, _ = s.WatchRepo.AddRuleRecording(rec)
		}
	}
}

// ruleShows is what one repeat records from now over the next day and a
// half.
func ruleShows(x watch.RecordingRule, chans []iptv.Channel, byID map[string]iptv.Channel, guide iptv.Guide, now time.Time) []watch.Recording {
	var out []watch.Recording
	base := watch.Recording{ProfileID: x.ProfileID, PadBefore: x.PadBefore, PadAfter: x.PadAfter, RuleID: x.ID}
	switch x.Kind {
	case watch.RuleShow:
		if guide == nil {
			return nil
		}
		type found struct {
			rec    watch.Recording
			pinned bool // on the repeat's own channel
		}
		byStart := map[int64]*found{}
		var order []int64
		seenEPG := map[string]bool{}
		look := func(ch iptv.Channel) {
			if ch.EPGID == "" || seenEPG[ch.EPGID] {
				return
			}
			seenEPG[ch.EPGID] = true
			for _, p := range guide.Between(ch.EPGID, now, now.Add(ruleAhead)) {
				if !sameShowTitle(p.Title, x.Title) || !p.Stop.After(now.Add(time.Minute)) || p.Stop.Sub(p.Start) > 6*time.Hour {
					continue
				}
				rec := base
				rec.StreamID, rec.Channel, rec.Title, rec.Start, rec.Stop = ch.ID, ch.Name, p.Title, p.Start, p.Stop
				k := p.Start.Unix()
				pinned := ch.ID == x.StreamID
				if f, ok := byStart[k]; ok {
					if pinned && !f.pinned {
						*f = found{rec, true}
					}
					continue
				}
				byStart[k] = &found{rec, pinned}
				order = append(order, k)
			}
		}
		if ch, ok := byID[x.StreamID]; ok {
			look(ch) // its own channel first
		}
		if x.AnyChannel {
			for _, ch := range chans { // then the rest, by channel number
				look(ch)
			}
		}
		sort.Slice(order, func(i, j int) bool { return order[i] < order[j] })
		for _, k := range order {
			out = append(out, byStart[k].rec)
		}
	case watch.RuleSlot:
		ch, ok := byID[x.StreamID]
		if !ok {
			return nil
		}
		loc := time.Local
		if x.TZ != "" {
			if l, err := time.LoadLocation(x.TZ); err == nil {
				loc = l
			}
		}
		hh, mm, ok := slotTime(x.At)
		if !ok || x.Minutes <= 0 {
			return nil
		}
		day := now.In(loc)
		for d := -1; d <= 2; d++ {
			date := day.AddDate(0, 0, d)
			start := time.Date(date.Year(), date.Month(), date.Day(), hh, mm, 0, 0, loc)
			stop := start.Add(time.Duration(x.Minutes) * time.Minute)
			if x.Days&(1<<int(start.Weekday())) == 0 || !stop.After(now.Add(time.Minute)) || start.After(now.Add(ruleAhead)) {
				continue
			}
			rec := base
			rec.StreamID, rec.Channel, rec.Start, rec.Stop = ch.ID, ch.Name, start.UTC(), stop.UTC()
			rec.Title = x.Title
			if guide != nil && ch.EPGID != "" {
				if p, _ := guide.At(ch.EPGID, start.Add(time.Minute)); p != nil && p.Title != "" {
					rec.Title = p.Title
				}
			}
			if rec.Title == "" {
				rec.Title = ch.Name
			}
			out = append(out, rec)
		}
	}
	return out
}

var slotRE = regexp.MustCompile(`^([01]?\d|2[0-3]):([0-5]\d)$`)

func slotTime(at string) (hh, mm int, ok bool) {
	m := slotRE.FindStringSubmatch(at)
	if m == nil {
		return 0, 0, false
	}
	hh, _ = strconv.Atoi(m[1])
	mm, _ = strconv.Atoi(m[2])
	return hh, mm, true
}

// ---- The API

type ruleView struct {
	watch.RecordingRule
	Channel string `json:"channel"`
	// Next is the next recording it has scheduled, and Coming how many.
	Next   *time.Time `json:"next,omitempty"`
	Coming int        `json:"coming"`
}

func (s *Server) ruleViews(rules []watch.RecordingRule, recs []watch.Recording) []ruleView {
	s.live.mu.Lock()
	byID := s.live.byID
	s.live.mu.Unlock()
	now := time.Now()
	out := make([]ruleView, 0, len(rules))
	for _, x := range rules {
		v := ruleView{RecordingRule: x, Channel: byID[x.StreamID].Name}
		for _, rec := range recs {
			if rec.RuleID != x.ID || rec.Status != watch.RecScheduled || !rec.Stop.After(now) {
				continue
			}
			v.Coming++
			if v.Next == nil || rec.Start.Before(*v.Next) {
				t := rec.Start
				v.Next = &t
			}
		}
		out = append(out, v)
	}
	return out
}

// GET /api/live/planner: the recordings (skipped episodes too), this
// profile's reminders, the repeats, and how many channels the provider
// plays at once.
func (s *Server) handleLivePlanner(w http.ResponseWriter, r *http.Request) {
	pid, ok := s.watchProfile(w, r)
	if !ok {
		return
	}
	recs, err := s.WatchRepo.AllRecordings()
	if err != nil {
		writeError(w, http.StatusInternalServerError, "Couldn't load the recordings.")
		return
	}
	rules, err := s.WatchRepo.RecordingRules()
	if err != nil {
		writeError(w, http.StatusInternalServerError, "Couldn't load the repeats.")
		return
	}
	rems, err := s.reminderViews(pid)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "Couldn't load your reminders.")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"recordings":  s.recordingViews(recs),
		"reminders":   rems,
		"repeats":     s.ruleViews(rules, recs),
		"connections": s.connectionsAllowed(),
		"canRecord":   canConvert(),
	})
}

// PUT /api/live/recording-rules: start (or change) a repeat.
//
//	{"kind":"show","title","channelId","anyChannel"}: the show every time it airs
//	  (on any channel unless anyChannel is false)
//	{"kind":"slot","channelId","days","time":"20:00","minutes":60,"tz","title"}: a time slot
//
// Both take earlyMin and lateMin (padding, minutes).
func (s *Server) handlePutRecordingRule(w http.ResponseWriter, r *http.Request) {
	pid, ok := s.watchProfile(w, r)
	if !ok {
		return
	}
	var req struct {
		watch.RecordingRule
		EarlyMin *int `json:"earlyMin"`
		LateMin  *int `json:"lateMin"`
		// AnyChannel for a show: left out, yes (a show that moves channel
		// is still found).
		AnyChannel *bool `json:"anyChannel"`
	}
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "What to record?")
		return
	}
	x := req.RecordingRule
	x.ProfileID = pid
	x.Title = strings.Join(strings.Fields(x.Title), " ")
	if len(x.Title) > 300 || len(x.StreamID) > 64 {
		writeError(w, http.StatusBadRequest, "That name is too long.")
		return
	}
	s.live.mu.Lock()
	_, known := s.live.byID[x.StreamID]
	s.live.mu.Unlock()
	switch x.Kind {
	case watch.RuleShow:
		if x.Title == "" {
			writeError(w, http.StatusBadRequest, "Which show? (its title)")
			return
		}
		x.AnyChannel = req.AnyChannel == nil || *req.AnyChannel || x.StreamID == ""
		x.Days, x.At, x.Minutes, x.TZ = 127, "", 0, ""
	case watch.RuleSlot:
		if !known {
			writeError(w, http.StatusBadRequest, "Which channel?")
			return
		}
		if _, _, ok := slotTime(x.At); !ok || x.Minutes < 5 || x.Minutes > 360 {
			writeError(w, http.StatusBadRequest, "A time like 20:00 and 5 minutes to 6 hours.")
			return
		}
		if x.Days&127 == 0 {
			writeError(w, http.StatusBadRequest, "Pick at least one day.")
			return
		}
		x.Days &= 127
		if x.TZ != "" {
			if _, err := time.LoadLocation(x.TZ); err != nil || len(x.TZ) > 64 {
				x.TZ = ""
			}
		}
		x.AnyChannel = false
	default:
		writeError(w, http.StatusBadRequest, "Record a show every time, or a time slot (kind show or slot).")
		return
	}
	if !canConvert() {
		writeError(w, http.StatusNotImplemented, "This server can't record (ffmpeg isn't installed).")
		return
	}
	var padOK bool
	x.PadBefore, x.PadAfter, padOK = recordingPadding(req.EarlyMin, req.LateMin)
	if !padOK {
		writeError(w, http.StatusBadRequest, "Start up to 30 minutes early and run on up to 2 hours late.")
		return
	}
	saved, err := s.WatchRepo.AddRecordingRule(x)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "Couldn't save the repeat.")
		return
	}
	s.applyRecordingRules(time.Now())
	go s.recordingsJob(context.Background()) // one on now starts straight away
	recs, _ := s.WatchRepo.AllRecordings()
	writeJSON(w, http.StatusOK, s.ruleViews([]watch.RecordingRule{saved}, recs)[0])
}

// DELETE /api/live/recording-rules/{id}: stop a repeat (what it scheduled
// that hasn't started goes too; what's recorded stays).
func (s *Server) handleDeleteRecordingRule(w http.ResponseWriter, r *http.Request) {
	if _, ok := s.watchProfile(w, r); !ok {
		return
	}
	id, err := strconv.ParseInt(r.PathValue("id"), 10, 64)
	if err != nil {
		writeError(w, http.StatusBadRequest, "Which repeat?")
		return
	}
	if _, err := s.WatchRepo.RecordingRule(id); errors.Is(err, watch.ErrRuleNotFound) {
		w.WriteHeader(http.StatusNoContent)
		return
	}
	if err := s.WatchRepo.DeleteRecordingRule(id); err != nil {
		writeError(w, http.StatusInternalServerError, "Couldn't stop the repeat.")
		return
	}
	w.WriteHeader(http.StatusNoContent)
}
