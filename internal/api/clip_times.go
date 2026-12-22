package api

import (
	"fmt"
	"slices"
	"strings"
	"sync"
	"time"
)

// How long clips take to make (finding a version, then cutting), kept for
// the last few dozen so Settings > System > Problems can say whether the
// trailer feed and Home's banner are waiting on this server.

type clipTime struct {
	Title  string    `json:"title"`
	At     time.Time `json:"at"`
	Ahead  bool      `json:"ahead"`           // made ahead of time, nobody waiting
	FindMS int64     `json:"findMs"`          // looking up the version to cut from
	AllMS  int64     `json:"allMs"`           // the whole clip
	Error  string    `json:"error,omitempty"` // why there's no clip
}

const clipTimesKept = 40

var clipTimes = struct {
	sync.Mutex
	list []clipTime
}{}

// clipFoundAt carries where makePreview notes how long the lookup took.
type clipFoundAt struct{}

func noteClipTime(key string, ahead bool, found, all time.Duration, err error) {
	t := clipTime{Title: key, At: time.Now(), Ahead: ahead, FindMS: found.Milliseconds(), AllMS: all.Milliseconds()}
	if err != nil {
		t.Error = firstLine(err.Error())
	}
	clipTimes.Lock()
	clipTimes.list = append(clipTimes.list, t)
	if len(clipTimes.list) > clipTimesKept {
		clipTimes.list = clipTimes.list[len(clipTimes.list)-clipTimesKept:]
	}
	clipTimes.Unlock()
}

// recentClipTimes is the last clips made, newest first.
func recentClipTimes() []clipTime {
	clipTimes.Lock()
	defer clipTimes.Unlock()
	out := slices.Clone(clipTimes.list)
	slices.Reverse(out)
	return out
}

// clipTimesText sums them up in a line or two: how many made, the middle and
// slowest times, and how many failed.
func clipTimesText(list []clipTime) string {
	if len(list) == 0 {
		return "Clips: none made since Cue started."
	}
	var all, find []int64
	failed := 0
	for _, t := range list {
		if t.Error != "" {
			failed++
			continue
		}
		all = append(all, t.AllMS)
		find = append(find, t.FindMS)
	}
	var b strings.Builder
	fmt.Fprintf(&b, "Clips: the last %d", len(list))
	if len(all) > 0 {
		slices.Sort(all)
		slices.Sort(find)
		fmt.Fprintf(&b, ", typically %.1f s each (%.1f s finding a version), slowest %.1f s",
			float64(all[len(all)/2])/1000, float64(find[len(find)/2])/1000, float64(all[len(all)-1])/1000)
	}
	if failed > 0 {
		fmt.Fprintf(&b, "; %d found no version to cut from", failed)
	}
	b.WriteString(".")
	return b.String()
}
