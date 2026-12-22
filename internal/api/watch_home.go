package api

import (
	"context"
	"log/slog"
	"slices"
	"strings"
	"sync"
	"time"

	"github.com/jhipsman/cueapp/internal/watch"
)

const homeFirstTiles = 6

// resumeSnapshot only uses data already saved for this unrestricted profile.
// Finished episodes need a season lookup to determine what comes next, and
// unknown titles stay quiet until their metadata arrives in the full Home.
func resumeSnapshot(recent []watch.Progress, marks watch.Marks) watchRow {
	row := watchRow{Key: "continue", Title: "Continue watching"}
	for _, p := range recent {
		if p.Position <= 0 || p.Finished() || hiddenProgress(p, marks) {
			continue
		}
		if _, down := marks.Has(p.Kind, p.TMDBID, watch.MarkDown); down {
			continue
		}
		c := progressCard(p)
		c.Progress = p.Fraction()
		q, known := quietKnown.Load(quietKey(p.Kind, p.TMDBID))
		c.Quiet = !known || q.(bool)
		row.Items = append(row.Items, c)
		if len(row.Items) == homeFirstTiles {
			break
		}
	}
	return row
}

// loadWatchHome builds each row once. The handler can publish resumable
// titles immediately, then a leading shelf as soon as its details are ready.
// All workers finish before we return.
func (s *Server) loadWatchHome(ctx context.Context, prof watch.Profile, marks watch.Marks, first func(watchHome) error) (watchHome, error) {
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	// All three personalized rows use the same history and marks. Keep the
	// original 20, 30 and 40 title windows without scanning progress thrice.
	recent, err := s.WatchRepo.Recent(prof.ID, 40)
	if err != nil {
		slog.Warn("watch: recent progress", "err", err)
	}
	history := recent[:min(20, len(recent))]
	var resume watchRow
	if first != nil && prof.MaxRating == "" {
		resume = resumeSnapshot(history, marks)
		if len(resume.Items) > 0 {
			if err := first(watchHome{Partial: true, Rows: []watchRow{resume}}); err != nil {
				return watchHome{}, err
			}
		}
	}
	saved, err := s.WatchRepo.List(prof.ID)
	if err != nil {
		slog.Warn("watch: my list", "err", err)
	}
	tm := s.TMDB()
	young := kidsProfile(prof.MaxRating)
	catalog := watchShelves
	if young {
		catalog = kidsShelves
	}
	shelves := make([]watchRow, len(catalog))
	var cont, newEps, outNow, list watchRow
	var pinnedCols, otherCols []watchRow
	var because []watchRow
	var top []topList

	// Let the first six tiles through without waiting for every other title's
	// details. Process disjoint slices so a snapshot never sees later edits.
	ready := make(chan watchRow, 3)
	slots := make(chan struct{}, 3)
	prepare := func(row watchRow, leading, discover bool) watchRow {
		if leading && first != nil && len(row.Items) > 0 {
			n := min(homeFirstTiles, len(row.Items))
			head := row
			head.Items = row.Items[:n:n]
			head = s.filterHomeRow(ctx, prof, marks, head, discover)
			if len(head.Items) > 0 {
				ready <- head
			}
			if n == len(row.Items) {
				return head
			}
			row.Items = row.Items[n:]
			row = s.filterHomeRow(ctx, prof, marks, row, discover)
			if len(head.Items) == 0 && len(row.Items) > 0 {
				ready <- row
			}
			row.Items = append(head.Items, row.Items...)
			return row
		}
		return s.filterHomeRow(ctx, prof, marks, row, discover)
	}

	var wg sync.WaitGroup
	wg.Go(func() {
		raw := s.continueWatchingFrom(ctx, prof.ID, history, marks)
		// New episodes depends on the original set of shows in progress,
		// independent of enrichment and filtering of the visible row.
		inProgress := slices.Clone(raw)
		wg.Go(func() {
			items := s.newEpisodesFrom(ctx, recent[:min(30, len(recent))], saved, marks, inProgress)
			newEps = prepare(watchRow{Key: "new-episodes", Title: "New episodes", Items: items}, false, false)
		})
		cont = prepare(watchRow{Key: "continue", Title: "Continue watching", Items: raw}, len(resume.Items) == 0, false)
		cont = s.nudgeContinue(prof.ID, history, cont)
	})
	for i, sh := range catalog {
		wg.Go(func() {
			// Each row can run several detail requests. Reserve capacity for
			// the two leading shelves and bound concurrent lower shelves.
			leading := i < 2
			if !leading {
				select {
				case slots <- struct{}{}:
					defer func() { <-slots }()
				case <-ctx.Done():
					return
				}
			}
			items, err := sh.load(ctx, tm)
			if err != nil {
				if ctx.Err() == nil {
					slog.Info("watch: home row", "row", sh.key, "err", err)
				}
				return
			}
			shelves[i] = prepare(watchRow{Key: sh.key, Title: sh.title, Items: items}, leading, !young)
		})
	}
	wg.Go(func() {
		out, _ := s.remindedCards(ctx, prof.ID)
		out = append(s.readyEpisodeCards(ctx, prof.ID), out...)
		outNow = prepare(watchRow{Key: "out-now", Title: "Out now: you asked to be told", Items: out}, false, false)
	})
	wg.Go(func() {
		pinnedCols, otherCols = s.collectionRows(ctx, prof)
		for i, row := range pinnedCols {
			pinnedCols[i] = prepare(row, false, false)
		}
		for i, row := range otherCols {
			otherCols[i] = prepare(row, false, false)
		}
	})
	wg.Go(func() {
		items := savedCards(saved)
		s.markSoon(ctx, items)
		list = prepare(watchRow{Key: "my-list", Title: "My List", Items: items}, false, false)
	})
	if !young {
		wg.Go(func() {
			// Recommendations sort their copy of history by thumbs up.
			because = s.becauseYouWatched(ctx, slices.Clone(recent), marks)
			for i, row := range because {
				because[i] = prepare(row, false, false)
			}
		})
		wg.Go(func() {
			top = s.homeTop10(ctx, prof, marks, s.top10(ctx, tm))
		})
	}

	go func() {
		wg.Wait()
		close(ready)
	}()
	var firstErr error
	var chosenHero *watchCard
	sent := false
	for row := range ready {
		if !sent {
			sent = true
			row.Items = row.Items[:min(homeFirstTiles, len(row.Items))]
			initial := watchHome{Partial: true}
			if len(resume.Items) > 0 {
				initial.Rows = append(initial.Rows, resume)
			}
			initial.Rows = append(initial.Rows, row)
			initial.Hero = homeHero(initial.Rows)
			chosenHero = initial.Hero
			if firstErr = first(initial); firstErr != nil {
				cancel()
			}
		}
	}
	if firstErr != nil {
		return watchHome{}, firstErr
	}

	home := watchHome{Rows: []watchRow{}, Top10: top}
	add := func(row watchRow) {
		if len(row.Items) > 0 {
			home.Rows = append(home.Rows, row)
		}
	}
	add(outNow)
	// Collections pinned to the top come before everything else of yours.
	for _, row := range pinnedCols {
		add(row)
	}
	add(cont)
	add(newEps)
	add(list)
	for _, row := range otherCols {
		add(row)
	}
	for i, row := range shelves {
		if i == 1 && len(because) > 0 {
			add(because[0])
		}
		if i == 4 && len(because) > 1 {
			add(because[1])
		}
		add(row)
	}
	// Each early shelf is a filtered prefix of its final row. Keep the
	// same Play target even if a higher-priority shelf arrived later.
	home.Hero = chosenHero
	if home.Hero == nil {
		home.Hero = homeHero(home.Rows)
	}
	return home, nil
}

// filterHomeRow applies the same rules before the first paint and the final
// response. An unknown quiet status is never permission to promote a title.
func (s *Server) filterHomeRow(ctx context.Context, prof watch.Profile, marks watch.Marks, row watchRow, discover bool) watchRow {
	picked := row.Key == "my-list" || strings.HasPrefix(row.Key, "collection-")
	if !picked && len(marks) > 0 {
		row.Items = slices.DeleteFunc(row.Items, func(c watchCard) bool {
			_, down := marks.Has(c.Kind, c.TMDBID, watch.MarkDown)
			return down
		})
	}
	if discover {
		s.markSoon(ctx, row.Items)
		row.Items = outOnly(row.Items)
	}
	row.Items = s.ageFiltered(ctx, prof, row.Items)
	s.markQuiet(ctx, []watchRow{row})
	for i, c := range row.Items {
		q, known := quietKnown.Load(quietKey(c.Kind, c.TMDBID))
		row.Items[i].Quiet = c.Quiet || !known || q.(bool)
	}
	if kidsProfile(prof.MaxRating) && row.Key != "continue" && !picked && row.Key != "new-episodes" {
		row.Items = slices.DeleteFunc(row.Items, func(c watchCard) bool { return c.Quiet })
	}
	return row
}

// Home has three Top 10 lists per service. The Movies and Shows tabs read
// their own lists directly, so apply the profile's limits to those too.
func (s *Server) homeTop10(ctx context.Context, prof watch.Profile, marks watch.Marks, lists []topList) []topList {
	if prof.MaxRating == "" && len(marks) == 0 {
		return lists
	}
	var unique []watchCard
	allowed := map[string]bool{}
	for _, l := range lists {
		for _, items := range [][]watchCard{l.Items, l.Movies, l.Shows} {
			for _, c := range items {
				key := watch.Key(c.Kind, c.TMDBID)
				if _, seen := allowed[key]; seen {
					continue
				}
				allowed[key] = false
				if _, down := marks.Has(c.Kind, c.TMDBID, watch.MarkDown); !down {
					unique = append(unique, c)
				}
			}
		}
	}
	for _, c := range s.ageFiltered(ctx, prof, unique) {
		allowed[watch.Key(c.Kind, c.TMDBID)] = true
	}
	blocked := func(c watchCard) bool { return !allowed[watch.Key(c.Kind, c.TMDBID)] }
	kept := lists[:0]
	for _, l := range lists {
		l.Items = slices.DeleteFunc(l.Items, blocked)
		if len(l.Items) > 0 {
			l.Movies = slices.DeleteFunc(l.Movies, blocked)
			l.Shows = slices.DeleteFunc(l.Shows, blocked)
			kept = append(kept, l)
		}
	}
	return kept
}

// The banner changes through the day among the first five suitable titles.
func homeHero(rows []watchRow) *watchCard {
	for _, row := range rows {
		if row.Key != "trending-movies" && row.Key != "trending-tv" {
			continue
		}
		var withArt []watchCard
		for _, c := range row.Items {
			if c.BackdropURL != "" && c.Overview != "" && !c.Quiet {
				withArt = append(withArt, c)
			}
		}
		if len(withArt) > 0 {
			return &withArt[time.Now().Hour()%min(len(withArt), 5)]
		}
	}
	return nil
}
