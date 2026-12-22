package metadata

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"

	"github.com/jhipsman/cueapp/internal/netguard"
)

// A person's awards (Oscars, Golden Globes, Emmys...), won and nominated,
// from Wikidata: TMDB has none, and gives each person's Wikidata id.

const wikidataAPI = "https://www.wikidata.org/w/api.php"

// Award is one award a person won or was nominated for.
type Award struct {
	Name  string `json:"name"`           // "Academy Award for Best Actor"
	Year  int    `json:"year,omitempty"` // when it was given
	Work  string `json:"work,omitempty"` // the film or show it was for
	Won   bool   `json:"won"`
	Major string `json:"major,omitempty"` // "Oscar", "Golden Globe", "Emmy", "BAFTA", "SAG Award" or ""
}

// Awards is everything a person won and was nominated for, the big awards
// first, then the latest; Summary says it in a line ("Won 2 Oscars ·
// 14 wins · 40 nominations").
type Awards struct {
	Summary     string  `json:"summary,omitempty"`
	Wins        []Award `json:"wins"`
	Nominations []Award `json:"nominations"`
}

// SetWikidataBaseURL points awards at a test server.
func (c *Client) SetWikidataBaseURL(u string) { c.wikidataBase = u }

var wikidataID = regexp.MustCompile(`^Q[0-9]{1,12}$`)

// PersonAwards is the awards of the person with Wikidata id qid (kept a few
// minutes). A person with none listed has an empty Awards.
func (c *Client) PersonAwards(ctx context.Context, qid string) (Awards, error) {
	if !wikidataID.MatchString(qid) {
		return Awards{}, fmt.Errorf("not a Wikidata id: %q", qid)
	}
	if v, ok := c.awards.get(qid); ok {
		return v.(Awards), nil
	}
	var page struct {
		Entities map[string]struct {
			Claims map[string][]wdClaim `json:"claims"`
		} `json:"entities"`
	}
	if err := c.wikidata(ctx, url.Values{"ids": {qid}, "props": {"claims"}}, &page); err != nil {
		return Awards{}, err
	}
	claims := page.Entities[qid].Claims
	type raw struct {
		award, work string
		year        int
		won         bool
	}
	var all []raw
	ids := map[string]bool{}
	for prop, won := range map[string]bool{"P166": true, "P1411": false} {
		for _, cl := range claims[prop] {
			award := cl.Mainsnak.entity()
			if award == "" || cl.Rank == "deprecated" {
				continue
			}
			r := raw{award: award, won: won}
			for _, q := range cl.Qualifiers["P585"] { // point in time
				r.year = q.year()
			}
			for _, q := range cl.Qualifiers["P1686"] { // for work
				r.work = q.entity()
			}
			ids[r.award] = true
			if r.work != "" {
				ids[r.work] = true
			}
			all = append(all, r)
		}
	}
	labels, err := c.wikidataLabels(ctx, ids)
	if err != nil {
		return Awards{}, err
	}
	out := Awards{Wins: []Award{}, Nominations: []Award{}}
	seen := map[string]bool{}
	for _, r := range all {
		name := labels[r.award]
		if name == "" {
			continue
		}
		a := Award{Name: name, Year: r.year, Work: labels[r.work], Won: r.won, Major: majorAward(name)}
		key := fmt.Sprintf("%s|%d|%s", a.Name, a.Year, a.Work)
		if r.won {
			out.Wins = append(out.Wins, a)
			seen[key] = true
		}
	}
	// A nomination that was then won is listed once, as a win.
	for _, r := range all {
		name := labels[r.award]
		if r.won || name == "" {
			continue
		}
		a := Award{Name: name, Year: r.year, Work: labels[r.work], Major: majorAward(name)}
		key := fmt.Sprintf("%s|%d|%s", a.Name, a.Year, a.Work)
		if seen[key] {
			continue
		}
		seen[key] = true
		out.Nominations = append(out.Nominations, a)
	}
	for _, list := range [][]Award{out.Wins, out.Nominations} {
		sort.SliceStable(list, func(i, j int) bool {
			if (list[i].Major != "") != (list[j].Major != "") {
				return list[i].Major != ""
			}
			return list[i].Year > list[j].Year
		})
	}
	out.Summary = awardsSummary(out)
	c.awards.put(qid, out)
	return out, nil
}

// majorAward names the big screen awards, for the summary and the badges.
func majorAward(name string) string {
	n := strings.ToLower(name)
	switch {
	case strings.HasPrefix(n, "academy award"):
		return "Oscar"
	case strings.HasPrefix(n, "golden globe"):
		return "Golden Globe"
	case strings.Contains(n, "emmy award"):
		return "Emmy"
	case strings.HasPrefix(n, "bafta") || strings.HasPrefix(n, "british academy film award") || strings.HasPrefix(n, "british academy television award"):
		return "BAFTA"
	case strings.HasPrefix(n, "screen actors guild award"):
		return "SAG Award"
	}
	return ""
}

// awardsSummary: "Won 2 Oscars and 1 Golden Globe · 14 wins · 40
// nominations"; "Oscar nominee · 3 nominations" when the big ones weren't won.
func awardsSummary(a Awards) string {
	if len(a.Wins) == 0 && len(a.Nominations) == 0 {
		return ""
	}
	order := []string{"Oscar", "Emmy", "Golden Globe", "BAFTA", "SAG Award"}
	won := map[string]int{}
	for _, w := range a.Wins {
		won[w.Major]++
	}
	var big []string
	for _, m := range order {
		if n := won[m]; n > 0 {
			name := m
			if n > 1 {
				name += "s"
			}
			big = append(big, fmt.Sprintf("%d %s", n, name))
		}
	}
	var parts []string
	switch len(big) {
	case 0:
		for _, m := range order {
			for _, n := range a.Nominations {
				if n.Major == m {
					parts = append(parts, m+" nominee")
					break
				}
			}
			if len(parts) > 0 {
				break
			}
		}
	case 1:
		parts = append(parts, "Won "+big[0])
	default:
		parts = append(parts, "Won "+strings.Join(big[:len(big)-1], ", ")+" and "+big[len(big)-1])
	}
	if n := len(a.Wins); n > 0 {
		parts = append(parts, plural(n, "win"))
	}
	if n := len(a.Nominations); n > 0 {
		parts = append(parts, plural(n, "nomination"))
	}
	return strings.Join(parts, " · ")
}

func plural(n int, word string) string {
	if n == 1 {
		return "1 " + word
	}
	return strconv.Itoa(n) + " " + word + "s"
}

// wikidataLabels is the English name of each id, 50 at a time.
func (c *Client) wikidataLabels(ctx context.Context, ids map[string]bool) (map[string]string, error) {
	list := make([]string, 0, len(ids))
	for id := range ids {
		list = append(list, id)
	}
	sort.Strings(list)
	out := map[string]string{}
	for len(list) > 0 {
		batch := list[:min(50, len(list))]
		list = list[len(batch):]
		var page struct {
			Entities map[string]struct {
				Labels map[string]struct {
					Value string `json:"value"`
				} `json:"labels"`
			} `json:"entities"`
		}
		if err := c.wikidata(ctx, url.Values{"ids": {strings.Join(batch, "|")}, "props": {"labels"}, "languages": {"en"}}, &page); err != nil {
			return nil, err
		}
		for id, e := range page.Entities {
			out[id] = e.Labels["en"].Value
		}
	}
	return out, nil
}

func (c *Client) wikidata(ctx context.Context, q url.Values, out any) error {
	base := c.wikidataBase
	if base == "" {
		base = wikidataAPI
	}
	q.Set("action", "wbgetentities")
	q.Set("format", "json")
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, base+"?"+q.Encode(), nil)
	if err != nil {
		return fmt.Errorf("build wikidata request: %w", netguard.CleanError(err))
	}
	// Wikimedia asks every client to say who it is.
	req.Header.Set("User-Agent", "Cue ( https://github.com/jhipsman/cueapp )")
	client := c.httpClient
	if client == nil {
		client = &http.Client{Timeout: 10 * time.Second}
	}
	resp, err := client.Do(req)
	if err != nil {
		return fmt.Errorf("wikidata: %w", netguard.CleanError(err))
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("wikidata: HTTP %d", resp.StatusCode)
	}
	return json.NewDecoder(io.LimitReader(resp.Body, maxAPIResponse)).Decode(out)
}

// Wikidata's statements, as much of them as awards need.
type wdClaim struct {
	Rank       string              `json:"rank"`
	Mainsnak   wdSnak              `json:"mainsnak"`
	Qualifiers map[string][]wdSnak `json:"qualifiers"`
}

type wdSnak struct {
	DataValue struct {
		Value json.RawMessage `json:"value"`
	} `json:"datavalue"`
}

func (s wdSnak) entity() string {
	var v struct {
		ID string `json:"id"`
	}
	if json.Unmarshal(s.DataValue.Value, &v) != nil || !wikidataID.MatchString(v.ID) {
		return ""
	}
	return v.ID
}

func (s wdSnak) year() int {
	var v struct {
		Time string `json:"time"` // "+2014-03-02T00:00:00Z"
	}
	if json.Unmarshal(s.DataValue.Value, &v) != nil || len(v.Time) < 5 {
		return 0
	}
	y, _ := strconv.Atoi(strings.TrimPrefix(v.Time, "+")[:4])
	return y
}
