package metadata

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestPersonAwards(t *testing.T) {
	claim := func(award, year, work string) map[string]any {
		c := map[string]any{"rank": "normal", "mainsnak": map[string]any{"datavalue": map[string]any{"value": map[string]any{"id": award}}},
			"qualifiers": map[string]any{}}
		q := c["qualifiers"].(map[string]any)
		if year != "" {
			q["P585"] = []any{map[string]any{"datavalue": map[string]any{"value": map[string]any{"time": "+" + year + "-03-02T00:00:00Z"}}}}
		}
		if work != "" {
			q["P1686"] = []any{map[string]any{"datavalue": map[string]any{"value": map[string]any{"id": work}}}}
		}
		return c
	}
	labels := map[string]string{"Q1": "Academy Award for Best Actor", "Q2": "Golden Globe Award for Best Actor", "Q3": "Saturn Award",
		"Q10": "The Film", "Q11": "Other Film"}
	asked := 0
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		asked++
		if r.Header.Get("User-Agent") == "" {
			t.Error("no User-Agent")
		}
		q := r.URL.Query()
		out := map[string]any{}
		if q.Get("props") == "claims" {
			out["Q5"] = map[string]any{"claims": map[string]any{
				"P166":  []any{claim("Q1", "2014", "Q10"), claim("Q3", "2009", "")},
				"P1411": []any{claim("Q1", "2014", "Q10"), claim("Q1", "2010", "Q11"), claim("Q2", "2014", "Q10")},
			}}
		} else {
			for _, id := range strings.Split(q.Get("ids"), "|") {
				out[id] = map[string]any{"labels": map[string]any{"en": map[string]any{"value": labels[id]}}}
			}
		}
		_ = json.NewEncoder(w).Encode(map[string]any{"entities": out})
	}))
	defer srv.Close()
	c := New("k")
	c.SetWikidataBaseURL(srv.URL)
	a, err := c.PersonAwards(context.Background(), "Q5")
	if err != nil {
		t.Fatal(err)
	}
	if len(a.Wins) != 2 || a.Wins[0].Major != "Oscar" || a.Wins[0].Work != "The Film" || a.Wins[0].Year != 2014 || !a.Wins[0].Won {
		t.Fatalf("wins = %+v", a.Wins)
	}
	// The 2014 Oscar nomination was won: listed once, as a win.
	if len(a.Nominations) != 2 || a.Nominations[0].Year != 2014 || a.Nominations[0].Major != "Golden Globe" {
		t.Fatalf("nominations = %+v", a.Nominations)
	}
	if a.Summary != "Won 1 Oscar · 2 wins · 2 nominations" {
		t.Fatalf("summary = %q", a.Summary)
	}
	before := asked
	if _, err := c.PersonAwards(context.Background(), "Q5"); err != nil || asked != before {
		t.Fatalf("not kept: asked %d more", asked-before)
	}
	if _, err := c.PersonAwards(context.Background(), "Q5|Q6"); err == nil {
		t.Fatal("a bad id was asked for")
	}
}

func TestAwardsSummaryNominee(t *testing.T) {
	a := Awards{Nominations: []Award{{Name: "Primetime Emmy Award for Outstanding Lead Actor", Major: "Emmy"}, {Name: "x"}}}
	if s := awardsSummary(a); s != "Emmy nominee · 2 nominations" {
		t.Fatalf("summary = %q", s)
	}
}
