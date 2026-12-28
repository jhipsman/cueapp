package api

import (
	"context"
	"net/url"
	"regexp"
	"strings"
	"sync"
	"time"

	"github.com/jhipsman/cueapp/internal/stremio"
)

// Add-ons' own limits. ElfHosted's public add-ons (Comet and others on
// elfhosted.com) give each internet address 100 stream lookups, refilled at
// one a minute (docs.elfhosted.com/stremio-addons/guide/rate-limits). Past
// that, a lookup answers with a single "rate-limit exceeded" entry instead of
// streams. Cue's server is one address for the whole household, so:
//
//   - background lookups (keeping Home's titles ready, episode alerts) only
//     spend the allowance while most of it is left, so Play always has it;
//   - the "limit exceeded" entry is never a version, and a title looked up
//     while the add-on refused isn't kept as that title's result;
//   - once an add-on says its limit is used up, the background leaves it
//     alone for a while, and Play says so instead of trying versions.
//
// Cue keeps to the limit; it doesn't try to get round it.

const (
	addonPublicBurst  = 100              // lookups an address starts with
	addonPublicRefill = time.Minute      // one more lookup each
	addonKeepForPlay  = 70               // never spent by the background
	addonLimitedFor   = 5 * time.Minute  // left alone after a "limit exceeded"
	addonLimitedPlay  = 90 * time.Second // Play says so, rather than asking, for this long
)

// publicLimits says whether host is an add-on with ElfHosted's public limit.
func publicLimits(host string) bool {
	host = strings.ToLower(host)
	return host == "elfhosted.com" || strings.HasSuffix(host, ".elfhosted.com")
}

type addonAllowance struct {
	tokens  float64
	at      time.Time
	limited time.Time // when the add-on last said its limit was used up
}

var addonLimits = struct {
	sync.Mutex
	m map[string]*addonAllowance
}{m: map[string]*addonAllowance{}}

func allowanceOf(host string, now time.Time) *addonAllowance {
	a, ok := addonLimits.m[host]
	if !ok {
		a = &addonAllowance{tokens: addonPublicBurst, at: now}
		addonLimits.m[host] = a
	}
	if publicLimits(host) {
		a.tokens += float64(now.Sub(a.at)) / float64(addonPublicRefill)
		if a.tokens > addonPublicBurst {
			a.tokens = addonPublicBurst
		}
	}
	a.at = now
	return a
}

// addonMayAsk says whether a lookup may go to the add-on at host now, and
// counts it when it may. A background lookup leaves addonKeepForPlay of the
// allowance for Play; Play only waits out a limit the add-on just reported.
func addonMayAsk(host string, background bool, now time.Time) bool {
	addonLimits.Lock()
	defer addonLimits.Unlock()
	a := allowanceOf(host, now)
	if background && now.Sub(a.limited) < addonLimitedFor {
		return false
	}
	if !background && now.Sub(a.limited) < addonLimitedPlay {
		return false
	}
	if publicLimits(host) {
		if background && a.tokens < addonKeepForPlay+1 {
			return false
		}
		a.tokens--
		if a.tokens < 0 {
			a.tokens = 0
		}
	}
	return true
}

// addonLimitHit notes that the add-on at host said its limit is used up.
func addonLimitHit(host string, now time.Time) {
	addonLimits.Lock()
	defer addonLimits.Unlock()
	a := allowanceOf(host, now)
	a.tokens, a.limited = 0, now
}

// resetAddonLimits forgets every allowance (tests).
func resetAddonLimits() {
	addonLimits.Lock()
	defer addonLimits.Unlock()
	addonLimits.m = map[string]*addonAllowance{}
}

// reLimitMessage is an add-on's "you've asked too often" entry.
var reLimitMessage = regexp.MustCompile(`(?i)rate[ -]?limit|too many requests`)

// addonLimitMessage says whether st is an add-on's limit message rather
// than a stream: ElfHosted's "Public rate-limit exceeded" entry, which links
// to its docs, not to a video.
func addonLimitMessage(st stremio.Stream) bool {
	if reLimitMessage.MatchString(st.Name) || reLimitMessage.MatchString(st.Title) || reLimitMessage.MatchString(st.Description) {
		return true
	}
	if st.URL == "" {
		return false
	}
	u, err := url.Parse(st.URL)
	if err != nil {
		return false
	}
	h := strings.ToLower(u.Hostname())
	return h == "elfhosted.com" || h == "www.elfhosted.com" || h == "docs.elfhosted.com"
}

type backgroundKey struct{}

// inBackground marks ctx as a lookup nobody is waiting on (keeping titles
// ready, episode alerts): it gets what's left of an add-on's allowance after
// Play's share.
func inBackground(ctx context.Context) context.Context {
	return context.WithValue(ctx, backgroundKey{}, true)
}

func isBackground(ctx context.Context) bool {
	b, _ := ctx.Value(backgroundKey{}).(bool)
	return b
}

// addonLimitNote is what Play says when an add-on's limit is used up.
func addonLimitNote(names []string) string {
	return strings.Join(names, ", ") + " has had too many lookups from Cue for now (ElfHosted's public add-ons allow about one a minute once the first 100 are used). Try again in a few minutes."
}
