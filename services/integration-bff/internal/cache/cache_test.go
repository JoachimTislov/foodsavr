package cache

import (
	"context"
	"sync"
	"testing"
	"time"
)

func TestTTLLRUCacheEvictionAndETag(t *testing.T) {
	now := time.Date(2026, 12, 26, 12, 0, 0, 0, time.UTC)
	c := NewTTLLRUCache[string](2)
	c.now = func() time.Time { return now }

	c.Set("a", "1", time.Minute)
	c.Set("b", "2", time.Minute)
	// Promote "a" so "b" becomes LRU.
	if v, ok := c.Get("a"); !ok || v != "1" {
		t.Fatalf("expected hit for a, got %q %v", v, ok)
	}
	c.Set("c", "3", time.Minute)
	if _, ok := c.Get("b"); ok {
		t.Fatal("expected b to be evicted")
	}
	if _, ok := c.Get("a"); !ok {
		t.Fatal("expected a to remain cached")
	}

	now = now.Add(2 * time.Minute)
	if _, ok := c.Get("a"); ok {
		t.Fatal("expected a to expire after TTL")
	}

	etag := ComputeETag([]byte(`{"status":"ok"}`))
	if !MatchesETag(etag, etag) {
		t.Fatal("expected exact ETag match")
	}
	if !MatchesETag(`"other", W/`+etag, etag) {
		t.Fatal("expected comma-separated weak ETag match")
	}
	if MatchesETag(`"different"`, etag) {
		t.Fatal("unexpected ETag match")
	}
}

type stubEnrichmentStore struct {
	mu    sync.Mutex
	items map[string]*EnrichmentEntry
	gets  int
}

func (s *stubEnrichmentStore) Get(_ context.Context, gtin string) (*EnrichmentEntry, bool, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.gets++
	e, ok := s.items[gtin]
	return e, ok, nil
}

func (s *stubEnrichmentStore) Set(_ context.Context, gtin string, entry *EnrichmentEntry) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.items[gtin] = entry
	return nil
}

func TestMultiTierEnrichmentCacheHitAndNegativeCache(t *testing.T) {
	store := &stubEnrichmentStore{items: make(map[string]*EnrichmentEntry)}
	c := NewMultiTierEnrichmentCache(100, store)
	ctx := context.Background()

	// Write positive hit (30d TTL).
	entry, err := c.Set(ctx, "7038010001234", true, []byte(`{"gtin":"7038010001234"}`))
	if err != nil {
		t.Fatalf("Set hit: %v", err)
	}
	if !entry.Found || entry.ETag == "" {
		t.Fatalf("unexpected hit entry: %+v", entry)
	}

	// Second read hits memory (0 store gets).
	got, ok, err := c.Get(ctx, "7038010001234")
	if err != nil || !ok || !got.Found {
		t.Fatalf("expected memory hit, got ok=%v err=%v", ok, err)
	}
	if store.gets != 0 {
		t.Fatalf("expected 0 store reads on memory hit, got %d", store.gets)
	}

	// Fresh cache instance falls back to shared store and populates memory.
	c2 := NewMultiTierEnrichmentCache(100, store)
	got2, ok, err := c2.Get(ctx, "7038010001234")
	if err != nil || !ok || !got2.Found {
		t.Fatalf("expected shared store hit, got ok=%v err=%v", ok, err)
	}
	if store.gets != 1 {
		t.Fatalf("expected 1 store read, got %d", store.gets)
	}

	// Negative 404 cache (24h TTL).
	missEntry, err := c.Set(ctx, "0000000000000", false, nil)
	if err != nil || missEntry.Found {
		t.Fatalf("expected negative cache entry, got %+v err=%v", missEntry, err)
	}
	gotMiss, ok, err := c.Get(ctx, "0000000000000")
	if err != nil || !ok || gotMiss.Found {
		t.Fatalf("expected cached miss, got ok=%v found=%v err=%v", ok, gotMiss != nil && gotMiss.Found, err)
	}
}
