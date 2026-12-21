package api

import (
	"context"
	"fmt"
	"time"

	"github.com/jhipsman/cueapp/internal/metadata"
	"github.com/jhipsman/cueapp/internal/watch"
)

// Film series progress: where a film sits in its series ("Part 2 of 5"),
// how many of the films this profile has watched, and which one to go to
// next, so Continue always lands on the right film.

// seriesProgress marks the parts this profile has watched (or is part way
// through) and fills in the series' place, count, label and Continue.
func (s *Server) seriesProgress(pid int64, col *watchCollection, tmdbID int) {
	if col == nil || len(col.Parts) == 0 {
		return
	}
	ids := make([]int, 0, len(col.Parts))
	for _, c := range col.Parts {
		ids = append(ids, c.TMDBID)
	}
	prog := s.WatchRepo.MovieProgress(pid, ids)
	var latest time.Time
	inProgress := -1
	for i := range col.Parts {
		c := &col.Parts[i]
		c.Part = i + 1
		p, ok := prog[c.TMDBID]
		switch {
		case !ok:
		case p.Finished():
			c.Watched = true
			col.Watched++
		case p.Position > 0:
			c.Progress = p.Fraction()
			if p.UpdatedAt.After(latest) {
				latest, inProgress = p.UpdatedAt, i
			}
		}
		if c.TMDBID == tmdbID {
			col.Part = i + 1
		}
	}
	col.Count = len(col.Parts)
	col.Label = filmSeriesLabel(col.Part, col.Count, col.Watched, outCount(col.Parts))

	// Continue: the film part way through; or the first one not watched
	// after the last one watched; or, with gaps before that, the first one
	// not watched. Nothing once every film that's out has been seen.
	pick := inProgress
	if pick < 0 {
		last := -1
		for i, c := range col.Parts {
			if c.Watched {
				last = i
			}
		}
		pick = firstUnwatched(col.Parts, last+1)
		if pick < 0 {
			pick = firstUnwatched(col.Parts, 0)
		}
	}
	if pick < 0 {
		return
	}
	next := col.Parts[pick]
	col.Continue = &next
	switch {
	case next.Progress > 0:
		col.ContinueLabel = fmt.Sprintf("Resume Part %d", next.Part)
	case col.Watched == 0:
		col.ContinueLabel = "Start with Part 1"
		if next.Part != 1 {
			col.ContinueLabel = fmt.Sprintf("Start with Part %d", next.Part)
		}
	default:
		col.ContinueLabel = fmt.Sprintf("Continue with Part %d", next.Part)
	}
}

// markUnreleased marks the series' films whose release date hasn't come
// (or isn't known) as not out, whatever else is known about them.
func markUnreleased(cards []watchCard, films []metadata.Movie) {
	for i := range cards {
		if !released(films, cards[i].TMDBID) {
			cards[i].Soon = true
		}
	}
}

func firstUnwatched(parts []watchCard, from int) int {
	for i := from; i < len(parts); i++ {
		if !parts[i].Watched && !parts[i].Soon {
			return i
		}
	}
	return -1
}

func outCount(parts []watchCard) int {
	n := 0
	for _, c := range parts {
		if !c.Soon {
			n++
		}
	}
	return n
}

// filmSeriesLabel is "Part 2 of 5 · 3 watched" (part 0: the series page, no
// film of its own: "5 films · 3 watched").
func filmSeriesLabel(part, count, watched, out int) string {
	l := fmt.Sprintf("%d films", count)
	if part > 0 {
		l = fmt.Sprintf("Part %d of %d", part, count)
	}
	switch {
	case watched > 0 && watched >= out:
		l += " · all watched"
	case watched > 0:
		l += fmt.Sprintf(" · %d watched", watched)
	}
	return l
}

// nextInSeries is, for a film finished lately, the film to watch after it
// in its series, for Continue Watching ("Up next · Part 3 of 5"); false
// when it isn't in a series, the next one isn't out, or it was watched or
// started already (it's on the row by itself then).
func (s *Server) nextInSeries(ctx context.Context, pid int64, p watch.Progress) (watchCard, bool) {
	tm := s.TMDB()
	if tm == nil || !tm.HasAPIKey() {
		return watchCard{}, false
	}
	d, err := tm.GetMovieDetail(ctx, p.TMDBID)
	if err != nil || d.BelongsToCollection == nil || d.BelongsToCollection.ID <= 0 {
		return watchCard{}, false
	}
	col, err := tm.GetCollection(ctx, d.BelongsToCollection.ID)
	if err != nil || len(col.Parts) < 2 {
		return watchCard{}, false
	}
	parts := movieCards(col.Parts)
	at := -1
	for i, c := range parts {
		if c.TMDBID == p.TMDBID {
			at = i
		}
	}
	if at < 0 || at+1 >= len(parts) {
		return watchCard{}, false
	}
	next := parts[at+1]
	if !released(col.Parts, next.TMDBID) {
		return watchCard{}, false
	}
	if _, seen := s.WatchRepo.MovieProgress(pid, []int{next.TMDBID})[next.TMDBID]; seen {
		return watchCard{}, false
	}
	next.Part = at + 2
	next.EpisodeTitle = fmt.Sprintf("Up next · Part %d of %d", at+2, len(parts))
	return next, true
}

// released: the film has a release date that has come (TMDB's date; the
// title page says more about where it's streaming).
func released(parts []metadata.Movie, id int) bool {
	for _, m := range parts {
		if m.TMDBID == id {
			return aired(m.ReleaseDate)
		}
	}
	return false
}
