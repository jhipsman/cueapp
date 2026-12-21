package api

import (
	"bytes"
	"fmt"
	"net/http"
	"sync"

	"github.com/jhipsman/cueapp/internal/auth"
)

// Play, worked out ahead.
//
// Pressing Play costs two waits: finding the versions (the search, kept for
// a while per title in playCache) and then opening the best one (the add-on's
// link followed to the file, Premiumize asked for the files, the length
// checked), which took seconds again on every press. A title's page asks for
// both while it's being read (?prefetch=answer), and the answer is kept, so
// Play then answers at once. A request with ?fresh=1 still works it all out
// again.

// answerKey says which kept answer fits this request: the same title,
// version, kind of player and profile give the same answer. "" means the
// answer isn't kept (a watch party's version, or a preview clip's).
func (s *Server) answerKey(r *http.Request, t playTarget, option int) string {
	q := r.URL.Query()
	if q.Get("party") != "" || forClip(r.Context()) {
		return ""
	}
	var user, profile int64
	if u := auth.UserFromContext(r.Context()); u != nil {
		user = u.ID
		if p, ok := s.activeProfile(r); ok {
			profile = p.ID
		}
	}
	return fmt.Sprintf("%s|%d|%s|%s|%d|%d", t.key, option, q.Get("client"), q.Get("safari"), user, profile)
}

// answerRecorder keeps an answer as pickPlay writes it, to keep and to send.
type answerRecorder struct {
	header http.Header
	status int
	body   bytes.Buffer
}

func newAnswerRecorder() *answerRecorder { return &answerRecorder{header: http.Header{}} }

func (a *answerRecorder) Header() http.Header { return a.header }

func (a *answerRecorder) WriteHeader(status int) {
	if a.status == 0 {
		a.status = status
	}
}

func (a *answerRecorder) Write(b []byte) (int, error) {
	if a.status == 0 {
		a.status = http.StatusOK
	}
	return a.body.Write(b)
}

func (a *answerRecorder) copyTo(w http.ResponseWriter) {
	for k, v := range a.header {
		w.Header()[k] = v
	}
	if a.status == 0 {
		a.status = http.StatusOK
	}
	w.WriteHeader(a.status)
	_, _ = w.Write(a.body.Bytes())
}

// writeKeptAnswer sends an answer kept from before (always a 200 JSON one).
func writeKeptAnswer(w http.ResponseWriter, body []byte) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write(body)
}

// answerGroup runs one pickPlay per answer key at a time; the others wait
// and share its answer (shared is true for them).
type answerGroup struct {
	mu    sync.Mutex
	calls map[string]*answerCall
}

type answerCall struct {
	done chan struct{}
	rec  *answerRecorder
}

var playAnswers answerGroup

func (g *answerGroup) do(key string, f func() *answerRecorder) (rec *answerRecorder, shared bool) {
	g.mu.Lock()
	if g.calls == nil {
		g.calls = map[string]*answerCall{}
	}
	if c, ok := g.calls[key]; ok {
		g.mu.Unlock()
		<-c.done
		return c.rec, true
	}
	c := &answerCall{done: make(chan struct{})}
	g.calls[key] = c
	g.mu.Unlock()
	defer func() {
		close(c.done)
		g.mu.Lock()
		delete(g.calls, key)
		g.mu.Unlock()
	}()
	c.rec = f()
	return c.rec, false
}
