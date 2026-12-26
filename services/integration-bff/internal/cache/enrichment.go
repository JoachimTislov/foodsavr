package cache

import (
	"context"
	"time"

	"cloud.google.com/go/firestore"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"
)

const (
	CollectionEnrichmentCache = "bff_enrichment_cache"
	EnrichmentHitTTL          = 30 * 24 * time.Hour
	EnrichmentMissTTL         = 24 * time.Hour
)

// EnrichmentEntry represents a cached positive or negative GTIN lookup.
type EnrichmentEntry struct {
	Found     bool
	Payload   []byte
	ETag      string
	ExpiresAt time.Time
}

// EnrichmentStore persists shared GTIN enrichment cache entries across instances.
type EnrichmentStore interface {
	Get(ctx context.Context, gtin string) (*EnrichmentEntry, bool, error)
	Set(ctx context.Context, gtin string, entry *EnrichmentEntry) error
}

// MultiTierEnrichmentCache combines a bounded in-memory LRU with a shared store
// (Firestore `bff_enrichment_cache/{gtin}` in production).
type MultiTierEnrichmentCache struct {
	mem   *TTLLRUCache[*EnrichmentEntry]
	store EnrichmentStore
	now   func() time.Time
}

// NewMultiTierEnrichmentCache constructs a multi-tier GTIN cache.
func NewMultiTierEnrichmentCache(memCapacity int, store EnrichmentStore) *MultiTierEnrichmentCache {
	return &MultiTierEnrichmentCache{
		mem:   NewTTLLRUCache[*EnrichmentEntry](memCapacity),
		store: store,
		now:   time.Now,
	}
}

// Get checks memory LRU first, then the shared Firestore store.
func (c *MultiTierEnrichmentCache) Get(ctx context.Context, gtin string) (*EnrichmentEntry, bool, error) {
	if entry, ok := c.mem.Get(gtin); ok {
		return entry, true, nil
	}
	if c.store == nil {
		return nil, false, nil
	}
	entry, ok, err := c.store.Get(ctx, gtin)
	if err != nil || !ok {
		return nil, false, err
	}
	ttl := entry.ExpiresAt.Sub(c.now())
	if ttl <= 0 {
		return nil, false, nil
	}
	// Cap in-memory residency to at most 24h while Firestore keeps up to 30d.
	if ttl > 24*time.Hour {
		ttl = 24 * time.Hour
	}
	c.mem.Set(gtin, entry, ttl)
	return entry, true, nil
}

// Set writes an entry to both memory LRU and the shared store.
func (c *MultiTierEnrichmentCache) Set(ctx context.Context, gtin string, found bool, payload []byte) (*EnrichmentEntry, error) {
	now := c.now().UTC()
	ttl := EnrichmentMissTTL
	if found {
		ttl = EnrichmentHitTTL
	}
	var etag string
	if found {
		etag = ComputeETag(payload)
	}
	entry := &EnrichmentEntry{
		Found:     found,
		Payload:   append([]byte(nil), payload...),
		ETag:      etag,
		ExpiresAt: now.Add(ttl),
	}

	memTTL := ttl
	if memTTL > 24*time.Hour {
		memTTL = 24 * time.Hour
	}
	c.mem.Set(gtin, entry, memTTL)

	if c.store != nil {
		if err := c.store.Set(ctx, gtin, entry); err != nil {
			return entry, err
		}
	}
	return entry, nil
}

// FirestoreEnrichmentStore stores shared enrichment hits/misses in Firestore.
type FirestoreEnrichmentStore struct {
	client *firestore.Client
	now    func() time.Time
}

// NewFirestoreEnrichmentStore creates a Firestore-backed EnrichmentStore.
func NewFirestoreEnrichmentStore(client *firestore.Client) *FirestoreEnrichmentStore {
	return &FirestoreEnrichmentStore{
		client: client,
		now:    time.Now,
	}
}

func (s *FirestoreEnrichmentStore) Get(ctx context.Context, gtin string) (*EnrichmentEntry, bool, error) {
	snap, err := s.client.Collection(CollectionEnrichmentCache).Doc(gtin).Get(ctx)
	if err != nil {
		if status.Code(err) == codes.NotFound {
			return nil, false, nil
		}
		return nil, false, err
	}
	var doc struct {
		Found     bool      `firestore:"found"`
		Payload   []byte    `firestore:"payload"`
		ETag      string    `firestore:"etag"`
		ExpiresAt time.Time `firestore:"expiresAt"`
	}
	if err := snap.DataTo(&doc); err != nil {
		return nil, false, err
	}
	if !s.now().Before(doc.ExpiresAt) {
		return nil, false, nil
	}
	return &EnrichmentEntry{
		Found:     doc.Found,
		Payload:   doc.Payload,
		ETag:      doc.ETag,
		ExpiresAt: doc.ExpiresAt,
	}, true, nil
}

func (s *FirestoreEnrichmentStore) Set(ctx context.Context, gtin string, entry *EnrichmentEntry) error {
	_, err := s.client.Collection(CollectionEnrichmentCache).Doc(gtin).Set(ctx, map[string]any{
		"gtin":      gtin,
		"found":     entry.Found,
		"payload":   entry.Payload,
		"etag":      entry.ETag,
		"expiresAt": entry.ExpiresAt,
		"updatedAt": s.now().UTC(),
	})
	return err
}
