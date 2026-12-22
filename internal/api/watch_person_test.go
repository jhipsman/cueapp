package api

import (
	"testing"
	"time"

	"github.com/jhipsman/cueapp/internal/metadata"
)

// Every role, newest first: what's announced on top, both acting in and
// directing one film once, and no appearances as themselves.
func TestPersonRoles(t *testing.T) {
	p := &metadata.Person{}
	p.Credits.Cast = []metadata.PersonCredit{
		{MediaType: "movie", ID: 1, Title: "Old", ReleaseDate: "1999-05-01", Character: "Kid", PosterPath: "/a.jpg"},
		{MediaType: "movie", ID: 2, Title: "Theirs", ReleaseDate: "2020-01-01", Character: "Lead"},
		{MediaType: "tv", ID: 3, Name: "Talk", FirstAirDate: "2010-01-01", Character: "Self"},
		{MediaType: "movie", ID: 4, Title: "Next", Character: "Hero"},
		{MediaType: "movie", ID: 5, Title: "Adult", ReleaseDate: "2005-01-01", Adult: true},
		{MediaType: "tv", ID: 6, Name: "Show", FirstAirDate: "2027-06-01", Character: "Doc"},
	}
	p.Credits.Crew = []metadata.PersonCredit{
		{MediaType: "movie", ID: 2, Title: "Theirs", ReleaseDate: "2020-01-01", Job: "Director"},
		{MediaType: "movie", ID: 7, Title: "Behind", ReleaseDate: "2015-01-01", Job: "Writer"},
		{MediaType: "movie", ID: 8, Title: "Lit", ReleaseDate: "2016-01-01", Job: "Gaffer"},
	}
	got := personRoles(p, time.Date(2026, 12, 21, 0, 0, 0, 0, time.UTC))
	want := []struct {
		id   int
		part string
		soon bool
	}{{4, "Hero", true}, {6, "Doc", true}, {2, "Lead · Director", false}, {7, "Writer", false}, {1, "Kid", false}}
	if len(got) != len(want) {
		t.Fatalf("roles = %+v", got)
	}
	for i, w := range want {
		if got[i].TMDBID != w.id || got[i].EpisodeTitle != w.part || got[i].Soon != w.soon {
			t.Fatalf("role %d = %+v; want %+v", i, got[i], w)
		}
	}
}
