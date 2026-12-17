package metadata

import (
	"context"
	"fmt"
	"net/url"
	"sync"
)

// Home can ask about the same title on several shelves at once. Share the
// decoded result per client, with the same bound as the cache on distinct
// outstanding lookups. No lock is held while talking to TMDB.
type detailLoads struct {
	mu      sync.Mutex
	pending map[string]*detailLoad
	running int // includes canceled requests still unwinding
	space   chan struct{}
}

type detailLoad struct {
	done    chan struct{}
	cancel  context.CancelFunc
	waiters int
	value   any
	err     error
}

// A canceled lookup can finish after its replacement has started, so it
// must neither evict that lookup nor publish its result.
func (g *detailLoads) finish(cache *pageCache, key string, load *detailLoad) {
	g.mu.Lock()
	defer g.mu.Unlock()
	if g.pending[key] == load {
		delete(g.pending, key)
		if load.err == nil {
			cache.put(key, load.value)
		}
	}
	close(load.done)
	g.running--
	if g.space != nil {
		close(g.space)
		g.space = nil
	}
}

func getDetail[T any](ctx context.Context, c *Client, kind string, id int, extras string) (*T, error) {
	key := fmt.Sprintf("detail:%s:%d", kind, id)
	g := &c.details
	g.mu.Lock()
	for {
		if v, ok := c.pages.get(key); ok {
			g.mu.Unlock()
			return v.(*T), nil
		}
		if err := ctx.Err(); err != nil {
			g.mu.Unlock()
			return nil, err
		}
		if g.pending[key] != nil || g.running < pageCacheEntries {
			break
		}
		if g.space == nil {
			g.space = make(chan struct{})
		}
		space := g.space
		g.mu.Unlock()
		select {
		case <-space:
			g.mu.Lock()
		case <-ctx.Done():
			return nil, ctx.Err()
		}
	}

	load := g.pending[key]
	if load == nil {
		// Keep the HTTP client's own timeout. Each reader has its own deadline,
		// and only the last reader leaving should abort the shared request.
		request, cancel := context.WithCancel(context.WithoutCancel(ctx))
		load = &detailLoad{done: make(chan struct{}), cancel: cancel}
		if g.pending == nil {
			g.pending = make(map[string]*detailLoad)
		}
		g.pending[key] = load
		g.running++
		go func() {
			defer cancel()
			var value T
			q := url.Values{"append_to_response": {extras}}
			load.err = c.get(request, fmt.Sprintf("/%s/%d", kind, id), q, &value)
			load.value = &value
			g.finish(&c.pages, key, load)
		}()
	}
	load.waiters++
	g.mu.Unlock()
	select {
	case <-load.done:
		if load.err != nil {
			return nil, load.err
		}
		return load.value.(*T), nil
	case <-ctx.Done():
		g.mu.Lock()
		load.waiters--
		last := load.waiters == 0 && g.pending[key] == load
		if last {
			delete(g.pending, key)
		}
		g.mu.Unlock()
		if last {
			load.cancel()
		}
		return nil, ctx.Err()
	}
}
