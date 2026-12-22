package watch

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"time"
)

// ---- A profile's own collections ----

// CollectionView is a saved Library view: films or shows of a genre (0 for
// all), sorted ("popular", "newest", "rating"), films maybe under 90
// minutes. A collection with one fills itself.
type CollectionView struct {
	Kind  string `json:"kind"`
	Genre int    `json:"genre"`
	Sort  string `json:"sort,omitempty"`
	Short bool   `json:"short,omitempty"`
}

// Collection is one of a profile's collections.
type Collection struct {
	ID     int64
	Name   string
	View   *CollectionView // nil for one of picked titles
	OnHome bool
	Pinned bool
	// Count and Posters (the newest few) are of the picked titles.
	Count   int
	Posters []string
}

// ErrNoCollection: no such collection for this profile.
var ErrNoCollection = errors.New("no such collection")

// MaxCollections is how many collections a profile can have.
const MaxCollections = 50

// Collections is profileID's collections: pinned first, then oldest first.
func (r *Repo) Collections(profileID int64) ([]Collection, error) {
	rows, err := r.db.Query(`SELECT c.id, c.name, c.view, c.on_home, c.pinned,
		(SELECT COUNT(*) FROM collection_titles t WHERE t.collection_id = c.id)
		FROM collections c WHERE c.profile_id = ? ORDER BY c.pinned DESC, c.id`, profileID)
	if err != nil {
		return nil, fmt.Errorf("list collections: %w", err)
	}
	var out []Collection
	for rows.Next() {
		var c Collection
		var view string
		if err := rows.Scan(&c.ID, &c.Name, &view, &c.OnHome, &c.Pinned, &c.Count); err != nil {
			rows.Close()
			return nil, err
		}
		c.View = parseView(view)
		out = append(out, c)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return nil, err
	}
	for i := range out {
		if out[i].View != nil {
			continue
		}
		items, err := r.CollectionTitles(out[i].ID, 4)
		if err != nil {
			return nil, err
		}
		for _, it := range items {
			if it.PosterPath != "" {
				out[i].Posters = append(out[i].Posters, it.PosterPath)
			}
		}
	}
	return out, nil
}

func parseView(s string) *CollectionView {
	if s == "" {
		return nil
	}
	var v CollectionView
	if json.Unmarshal([]byte(s), &v) != nil || (v.Kind != KindMovie && v.Kind != KindTV) {
		return nil
	}
	return &v
}

// Collection is one of profileID's collections.
func (r *Repo) Collection(profileID, id int64) (Collection, error) {
	var c Collection
	var view string
	err := r.db.QueryRow(`SELECT id, name, view, on_home, pinned,
		(SELECT COUNT(*) FROM collection_titles t WHERE t.collection_id = collections.id)
		FROM collections WHERE id = ? AND profile_id = ?`, id, profileID).
		Scan(&c.ID, &c.Name, &view, &c.OnHome, &c.Pinned, &c.Count)
	if errors.Is(err, sql.ErrNoRows) {
		return c, ErrNoCollection
	}
	c.View = parseView(view)
	return c, err
}

// CreateCollection makes a collection (on Home from the start).
func (r *Repo) CreateCollection(profileID int64, name string, view *CollectionView) (Collection, error) {
	var n int
	_ = r.db.QueryRow(`SELECT COUNT(*) FROM collections WHERE profile_id = ?`, profileID).Scan(&n)
	if n >= MaxCollections {
		return Collection{}, fmt.Errorf("a profile can have %d collections", MaxCollections)
	}
	v := ""
	if view != nil {
		b, _ := json.Marshal(view)
		v = string(b)
	}
	res, err := r.db.Exec(`INSERT INTO collections (profile_id, name, view, on_home, pinned, created_at) VALUES (?, ?, ?, 1, 0, ?)`,
		profileID, name, v, time.Now().UTC().Format(time.RFC3339))
	if err != nil {
		return Collection{}, fmt.Errorf("make collection: %w", err)
	}
	id, _ := res.LastInsertId()
	return Collection{ID: id, Name: name, View: view, OnHome: true}, nil
}

// CollectionChange is what to change on a collection (nil leaves it).
type CollectionChange struct {
	Name   *string
	OnHome *bool
	Pinned *bool
}

// UpdateCollection renames, shows or hides on Home, or pins a collection.
func (r *Repo) UpdateCollection(profileID, id int64, ch CollectionChange) error {
	if _, err := r.Collection(profileID, id); err != nil {
		return err
	}
	set := func(col string, v any) error {
		_, err := r.db.Exec(`UPDATE collections SET `+col+` = ? WHERE id = ? AND profile_id = ?`, v, id, profileID)
		return err
	}
	if ch.Name != nil {
		if err := set("name", *ch.Name); err != nil {
			return err
		}
	}
	if ch.OnHome != nil {
		if err := set("on_home", *ch.OnHome); err != nil {
			return err
		}
	}
	if ch.Pinned != nil {
		if err := set("pinned", *ch.Pinned); err != nil {
			return err
		}
	}
	return nil
}

// DeleteCollection removes a collection and its titles.
func (r *Repo) DeleteCollection(profileID, id int64) error {
	res, err := r.db.Exec(`DELETE FROM collections WHERE id = ? AND profile_id = ?`, id, profileID)
	if err != nil {
		return err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return ErrNoCollection
	}
	return nil
}

// SetCollectionTitle puts a title in one of profileID's collections (or
// takes it out). Saved views fill themselves and take no titles.
func (r *Repo) SetCollectionTitle(profileID, id int64, it ListItem, on bool) error {
	c, err := r.Collection(profileID, id)
	if err != nil {
		return err
	}
	if !on {
		_, err := r.db.Exec(`DELETE FROM collection_titles WHERE collection_id = ? AND kind = ? AND tmdb_id = ?`, id, it.Kind, it.TMDBID)
		return err
	}
	if c.View != nil {
		return errors.New("a saved view fills itself")
	}
	_, err = r.db.Exec(`INSERT INTO collection_titles (collection_id, kind, tmdb_id, title, year, poster_path, backdrop_path, added_at)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?)
		ON CONFLICT (collection_id, kind, tmdb_id) DO UPDATE SET title = excluded.title, year = excluded.year,
			poster_path = excluded.poster_path, backdrop_path = excluded.backdrop_path`,
		id, it.Kind, it.TMDBID, it.Title, it.Year, it.PosterPath, it.BackdropPath, time.Now().UTC().Format(time.RFC3339Nano))
	return err
}

// CollectionTitles is a collection's titles, most recently added first
// (limit <= 0 for all).
func (r *Repo) CollectionTitles(id int64, limit int) ([]ListItem, error) {
	if limit <= 0 {
		limit = -1
	}
	rows, err := r.db.Query(`SELECT kind, tmdb_id, title, year, poster_path, backdrop_path, added_at FROM collection_titles
		WHERE collection_id = ? ORDER BY added_at DESC LIMIT ?`, id, limit)
	if err != nil {
		return nil, fmt.Errorf("list collection: %w", err)
	}
	defer rows.Close()
	var out []ListItem
	for rows.Next() {
		var it ListItem
		var at string
		if err := rows.Scan(&it.Kind, &it.TMDBID, &it.Title, &it.Year, &it.PosterPath, &it.BackdropPath, &at); err != nil {
			return nil, err
		}
		it.AddedAt, _ = time.Parse(time.RFC3339Nano, at)
		out = append(out, it)
	}
	return out, rows.Err()
}

// CollectionsWith is the ids of profileID's collections that have the title.
func (r *Repo) CollectionsWith(profileID int64, kind string, tmdbID int) map[int64]bool {
	out := map[int64]bool{}
	rows, err := r.db.Query(`SELECT t.collection_id FROM collection_titles t JOIN collections c ON c.id = t.collection_id
		WHERE c.profile_id = ? AND t.kind = ? AND t.tmdb_id = ?`, profileID, kind, tmdbID)
	if err != nil {
		return out
	}
	defer rows.Close()
	for rows.Next() {
		var id int64
		if rows.Scan(&id) == nil {
			out[id] = true
		}
	}
	return out
}
