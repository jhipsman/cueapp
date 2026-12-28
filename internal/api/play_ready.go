package api

import (
	"context"
	"fmt"
	"log/slog"
	"sync"
	"time"

	"github.com/jhipsman/cueapp/internal/premiumize"
	"github.com/jhipsman/cueapp/internal/watch"
)

// Kept ready, as on Netflix: everything a row offers plays when picked.
//
// A keeper works through the titles each profile is likely to pick, most
// likely first (Continue Watching and the next episodes, then My List,
// then what Home shows, row by row), finds their versions, opens the best
// that passes watchableCandidates and reads a little of it (checkLink). It
// notes a verdict per title:
//
//   - ready: a good version plays (or it's on a service the profile pays
//     for, which opens that service's app);
//   - waiting: Premiumize doesn't have it yet; up to readySendsPerDay a day
//     are sent to it (Get it ready, play_prepare.go);
//   - none: no version worth playing anywhere.
//
// Rows then leave out what isn't ready (hideUnready), unless the profile
// turned that off. What's yours is never left out: Continue Watching, the
// next episodes and My List say "Not ready yet" instead, as search does.
// A title not checked yet still shows, so Home is never left empty while
// the keeper catches up, and the first rows are checked first.
//
// The searches and Premiumize's answers are kept as Play keeps them
// (playCache, linkChecks), so pressing Play on a title checked ahead of
// time answers at once.

type readyState string

const (
	readyYes     readyState = "ready"
	readyWaiting readyState = "waiting"
	readyNone    readyState = "none"
	// readyUnknown: not found out, because a stream add-on's allowance is
	// kept for Play (stream_addon_limit.go); nothing is noted.
	readyUnknown readyState = ""
)

const (
	readyKeepYes     = 6 * time.Hour  // a ready title is checked again after this
	readyKeepWaiting = time.Hour      // one Premiumize is fetching
	readyKeepNone    = 12 * time.Hour // one with nothing to play
	readySendsPerDay = 10             // titles sent to Premiumize ahead of time, a day
	readyWorkers     = 2              // titles checked at once
	readyQueueMax    = 600            // titles waiting to be checked
	readyCheckFor    = 75 * time.Second
	readyActiveFor   = 14 * 24 * time.Hour // profiles watched in this long are kept ready
)

type readyVerdict struct {
	state readyState
	at    time.Time
}

func (v readyVerdict) fresh(now time.Time) bool {
	keep := readyKeepNone
	switch v.state {
	case readyYes:
		keep = readyKeepYes
	case readyWaiting:
		keep = readyKeepWaiting
	}
	return now.Sub(v.at) < keep
}

// readyWant is a title to check, for a profile, and how soon (lower first).
type readyWant struct {
	pid                     int64
	kind                    string
	tmdbID, season, episode int
	priority                int
	queued                  time.Time
}

func (w readyWant) key() string { return readyKey(w.kind, w.tmdbID, w.season, w.episode) }

// readyKey names what a card plays: a film, or an episode (a show's card
// with none plays its first).
func readyKey(kind string, tmdbID, season, episode int) string {
	if kind == watch.KindTV {
		if episode < 1 {
			season, episode = 1, 1
		}
		return fmt.Sprintf("tv:%d:%d:%d", tmdbID, season, episode)
	}
	return fmt.Sprintf("movie:%d", tmdbID)
}

func cardReadyKey(c watchCard) string { return readyKey(c.Kind, c.TMDBID, c.Season, c.Episode) }

type readyKeeper struct {
	mu       sync.Mutex
	verdicts map[string]readyVerdict
	queue    map[string]readyWant
	checking map[string]bool
	sentDay  string
	sent     int
	started  bool
	wake     chan struct{}
}

func newReadyKeeper() *readyKeeper {
	return &readyKeeper{verdicts: map[string]readyVerdict{}, queue: map[string]readyWant{}, checking: map[string]bool{}, wake: make(chan struct{}, 1)}
}

var keeper = newReadyKeeper()

// verdictOf is what's known about key, if it's still believed.
func (k *readyKeeper) verdictOf(key string, now time.Time) (readyVerdict, bool) {
	k.mu.Lock()
	defer k.mu.Unlock()
	v, ok := k.verdicts[key]
	if !ok || !v.fresh(now) {
		return readyVerdict{}, false
	}
	return v, true
}

func (k *readyKeeper) note(key string, state readyState, now time.Time) {
	k.mu.Lock()
	defer k.mu.Unlock()
	k.verdicts[key] = readyVerdict{state: state, at: now}
	if len(k.verdicts) > 20000 {
		for key, v := range k.verdicts {
			if !v.fresh(now) {
				delete(k.verdicts, key)
			}
		}
	}
}

// want queues titles to check, unless their verdict is still believed or
// they're queued sooner already.
func (k *readyKeeper) want(ws []readyWant, now time.Time) {
	k.mu.Lock()
	defer k.mu.Unlock()
	added := false
	for _, w := range ws {
		key := w.key()
		if v, ok := k.verdicts[key]; ok && v.fresh(now) {
			continue
		}
		if k.checking[key] {
			continue
		}
		if old, ok := k.queue[key]; ok && old.priority <= w.priority {
			continue
		}
		if len(k.queue) >= readyQueueMax {
			// Full: only something sooner than the latest queued gets in.
			var worst string
			for qk, q := range k.queue {
				if worst == "" || q.priority > k.queue[worst].priority {
					worst = qk
				}
			}
			if worst == "" || k.queue[worst].priority <= w.priority {
				continue
			}
			delete(k.queue, worst)
		}
		w.queued = now
		k.queue[key] = w
		added = true
	}
	if added {
		select {
		case k.wake <- struct{}{}:
		default:
		}
	}
}

// next takes the soonest title queued.
func (k *readyKeeper) next() (readyWant, bool) {
	k.mu.Lock()
	defer k.mu.Unlock()
	var best string
	for key, w := range k.queue {
		b, ok := k.queue[best]
		if best == "" || !ok || w.priority < b.priority || (w.priority == b.priority && w.queued.Before(b.queued)) {
			best = key
		}
	}
	if best == "" {
		return readyWant{}, false
	}
	w := k.queue[best]
	delete(k.queue, best)
	k.checking[best] = true
	return w, true
}

func (k *readyKeeper) done(key string) {
	k.mu.Lock()
	defer k.mu.Unlock()
	delete(k.checking, key)
}

// mayPrepare spends one of today's sends to Premiumize, if any are left.
func (k *readyKeeper) mayPrepare(now time.Time) bool {
	k.mu.Lock()
	defer k.mu.Unlock()
	day := now.Format("2006-01-02")
	if k.sentDay != day {
		k.sentDay, k.sent = day, 0
	}
	if k.sent >= readySendsPerDay {
		return false
	}
	k.sent++
	return true
}

// keepReady queues titles for pid and starts the keeper, once.
func (s *Server) keepReady(ws []readyWant) {
	if len(ws) == 0 || (s.premiumizeClient() == nil && len(s.savedAddons()) == 0) {
		return
	}
	keeper.want(ws, time.Now())
	keeper.mu.Lock()
	start := !keeper.started
	keeper.started = true
	keeper.mu.Unlock()
	if start {
		for range readyWorkers {
			go s.readyWorker()
		}
	}
}

func (s *Server) readyWorker() {
	for {
		w, ok := keeper.next()
		if !ok {
			<-keeper.wake
			continue
		}
		ctx, cancel := context.WithTimeout(inBackground(context.Background()), readyCheckFor)
		state := s.checkReady(ctx, w)
		cancel()
		keeper.done(w.key())
		if state == readyUnknown {
			// An add-on's allowance is Play's for now: this title waits
			// its turn again, and the keeper slows to the add-on's pace.
			keeper.want([]readyWant{w}, time.Now())
			time.Sleep(addonPublicRefill)
			continue
		}
		keeper.note(w.key(), state, time.Now())
		// Gently: the add-ons and Premiumize are shared with everyone.
		time.Sleep(time.Second)
	}
}

// checkReady works out whether w's title plays: its versions found, the
// best watchable one opened and read a little.
func (s *Server) checkReady(ctx context.Context, w readyWant) readyState {
	var (
		t      playTarget
		status int
	)
	if w.kind == watch.KindMovie {
		t, status, _ = s.tmdbMovieTarget(ctx, w.tmdbID)
	} else {
		season, episode := w.season, w.episode
		if episode < 1 {
			season, episode = 1, 1
		}
		t, status, _ = s.tmdbEpisodeTarget(ctx, w.tmdbID, season, episode)
	}
	if status != 0 {
		return readyNone
	}
	if s.onMyService(ctx, w.kind, w.tmdbID, s.WatchRepo.ProfileStreamPrefs(w.pid).Services) {
		return readyYes // it opens the service's own app
	}
	pm := s.premiumizeClient()
	entry, ok := playCache.get(t.key)
	if !ok {
		var err error
		entry, err = playLookups.do(t.key, func() (playEntry, error) { return s.findStreamable(ctx, pm, t) })
		if err != nil {
			return readyWaiting // couldn't look: looked again within the hour
		}
		if entry.limited {
			return readyUnknown
		}
		if len(entry.candidates) > 0 {
			playCache.put(t.key, entry)
		}
	}
	cands := s.watchableCandidates(entry.candidates, t)
	cands = rankByPrefs(cands, s.WatchRepo.ProfileStreamPrefs(w.pid), targetSeconds(t))
	opened := false
	for i, c := range cands {
		if i >= 3 || ctx.Err() != nil {
			break
		}
		link := s.openVersion(ctx, pm, t, c)
		if link == "" {
			continue
		}
		opened = true
		if checkLinkBytes(ctx, link, needMbps(c, targetSeconds(t)), checkAheadBytes).ok {
			return readyYes
		}
	}
	if opened {
		return readyYes // it plays, if not as fast as hoped (Play tries the rest too)
	}
	if len(entry.uncached) > 0 {
		if _, running := s.prepareRunning(t.key); running || keeper.mayPrepare(time.Now()) {
			link := fmt.Sprintf("/watch/%s/%d", w.kind, w.tmdbID)
			if st, err := s.startPrepare(ctx, t, 0, link); err == nil && st.State == "ready" {
				return readyYes
			}
		}
		return readyWaiting
	}
	return readyNone
}

// openVersion is the address c's video plays from, or "" when it doesn't
// open (gone from Premiumize, an add-on's "not ready" video, no such file).
func (s *Server) openVersion(ctx context.Context, pm *premiumize.Client, t playTarget, c playCandidate) string {
	if c.YouTube != "" || c.Direct {
		return ""
	}
	if c.URL != "" {
		file := resolveAddonLink(ctx, c.URL)
		if file != c.URL && !addonFileReal(ctx, file) {
			return ""
		}
		return file
	}
	if pm == nil || c.Hash == "" {
		return ""
	}
	files, err := pm.DirectDL(ctx, "magnet:?xt=urn:btih:"+c.Hash)
	if err != nil {
		return ""
	}
	f, ok := pickPlayFile(files, t, s.releaseMapperFor(t))
	if !ok {
		return ""
	}
	return f.Link
}

// prepareRunning says whether Premiumize is fetching key already.
func (s *Server) prepareRunning(key string) (*prepareJob, bool) {
	j := prepareJobFor(key)
	if j == nil {
		return nil, false
	}
	j.mu.Lock()
	defer j.mu.Unlock()
	return j, j.state == "preparing"
}

// ---- What to keep ready

// readyRound queues, for every profile watched lately, what it's most
// likely to pick: what it's watching (and the next episodes) first, then
// My List. Home queues the rest of what it shows as it's opened.
func (s *Server) readyRound(ctx context.Context) {
	pids, err := s.WatchRepo.ActiveProfiles(time.Now().Add(-readyActiveFor))
	if err != nil {
		return
	}
	for _, pid := range pids {
		if ctx.Err() != nil {
			return
		}
		cont := s.continueWatching(ctx, pid)
		ws := cardWants(pid, cont, 0)
		ws = append(ws, cardWants(pid, s.newEpisodes(ctx, pid, cont), 1)...)
		if list, err := s.WatchRepo.List(pid); err == nil {
			for i, it := range list {
				if i >= 40 {
					break
				}
				ws = append(ws, readyWant{pid: pid, kind: it.Kind, tmdbID: it.TMDBID, priority: 2})
			}
		}
		s.keepReady(ws)
	}
	st := readyStatusFor(time.Now())
	slog.Info("ready: titles kept ready", "profiles", len(pids), "ready", st["ready"], "waiting", st["waiting"], "none", st["none"], "queued", st["queued"])
}

func cardWants(pid int64, cards []watchCard, priority int) []readyWant {
	var ws []readyWant
	for _, c := range cards {
		if c.Soon || c.TMDBID == 0 {
			continue
		}
		ws = append(ws, readyWant{pid: pid, kind: c.Kind, tmdbID: c.TMDBID, season: c.Season, episode: c.Episode, priority: priority})
	}
	return ws
}

// readyKeptRows are the rows whose titles are this profile's own: never
// left out, only marked when they're not ready.
var readyKeptRows = map[string]bool{"continue": true, "new-episodes": true, "my-list": true, "out-now": true}

// readyOnly says whether profile pid's rows leave out what isn't ready.
func (s *Server) readyOnly(pid int64) bool {
	return s.WatchRepo.ProfileStreamPrefs(pid).ReadyOnly != "off"
}

// cardReady says whether c may show in a row: ready, or not checked yet.
// Coming soon titles always show (they're there to be reminded of).
func cardReady(c watchCard, now time.Time) bool {
	if c.Soon {
		return true
	}
	v, ok := keeper.verdictOf(cardReadyKey(c), now)
	return !ok || v.state == readyYes
}

// markNotReady says on each card checked and found not ready that it isn't.
func markNotReady(cards []watchCard, now time.Time) []watchCard {
	out := make([]watchCard, len(cards))
	for i, c := range cards {
		if !c.Soon {
			if v, ok := keeper.verdictOf(cardReadyKey(c), now); ok && v.state != readyYes {
				c.NotReady = true
			}
		}
		out[i] = c
	}
	return out
}

// readyHome queues Home's titles to check, row by row (the banner and the
// first rows soonest), then leaves out of the rows what isn't ready and
// marks it in the profile's own rows. Rows are copied, not changed in
// place: Home's answer is kept and shared.
func (s *Server) readyHome(pid int64, home *watchHome) {
	now := time.Now()
	var ws []readyWant
	if home.Hero != nil {
		ws = append(ws, cardWants(pid, []watchCard{*home.Hero}, 3)...)
	}
	for i, row := range home.Rows {
		pri := 3
		if !readyKeptRows[row.Key] {
			pri = 4 + i
		}
		ws = append(ws, cardWants(pid, row.Items, pri)...)
	}
	s.keepReady(ws)

	only := s.readyOnly(pid)
	rows := make([]watchRow, 0, len(home.Rows))
	for _, row := range home.Rows {
		if readyKeptRows[row.Key] || !only {
			row.Items = markNotReady(row.Items, now)
			rows = append(rows, row)
			continue
		}
		var kept []watchCard
		for _, c := range row.Items {
			if cardReady(c, now) {
				kept = append(kept, c)
			}
		}
		if len(kept) == 0 {
			continue
		}
		row.Items = kept
		rows = append(rows, row)
	}
	home.Rows = rows
	// The banner: never a title that won't play; the first ready one with
	// a picture instead.
	if only && home.Hero != nil && !cardReady(*home.Hero, now) {
		home.Hero = nil
		for _, row := range rows {
			if readyKeptRows[row.Key] {
				continue
			}
			for _, c := range row.Items {
				if v, ok := keeper.verdictOf(cardReadyKey(c), now); ok && v.state == readyYes && c.BackdropURL != "" {
					hero := c
					home.Hero = &hero
					break
				}
			}
			if home.Hero != nil {
				break
			}
		}
	}
}

// readyCards leaves out of a list of titles (a service's row, a collection)
// what's been found not to play, for profile pid, and queues the rest to
// check, soonest after Home.
func (s *Server) readyCards(pid int64, cards []watchCard, priority int) []watchCard {
	s.keepReady(cardWants(pid, cards, priority))
	if !s.readyOnly(pid) {
		return markNotReady(cards, time.Now())
	}
	now := time.Now()
	var out []watchCard
	for _, c := range cards {
		if cardReady(c, now) {
			out = append(out, c)
		}
	}
	return out
}

// readyStatusFor reports, for the server's Problems page, how many titles
// are known ready, waiting and with nothing to play.
func readyStatusFor(now time.Time) map[string]int {
	keeper.mu.Lock()
	defer keeper.mu.Unlock()
	out := map[string]int{"ready": 0, "waiting": 0, "none": 0, "queued": len(keeper.queue)}
	for _, v := range keeper.verdicts {
		if v.fresh(now) {
			out[string(v.state)]++
		}
	}
	return out
}
