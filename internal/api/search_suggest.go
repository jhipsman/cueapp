package api

import (
	"context"
	"slices"

	"github.com/jhipsman/cueapp/internal/metadata"
	"github.com/jhipsman/cueapp/internal/watch"
)

// What Search shows before anything's typed, and beside what's found, as the
// streaming apps do: titles picked for the profile, and more like the title
// a search names.

const suggestMax = 24

// searchSuggestions is the row Search opens on: titles like ones the
// profile watched or liked lately, then what everyone's watching this week,
// films and shows taking turns. Nothing already watched, nothing given a
// thumbs down, nothing past the profile's age limit.
func (s *Server) searchSuggestions(ctx context.Context, prof watch.Profile, hasProf bool) watchRow {
	tm := s.TMDB()
	row := watchRow{Key: "recommended", Title: "Popular right now"}
	if tm == nil || !tm.HasAPIKey() {
		return row
	}
	var (
		recent []watch.Progress
		marks  watch.Marks
	)
	young := kidsProfile(prof.MaxRating)
	if hasProf {
		recent, _ = s.WatchRepo.Recent(prof.ID, 40)
		marks, _ = s.WatchRepo.Marks(prof.ID)
	}
	seen := map[string]bool{}
	for _, p := range recent {
		seen[watch.Key(p.Kind, p.TMDBID)] = true
	}
	var picks []watchCard
	take := func(cards []watchCard) {
		for _, c := range cards {
			if k := watch.Key(c.Kind, c.TMDBID); !seen[k] {
				seen[k] = true
				picks = append(picks, c)
			}
		}
	}
	if hasProf && !young {
		because := s.becauseYouWatched(ctx, slices.Clone(recent), marks)
		lists := make([][]watchCard, len(because))
		for i, r := range because {
			lists[i] = r.Items
		}
		// A few of each, so one title doesn't fill the row.
		var mixed []watchCard
		for _, l := range lists {
			mixed = interleave(mixed, l[:min(8, len(l))], suggestMax)
		}
		take(mixed)
		if len(picks) > 0 {
			row.Title = "Recommended for you"
		}
	}
	catalog := watchShelves[:2] // trending films, trending shows
	if young {
		catalog = kidsShelves[:min(2, len(kidsShelves))]
	}
	var shelves [2][]watchCard
	for i, sh := range catalog {
		items, err := sh.load(ctx, tm)
		if err == nil {
			shelves[i] = items
		}
	}
	take(interleave(shelves[0], shelves[1], suggestMax*2))
	row.Items = picks
	row = s.filterHomeRow(ctx, prof, marks, row, !young)
	row.Items = row.Items[:min(suggestMax, len(row.Items))]
	return row
}

// moreLike is the row beside a search that names a title: what people who
// liked it also liked (else what's like it), as the streaming apps show
// after their best match. Titles already found are left out.
func (s *Server) moreLike(ctx context.Context, lead watchCard, found []watchCard) watchRow {
	row := watchRow{Key: "related", Title: "More like " + lead.Title}
	tm := s.TMDB()
	if tm == nil || !tm.HasAPIKey() {
		return row
	}
	have := map[string]bool{}
	for _, c := range found {
		have[watch.Key(c.Kind, c.TMDBID)] = true
	}
	for _, related := range []string{metadata.RelatedRecommended, metadata.RelatedSimilar} {
		var cards []watchCard
		if lead.Kind == watch.KindTV {
			ss, err := tm.RelatedShows(ctx, lead.TMDBID, related)
			if err != nil {
				continue
			}
			cards = showCards(ss)
		} else {
			ms, err := tm.RelatedMovies(ctx, lead.TMDBID, related)
			if err != nil {
				continue
			}
			cards = movieCards(ms)
		}
		row.Items = slices.DeleteFunc(cards, func(c watchCard) bool { return have[watch.Key(c.Kind, c.TMDBID)] })
		if len(row.Items) >= 4 {
			row.Items = row.Items[:min(searchRowMax, len(row.Items))]
			return row
		}
	}
	row.Items = nil
	return row
}
