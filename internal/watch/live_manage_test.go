package watch_test

import (
	"path/filepath"
	"reflect"
	"testing"

	"github.com/jhipsman/cueapp/internal/store"
	"github.com/jhipsman/cueapp/internal/watch"
)

func TestLiveHiddenAndFavoriteOrder(t *testing.T) {
	db, err := store.Open(filepath.Join(t.TempDir(), "app.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	if _, err := db.Exec(`INSERT INTO users (id, username, password_hash) VALUES (1, 'a', 'x')`); err != nil {
		t.Fatal(err)
	}
	r := watch.NewRepo(db)
	p, _ := r.Profiles(1, "A")
	pid := p[0].ID

	for _, id := range []string{"a", "b", "c"} {
		if err := r.SetLiveFavorite(pid, id, true); err != nil {
			t.Fatal(err)
		}
	}
	if got, _ := r.LiveFavoriteOrder(pid); !reflect.DeepEqual(got, []string{"a", "b", "c"}) {
		t.Fatalf("order after starring: %v", got)
	}
	// Moved: c first; b left out keeps its place after the ones named; x isn't a favorite.
	if err := r.SetLiveFavoriteOrder(pid, []string{"c", "a", "x"}); err != nil {
		t.Fatal(err)
	}
	if got, _ := r.LiveFavoriteOrder(pid); !reflect.DeepEqual(got, []string{"c", "a", "b"}) {
		t.Fatalf("order after moving: %v", got)
	}
	// A new favorite goes last.
	_ = r.SetLiveFavorite(pid, "d", true)
	if got, _ := r.LiveFavoriteOrder(pid); !reflect.DeepEqual(got, []string{"c", "a", "b", "d"}) {
		t.Fatalf("order after a new one: %v", got)
	}

	if err := r.SetLiveHidden(pid, "z", true); err != nil {
		t.Fatal(err)
	}
	_ = r.SetLiveHidden(pid, "z", true) // again: no error, no duplicate
	if h, _ := r.LiveHidden(pid); !h["z"] || len(h) != 1 {
		t.Fatalf("hidden %v", h)
	}
	_ = r.SetLiveHidden(pid, "z", false)
	if h, _ := r.LiveHidden(pid); len(h) != 0 {
		t.Fatalf("hidden after showing again %v", h)
	}
}
