package api

import (
	"context"
	"io"
	"log/slog"
	"net/http"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/jhipsman/cueapp/internal/netguard"
	"github.com/jhipsman/cueapp/internal/quality"
)

// Never a bad stream: before Play hands a version to the TV, it has to be
// one worth watching (watchableCandidates) and its link has to serve real
// video quickly (checkLink). A link that passed isn't read again for a
// while, so a version checked ahead of time (play_ready.go) plays at once.
//
// The speed is measured from the server to Premiumize, not from the TV:
// it catches a link that's dead, slow on Premiumize's side or not video at
// all, but not a slow home connection (the size Cue aims for covers that).

// reSample is a release that's a sample, trailer or extras clip, not the film.
var reSample = regexp.MustCompile(`(?i)(^|[ ._\-\[(])(sample|trailer|teaser|featurette|extras?)([ ._\-\])]|$)`)

// watchableCandidates is cands without what shouldn't be played: adult
// videos with the same name, versions reported wrong for this title,
// camera recordings and screeners (unless it's only in theaters, where
// that's all there is, and says so), and samples and trailers. Add-ons'
// links pass through here too, which they used not to.
func (s *Server) watchableCandidates(cands []playCandidate, t playTarget) []playCandidate {
	cands = s.withoutWrong(withoutAdult(cands), t)
	out := cands[:0:0]
	for _, c := range cands {
		if c.YouTube == "" && !c.Direct {
			if c.Tier == quality.TierPreRelease && !t.inTheaters {
				continue
			}
			if reSample.MatchString(c.Release) {
				continue
			}
		}
		out = append(out, c)
	}
	return out
}

const (
	// checkBytes: how much of a version is read to see how fast it comes
	// when Play is pressed; checkAheadBytes, in the background (enough to
	// see it's video that comes, a third of the server's traffic).
	checkBytes      = 6 << 20
	checkAheadBytes = 2 << 20
	// checkFor: how long a version is read for; its speed is what came in
	// that time.
	checkFor = 3 * time.Second
	// checkBudget: the most a press of Play spends checking versions; past
	// it, the next version plays unchecked rather than keeping anyone waiting.
	checkBudget = 7 * time.Second
	// checkKeep: how long a link's verdict is believed.
	checkKeep = 2 * time.Hour
	// checkMinMbps: the least any version must manage, whatever its size.
	checkMinMbps = 8
)

type linkVerdict struct {
	at   time.Time
	ok   bool
	mbps float64
	why  string
}

var linkChecks = struct {
	sync.Mutex
	m map[string]linkVerdict
}{m: map[string]linkVerdict{}}

// linkClient reads a little of a version; tests replace it.
var linkClient = func() *http.Client {
	return &http.Client{Transport: netguard.Transport(), Timeout: checkFor + 5*time.Second}
}

// needMbps is how fast a version must come to play without stopping: half
// as fast again as its own bitrate, and never under checkMinMbps.
func needMbps(c playCandidate, secs float64) float64 {
	need := mbps(c.Size, secs) * 1.5
	if need < checkMinMbps {
		need = checkMinMbps
	}
	return need
}

// keptLinkVerdict is what was found about link lately, if anything.
func keptLinkVerdict(link string) (linkVerdict, bool) {
	linkChecks.Lock()
	defer linkChecks.Unlock()
	v, ok := linkChecks.m[link]
	if !ok || time.Since(v.at) > checkKeep {
		return linkVerdict{}, false
	}
	return v, true
}

func keepLinkVerdict(link string, v linkVerdict) {
	linkChecks.Lock()
	defer linkChecks.Unlock()
	if len(linkChecks.m) > 5000 {
		for k, old := range linkChecks.m {
			if time.Since(old.at) > checkKeep {
				delete(linkChecks.m, k)
			}
		}
	}
	linkChecks.m[link] = v
}

// checkLink reads the start of link and says whether it serves video at
// least need Mbps fast. A verdict found lately is used again.
func checkLink(ctx context.Context, link string, need float64) linkVerdict {
	return checkLinkBytes(ctx, link, need, checkBytes)
}

func checkLinkBytes(ctx context.Context, link string, need float64, bytes int) linkVerdict {
	if v, ok := keptLinkVerdict(link); ok && (v.ok || v.why != "") {
		if !v.ok || v.mbps >= need || v.mbps == 0 {
			return v
		}
	}
	v := readLink(ctx, link, need, bytes)
	v.at = time.Now()
	if ctx.Err() != nil && !v.ok {
		// Whoever asked gave up (the device closed the player or asked for
		// another version): that says nothing about the link, so it's not
		// kept. Otherwise every version would fail the next press too.
		return v
	}
	keepLinkVerdict(link, v)
	return v
}

func readLink(ctx context.Context, link string, need float64, bytes int) linkVerdict {
	ctx, cancel := context.WithTimeout(ctx, checkFor)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, link, nil)
	if err != nil {
		return linkVerdict{why: "not a link"}
	}
	req.Header.Set("Range", "bytes=0-"+strconv.Itoa(bytes-1))
	req.Header.Set("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Safari/537.36")
	started := time.Now()
	resp, err := linkClient().Do(req)
	if err != nil {
		if ctx.Err() != nil {
			return linkVerdict{why: "didn't answer in time"}
		}
		// The server couldn't reach it (its own network, a name it can't
		// look up): that says nothing about the video, so the player tries.
		slog.Info("play: a version couldn't be checked", "err", netguard.CleanError(err))
		return linkVerdict{ok: true}
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK && resp.StatusCode != http.StatusPartialContent {
		return linkVerdict{why: "answered " + resp.Status}
	}
	ctype := strings.ToLower(resp.Header.Get("Content-Type"))
	if strings.HasPrefix(ctype, "text/") || strings.Contains(ctype, "json") {
		return linkVerdict{why: "isn't video (" + ctype + ")"}
	}
	// Read until checkBytes have come or checkFor is up, whichever is first.
	got, _ := io.Copy(io.Discard, io.LimitReader(resp.Body, int64(bytes)))
	took := time.Since(started)
	if got == 0 {
		return linkVerdict{why: "sent nothing"}
	}
	rate := float64(got) * 8 / took.Seconds() / 1e6
	// A short file that came whole is fine however long the trip took.
	whole := resp.ContentLength > 0 && got >= resp.ContentLength
	if !whole && got < int64(bytes)/4 {
		return linkVerdict{mbps: rate, why: "sent too little in time"}
	}
	if !whole && rate < need {
		return linkVerdict{mbps: rate, why: "too slow"}
	}
	return linkVerdict{ok: true, mbps: rate}
}

// pickCheck keeps track of the checks made in one press of Play: the time
// spent (within checkBudget) and the best version that opened but came too
// slowly, to play if no version does better.
type pickCheck struct {
	spent    time.Duration
	fallback *playAnswer
	bestMbps float64
}

// passes says whether answer a (from candidate c) is good enough to play
// now. Past the budget, or for a link that can't be told, it plays.
func (pc *pickCheck) passes(ctx context.Context, label string, link string, c playCandidate, secs float64, a playAnswer) bool {
	if link == "" || c.YouTube != "" || c.Direct {
		return true
	}
	if pc.spent >= checkBudget {
		if _, ok := keptLinkVerdict(link); !ok {
			return true
		}
	}
	started := time.Now()
	v := checkLink(ctx, link, needMbps(c, secs))
	pc.spent += time.Since(started)
	if v.ok {
		return true
	}
	if ctx.Err() != nil {
		return false // given up: pickPlay stops (stoppedWaiting)
	}
	slog.Info("play: a version didn't pass its check; trying the next", "title", label, "release", c.Release, "why", v.why, "mbps", int(v.mbps))
	if v.mbps > 0 && (pc.fallback == nil || v.mbps > pc.bestMbps) {
		kept := a
		pc.fallback, pc.bestMbps = &kept, v.mbps
	}
	return false
}
