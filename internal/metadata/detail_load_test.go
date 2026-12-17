package metadata

import (
	"context"
	"errors"
	"io"
	"net/http"
	"strings"
	"sync/atomic"
	"testing"
	"testing/synctest"
)

type detailTransport func(*http.Request) (*http.Response, error)

func (f detailTransport) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }

func detailReply(status int, body string) (*http.Response, error) {
	return &http.Response{StatusCode: status, Body: io.NopCloser(strings.NewReader(body))}, nil
}

func TestDetailSharedUntilLastReader(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		var movies, shows atomic.Int32
		release := make(chan struct{})
		c := NewWithBaseURL("test", "http://127.0.0.1")
		c.httpClient.Transport = detailTransport(func(r *http.Request) (*http.Response, error) {
			if r.URL.Path == "/movie/1" {
				movies.Add(1)
			} else {
				shows.Add(1)
			}
			select {
			case <-r.Context().Done():
				return nil, r.Context().Err()
			case <-release:
				return detailReply(200, `{"id":1,"title":"Film","name":"Show"}`)
			}
		})
		ctx, cancel := context.WithCancel(t.Context())
		first := make(chan error, 1)
		go func() { _, err := c.GetMovieDetail(ctx, 1); first <- err }()
		synctest.Wait()
		other := c.WithAPIKey("other")
		other.httpClient.Transport = detailTransport(func(*http.Request) (*http.Response, error) {
			return detailReply(200, `{"title":"Other"}`)
		})
		if d, err := other.GetMovieDetail(t.Context(), 1); err != nil || d.Title != "Other" {
			t.Fatalf("second client = %v, %v", d, err)
		}
		for range 8 {
			go func() {
				d, err := c.GetMovieDetail(t.Context(), 1)
				if err != nil || d.Title != "Film" {
					t.Errorf("shared film = %v, %v", d, err)
				}
			}()
			go func() {
				d, err := c.GetShowFull(t.Context(), 1)
				if err != nil || d.Name != "Show" {
					t.Errorf("shared show = %v, %v", d, err)
				}
			}()
		}
		synctest.Wait()
		cancel()
		if err := <-first; !errors.Is(err, context.Canceled) {
			t.Errorf("first reader = %v", err)
		}
		close(release)
		synctest.Wait()
		if _, err := c.GetMovieDetail(t.Context(), 1); err != nil {
			t.Fatal(err)
		}
		if movies.Load() != 1 || shows.Load() != 1 {
			t.Errorf("requests: movie=%d show=%d", movies.Load(), shows.Load())
		}
	})
}

func TestDetailCanceledAndFailedLoadsCanRetry(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		c := NewWithBaseURL("test", "http://127.0.0.1")
		var calls atomic.Int32
		late := make(chan struct{})
		c.httpClient.Transport = detailTransport(func(r *http.Request) (*http.Response, error) {
			switch calls.Add(1) {
			case 1:
				<-r.Context().Done()
				<-late
				return detailReply(200, `{"name":"Stale"}`)
			case 2:
				return detailReply(503, "")
			}
			return detailReply(200, `{"name":"Fresh"}`)
		})
		ctx, cancel := context.WithCancel(t.Context())
		go func() {
			if _, err := c.GetShowFull(ctx, 1); !errors.Is(err, context.Canceled) {
				t.Errorf("canceled reader = %v", err)
			}
		}()
		synctest.Wait()
		cancel()
		synctest.Wait()
		if _, err := c.GetShowFull(t.Context(), 1); err == nil {
			t.Error("expected 503")
		}
		if _, err := c.GetShowFull(t.Context(), 1); err != nil {
			t.Fatal(err)
		}
		close(late)
		synctest.Wait()
		if d, err := c.GetShowFull(t.Context(), 1); err != nil || d.Name != "Fresh" || calls.Load() != 3 {
			t.Errorf("cached retry = %v, %v after %d requests", d, err, calls.Load())
		}
	})
}

func TestDetailOutstandingBound(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		c := NewWithBaseURL("test", "http://127.0.0.1")
		var started, stopped atomic.Int32
		release := make(chan struct{})
		c.httpClient.Transport = detailTransport(func(r *http.Request) (*http.Response, error) {
			started.Add(1)
			select {
			case <-release:
				return detailReply(200, "{}")
			case <-r.Context().Done():
				stopped.Add(1)
				return nil, r.Context().Err()
			}
		})
		ctx, cancel := context.WithCancel(t.Context())
		for id := range pageCacheEntries + 3 {
			go c.GetMovieDetail(ctx, id)
		}
		synctest.Wait()
		if started.Load() != pageCacheEntries {
			t.Errorf("started %d requests, want %d", started.Load(), pageCacheEntries)
		}
		release <- struct{}{}
		synctest.Wait()
		if started.Load() != pageCacheEntries+1 {
			t.Error("queued request did not start when a slot opened")
		}
		cancel()
		synctest.Wait()
		if len(c.details.pending) != 0 || c.details.running != 0 || stopped.Load() != pageCacheEntries {
			t.Errorf("after cancellation: %d pending, %d stopped", len(c.details.pending), stopped.Load())
		}
	})
}
