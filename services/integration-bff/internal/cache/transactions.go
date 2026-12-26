package cache

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"time"

	"cloud.google.com/go/firestore"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"
)

const (
	CollectionTxCache = "bff_tx_cache"
	TxCooldownTTL     = 15 * time.Minute
)

// TxCacheEntry stores one cached TransactionPage response for (uid, sourceId, since).
type TxCacheEntry struct {
	Payload   []byte
	ETag      string
	CachedAt  time.Time
	ExpiresAt time.Time
}

// TxCacheStore persists transaction cooldown caches across Cloud Run instances.
type TxCacheStore interface {
	Get(ctx context.Context, key string) (*TxCacheEntry, bool, error)
	Set(ctx context.Context, key, uid, sourceID string, entry *TxCacheEntry) error
	InvalidateSource(ctx context.Context, uid, sourceID string) error
}

// TransactionCache caches per-(uid, sourceId, since) transaction pages in memory
// and Firestore for the 15-minute cooldown window.
type TransactionCache struct {
	mem   *TTLLRUCache[*TxCacheEntry]
	store TxCacheStore
	now   func() time.Time
}

// NewTransactionCache creates a two-tier transaction cooldown cache.
func NewTransactionCache(memCapacity int, store TxCacheStore) *TransactionCache {
	return &TransactionCache{
		mem:   NewTTLLRUCache[*TxCacheEntry](memCapacity),
		store: store,
		now:   time.Now,
	}
}

func txMemKey(uid, sourceID, since string) string {
	sum := sha256.Sum256([]byte(uid + "\x00" + sourceID + "\x00" + since))
	return uid + ":" + sourceID + ":" + hex.EncodeToString(sum[:12])
}

func txDocKey(uid, sourceID, since string) string {
	sum := sha256.Sum256([]byte(uid + "\x00" + sourceID + "\x00" + since))
	return hex.EncodeToString(sum[:16])
}

// Get retrieves a cached TransactionPage if present and newer than minCachedAt.
func (c *TransactionCache) Get(ctx context.Context, uid, sourceID, since string, minCachedAt time.Time) (*TxCacheEntry, bool, error) {
	mKey := txMemKey(uid, sourceID, since)
	if entry, ok := c.mem.Get(mKey); ok {
		if minCachedAt.IsZero() || !entry.CachedAt.Before(minCachedAt) {
			return entry, true, nil
		}
		c.mem.Delete(mKey)
	}
	if c.store == nil {
		return nil, false, nil
	}
	dKey := txDocKey(uid, sourceID, since)
	entry, ok, err := c.store.Get(ctx, dKey)
	if err != nil || !ok {
		return nil, false, err
	}
	if !minCachedAt.IsZero() && entry.CachedAt.Before(minCachedAt) {
		return nil, false, nil
	}
	ttl := entry.ExpiresAt.Sub(c.now())
	if ttl <= 0 {
		return nil, false, nil
	}
	c.mem.Set(mKey, entry, ttl)
	return entry, true, nil
}

// Set caches a serialized TransactionPage for 15 minutes.
func (c *TransactionCache) Set(ctx context.Context, uid, sourceID, since string, payload []byte) (*TxCacheEntry, error) {
	now := c.now().UTC()
	entry := &TxCacheEntry{
		Payload:   append([]byte(nil), payload...),
		ETag:      ComputeETag(payload),
		CachedAt:  now,
		ExpiresAt: now.Add(TxCooldownTTL),
	}
	c.mem.Set(txMemKey(uid, sourceID, since), entry, TxCooldownTTL)
	if c.store != nil {
		if err := c.store.Set(ctx, txDocKey(uid, sourceID, since), uid, sourceID, entry); err != nil {
			return entry, err
		}
	}
	return entry, nil
}

// InvalidateUserSource clears cached entries for (uid, sourceID) immediately on
// token upsert/revocation.
func (c *TransactionCache) InvalidateUserSource(ctx context.Context, uid, sourceID string) error {
	c.mem.DeletePrefix(uid + ":" + sourceID + ":")
	if c.store != nil {
		return c.store.InvalidateSource(ctx, uid, sourceID)
	}
	return nil
}

// FirestoreTxCacheStore persists cooldown caches in `bff_tx_cache`.
type FirestoreTxCacheStore struct {
	client *firestore.Client
	now    func() time.Time
}

// NewFirestoreTxCacheStore constructs a Firestore-backed TxCacheStore.
func NewFirestoreTxCacheStore(client *firestore.Client) *FirestoreTxCacheStore {
	return &FirestoreTxCacheStore{
		client: client,
		now:    time.Now,
	}
}

func (s *FirestoreTxCacheStore) Get(ctx context.Context, key string) (*TxCacheEntry, bool, error) {
	snap, err := s.client.Collection(CollectionTxCache).Doc(key).Get(ctx)
	if err != nil {
		if status.Code(err) == codes.NotFound {
			return nil, false, nil
		}
		return nil, false, err
	}
	var doc struct {
		Payload   []byte    `firestore:"payload"`
		ETag      string    `firestore:"etag"`
		CachedAt  time.Time `firestore:"cachedAt"`
		ExpiresAt time.Time `firestore:"expiresAt"`
	}
	if err := snap.DataTo(&doc); err != nil {
		return nil, false, err
	}
	if !s.now().Before(doc.ExpiresAt) {
		return nil, false, nil
	}
	return &TxCacheEntry{
		Payload:   doc.Payload,
		ETag:      doc.ETag,
		CachedAt:  doc.CachedAt,
		ExpiresAt: doc.ExpiresAt,
	}, true, nil
}

func (s *FirestoreTxCacheStore) Set(ctx context.Context, key, uid, sourceID string, entry *TxCacheEntry) error {
	_, err := s.client.Collection(CollectionTxCache).Doc(key).Set(ctx, map[string]any{
		"uid":       uid,
		"sourceId":  sourceID,
		"payload":   entry.Payload,
		"etag":      entry.ETag,
		"cachedAt":  entry.CachedAt,
		"expiresAt": entry.ExpiresAt,
	})
	return err
}

func (s *FirestoreTxCacheStore) InvalidateSource(ctx context.Context, uid, sourceID string) error {
	docs, err := s.client.Collection(CollectionTxCache).
		Where("uid", "==", uid).
		Where("sourceId", "==", sourceID).
		Limit(50).
		Documents(ctx).
		GetAll()
	if err != nil || len(docs) == 0 {
		return err
	}
	bw := s.client.BulkWriter(ctx)
	for _, doc := range docs {
		_, _ = bw.Delete(doc.Ref)
	}
	bw.End()
	return nil
}
