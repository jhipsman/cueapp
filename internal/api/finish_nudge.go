package api

import (
	"fmt"
	"time"

	"github.com/jhipsman/cueapp/internal/watch"
)

// Finish it: about a day after someone stops a film part-way, Cue reminds
// them once (a phone alert where those are on), and on Home the film moves
// to the front of Continue watching with a FINISH IT tag and how much is
// left. It's only for a real stop, not a peek (a quarter watched at least,
// and ten minutes still to go), and never for a film hidden from Continue
// watching or marked Not for me. Watching more of it, then stopping again,
// can bring one more reminder the next day.

const (
	finishAfter    = 20 * time.Hour // how long after stopping
	finishWithin   = 60 * time.Hour // later than this, it's old news
	finishMinShare = 0.25
	finishMinLeft  = 10 * 60 // seconds
)

// finishKey is the reminder's key: one per stop.
func finishKey(p watch.Progress) string {
	return fmt.Sprintf("finish:movie:%d:%d", p.TMDBID, p.UpdatedAt.Unix())
}

// finishable says the film was stopped part-way, for real.
func finishable(p watch.Progress) bool {
	return p.Kind == watch.KindMovie && p.Duration > 0 && !p.Finished() &&
		p.Fraction() >= finishMinShare && p.Duration-p.Position >= finishMinLeft
}

// minutesLeft is "40 min left", "1 h 5 min left".
func minutesLeft(p watch.Progress) string {
	m := int((p.Duration - p.Position + 30) / 60)
	if m < 60 {
		return fmt.Sprintf("%d min left", m)
	}
	if m%60 == 0 {
		return fmt.Sprintf("%d h left", m/60)
	}
	return fmt.Sprintf("%d h %d min left", m/60, m%60)
}

// finishRound, hourly, in the day (9 AM to 9 PM): reminds each profile of
// the films it stopped about a day ago. It reports the profiles told.
func (s *Server) finishRound(now time.Time) map[int64]bool {
	told := map[int64]bool{}
	if now.Hour() < 9 || now.Hour() >= 21 {
		return told
	}
	films, err := s.WatchRepo.StoppedFilms(now.Add(-finishWithin), now.Add(-finishAfter))
	if err != nil {
		return told
	}
	marks := map[int64]watch.Marks{}
	for _, f := range films {
		if !finishable(f.Progress) {
			continue
		}
		m, ok := marks[f.ProfileID]
		if !ok {
			m = s.marksOf(f.ProfileID)
			marks[f.ProfileID] = m
		}
		if hiddenProgress(f.Progress, m) {
			continue
		}
		if _, down := m.Has(watch.KindMovie, f.TMDBID, watch.MarkDown); down {
			continue
		}
		body := fmt.Sprintf("You stopped %s in. %s.", watchedFor(f.Position), capitalize(minutesLeft(f.Progress)))
		if ok, _ := s.WatchRepo.QueueAlert(f.ProfileID, finishKey(f.Progress), "Finish "+f.Title+"?", body,
			fmt.Sprintf("/watch/movie/%d", f.TMDBID)); ok {
			told[f.ProfileID] = true
		}
	}
	return told
}

func watchedFor(sec float64) string {
	m := int(sec / 60)
	if m < 60 {
		return fmt.Sprintf("%d minutes", m)
	}
	if m%60 == 0 {
		return fmt.Sprintf("%d h", m/60)
	}
	return fmt.Sprintf("%d h %d min", m/60, m%60)
}

func capitalize(s string) string {
	if s == "" || s[0] < 'a' || s[0] > 'z' {
		return s
	}
	return string(s[0]-'a'+'A') + s[1:]
}

// nudgeContinue puts the films this profile was reminded to finish (and
// hasn't touched since) first on Continue watching, tagged with what's left.
func (s *Server) nudgeContinue(pid int64, history []watch.Progress, row watchRow) watchRow {
	left := map[int]string{}
	for _, p := range history {
		if finishable(p) && s.WatchRepo.AlreadyTold(pid, finishKey(p)) {
			left[p.TMDBID] = minutesLeft(p)
		}
	}
	if len(left) == 0 {
		return row
	}
	var front, rest []watchCard
	for _, c := range row.Items {
		if l, ok := left[c.TMDBID]; ok && c.Kind == watch.KindMovie {
			c.FinishNudge = l
			front = append(front, c)
		} else {
			rest = append(rest, c)
		}
	}
	row.Items = append(front, rest...)
	return row
}
