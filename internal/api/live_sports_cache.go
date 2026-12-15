package api

import (
	"bytes"
	"context"
	"net/http"
	"sync"
	"time"
)

// The Sports answer (GET /api/live/sports) is slow to make: ESPN's leagues,
// then the provider's channels and guide to find where each game is on,
// and when ESPN refuses, the whole guide read for games instead. Every TV
// screen with scores asks for it (Home, Live TV, Sports) and asks again
// every minute, so several of these ran side by side, each taking 10 to 40
// seconds, and the TVs gave up waiting.
//
// So one answer is made at a time for each profile and kept: for half a
// minute it's simply handed out again; after that, the kept one goes out at
// once while a fresh one is made behind it. Only a profile's first ask ever
// waits, and others asking meanwhile wait for that same one.

const (
	sportsFresh = 30 * time.Second // handed out as it is
	sportsKeep  = 15 * time.Minute // handed out while a fresh one is made
)

type sportsAnswer struct {
	at      time.Time
	ctype   string
	body    []byte
	making  chan struct{} // open while a fresh answer is being made
	hasBody bool
}

type sportsCacheState struct {
	mu        sync.Mutex
	byProfile map[int64]*sportsAnswer
}

// GET /api/live/sports: the games on now and coming up, and where they're on
// (handleLiveSports), kept a moment per profile and shared by everyone asking.
func (s *Server) handleLiveSportsKept(w http.ResponseWriter, r *http.Request) {
	pid, ok := s.watchProfile(w, r)
	if !ok {
		return
	}
	c := &s.sportsCache
	c.mu.Lock()
	if c.byProfile == nil {
		c.byProfile = map[int64]*sportsAnswer{}
	}
	a := c.byProfile[pid]
	if a == nil {
		a = &sportsAnswer{}
		c.byProfile[pid] = a
	}
	age := time.Since(a.at)
	switch {
	case a.hasBody && age < sportsFresh:
		ctype, body := a.ctype, a.body
		c.mu.Unlock()
		writeKept(w, ctype, body)
		return
	case a.hasBody && age < sportsKeep:
		ctype, body := a.ctype, a.body
		if a.making == nil {
			a.making = make(chan struct{})
			go s.makeSports(context.WithoutCancel(r.Context()), r, pid, a)
		}
		c.mu.Unlock()
		writeKept(w, ctype, body)
		return
	}
	// Nothing kept (or kept too long): wait for one being made, or make it.
	if a.making == nil {
		a.making = make(chan struct{})
		go s.makeSports(context.WithoutCancel(r.Context()), r, pid, a)
	}
	making := a.making
	c.mu.Unlock()
	select {
	case <-making:
	case <-r.Context().Done():
		return
	}
	c.mu.Lock()
	ctype, body, has := a.ctype, a.body, a.hasBody
	c.mu.Unlock()
	if !has {
		// It failed (an error isn't kept): answer this one directly.
		s.handleLiveSports(w, r)
		return
	}
	writeKept(w, ctype, body)
}

// makeSports makes a fresh answer for the profile and keeps it (a good one
// only), letting anyone waiting know.
func (s *Server) makeSports(ctx context.Context, r *http.Request, pid int64, a *sportsAnswer) {
	rec := &keptRecorder{h: http.Header{}}
	defer func() {
		c := &s.sportsCache
		c.mu.Lock()
		if rec.code == http.StatusOK && rec.buf.Len() > 0 {
			a.at, a.ctype, a.body, a.hasBody = time.Now(), rec.h.Get("Content-Type"), rec.buf.Bytes(), true
		}
		close(a.making)
		a.making = nil
		c.mu.Unlock()
	}()
	s.handleLiveSports(rec, r.Clone(ctx))
}

func writeKept(w http.ResponseWriter, ctype string, body []byte) {
	if ctype != "" {
		w.Header().Set("Content-Type", ctype)
	}
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write(body)
}

// keptRecorder catches a handler's answer to keep it.
type keptRecorder struct {
	h    http.Header
	code int
	buf  bytes.Buffer
}

func (k *keptRecorder) Header() http.Header { return k.h }
func (k *keptRecorder) WriteHeader(code int) {
	if k.code == 0 {
		k.code = code
	}
}
func (k *keptRecorder) Write(p []byte) (int, error) {
	if k.code == 0 {
		k.code = http.StatusOK
	}
	return k.buf.Write(p)
}
