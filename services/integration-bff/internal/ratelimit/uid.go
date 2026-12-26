package ratelimit

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"strings"
	"sync"
	"time"

	"cloud.google.com/go/firestore"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"
)

const (
	CollectionRateLimits = "bff_rate_limits"
	CollectionBlocks     = "bff_blocks"

	uidStrikeThreshold = 3
	uidStrikeWindow    = 15 * time.Minute
	blockCacheNegTTL   = 30 * time.Second
)

var uidBlockDurations = []time.Duration{
	15 * time.Minute,
	1 * time.Hour,
	24 * time.Hour,
}

// WindowLimit defines a fixed-window quota for an authenticated UID endpoint.
type WindowLimit struct {
	Name   string
	Window time.Duration
	Limit  int
}

// Endpoint policies tuned for weekly/monthly grocery shopping schedules.
var (
	PolicyTokensPut = []WindowLimit{
		{Name: "15m", Window: 15 * time.Minute, Limit: 3},
		{Name: "day", Window: 24 * time.Hour, Limit: 6},
	}
	PolicyTokensDelete = []WindowLimit{
		{Name: "15m", Window: 15 * time.Minute, Limit: 5},
		{Name: "day", Window: 24 * time.Hour, Limit: 10},
	}
	PolicyTransactions = []WindowLimit{
		{Name: "15m", Window: 15 * time.Minute, Limit: 1},
		{Name: "day", Window: 24 * time.Hour, Limit: 4},
		{Name: "week", Window: 7 * 24 * time.Hour, Limit: 15},
	}
	PolicyLoyaltyCode = []WindowLimit{
		{Name: "hour", Window: 1 * time.Hour, Limit: 6},
		{Name: "day", Window: 24 * time.Hour, Limit: 20},
	}
	PolicyConnections = []WindowLimit{
		{Name: "hour", Window: 1 * time.Hour, Limit: 15},
		{Name: "day", Window: 24 * time.Hour, Limit: 60},
	}
	PolicyEnrichment = []WindowLimit{
		{Name: "hour", Window: 1 * time.Hour, Limit: 20},
		{Name: "day", Window: 24 * time.Hour, Limit: 60},
	}
)

// UIDLimiter enforces per-UID endpoint rate limits and progressive lockouts.
type UIDLimiter interface {
	CheckBlock(ctx context.Context, uid string) (blocked bool, retryAfter time.Duration, err error)
	AllowAndConsume(ctx context.Context, uid, bucket string, limits []WindowLimit) (allowed bool, retryAfter time.Duration, err error)
	RecordStrike(ctx context.Context, uid string) (retryAfter time.Duration, err error)
}

type cachedBlock struct {
	blockedUntil time.Time
	cacheUntil   time.Time
}

type blockCache struct {
	mu    sync.RWMutex
	items map[string]cachedBlock
	now   func() time.Time
}

func newBlockCache(now func() time.Time) *blockCache {
	return &blockCache{
		items: make(map[string]cachedBlock),
		now:   now,
	}
}

func (c *blockCache) get(uid string) (blocked bool, retryAfter time.Duration, hit bool) {
	now := c.now()
	c.mu.RLock()
	entry, ok := c.items[uid]
	c.mu.RUnlock()
	if !ok {
		return false, 0, false
	}
	if now.Before(entry.blockedUntil) {
		return true, entry.blockedUntil.Sub(now), true
	}
	if now.Before(entry.cacheUntil) {
		return false, 0, true
	}
	return false, 0, false
}

func (c *blockCache) set(uid string, blockedUntil time.Time) {
	now := c.now()
	c.mu.Lock()
	defer c.mu.Unlock()
	if len(c.items) >= 20000 {
		for k, v := range c.items {
			if !now.Before(v.blockedUntil) && !now.Before(v.cacheUntil) {
				delete(c.items, k)
			}
		}
		if len(c.items) >= 20000 {
			for k := range c.items {
				delete(c.items, k)
				break
			}
		}
	}
	c.items[uid] = cachedBlock{
		blockedUntil: blockedUntil,
		cacheUntil:   now.Add(blockCacheNegTTL),
	}
}

// SanitizeBucketComponent returns a safe Firestore doc-ID component.
func SanitizeBucketComponent(raw string) string {
	sum := sha256.Sum256([]byte(raw))
	return hex.EncodeToString(sum[:8])
}

// FirestoreUIDLimiter stores rate limits in `bff_rate_limits` and progressive
// lockouts in `bff_blocks` so limits persist across Cloud Run cold starts.
type FirestoreUIDLimiter struct {
	client *firestore.Client
	blocks *blockCache
	now    func() time.Time
}

// NewFirestoreUIDLimiter constructs a Firestore-backed UID rate limiter.
func NewFirestoreUIDLimiter(client *firestore.Client) *FirestoreUIDLimiter {
	now := time.Now
	return &FirestoreUIDLimiter{
		client: client,
		blocks: newBlockCache(now),
		now:    now,
	}
}

func (l *FirestoreUIDLimiter) CheckBlock(ctx context.Context, uid string) (bool, time.Duration, error) {
	if blocked, retry, hit := l.blocks.get(uid); hit {
		return blocked, retry, nil
	}
	snap, err := l.client.Collection(CollectionBlocks).Doc(uid).Get(ctx)
	if err != nil {
		if status.Code(err) == codes.NotFound {
			l.blocks.set(uid, time.Time{})
			return false, 0, nil
		}
		return false, 0, err
	}
	var doc struct {
		BlockedUntil time.Time `firestore:"blockedUntil"`
	}
	if err := snap.DataTo(&doc); err != nil {
		return false, 0, err
	}
	l.blocks.set(uid, doc.BlockedUntil)
	now := l.now()
	if now.Before(doc.BlockedUntil) {
		return true, doc.BlockedUntil.Sub(now), nil
	}
	return false, 0, nil
}

func (l *FirestoreUIDLimiter) AllowAndConsume(ctx context.Context, uid, bucket string, limits []WindowLimit) (bool, time.Duration, error) {
	if len(limits) == 0 {
		return true, 0, nil
	}
	now := l.now().UTC()
	var maxRetry time.Duration
	allowed := true

	err := l.client.RunTransaction(ctx, func(ctx context.Context, tx *firestore.Transaction) error {
		allowed = true
		maxRetry = 0

		type pendingWrite struct {
			ref         *firestore.DocumentRef
			count       int
			windowStart time.Time
			expiresAt   time.Time
		}
		writes := make([]pendingWrite, 0, len(limits))

		for _, lim := range limits {
			docID := fmt.Sprintf("%s__%s__%s", uid, sanitizeID(bucket), lim.Name)
			ref := l.client.Collection(CollectionRateLimits).Doc(docID)
			snap, getErr := tx.Get(ref)
			var count int
			var winStart time.Time
			if getErr == nil {
				var existing struct {
					Count       int       `firestore:"count"`
					WindowStart time.Time `firestore:"windowStart"`
				}
				if err := snap.DataTo(&existing); err == nil {
					if now.Sub(existing.WindowStart) < lim.Window {
						count = existing.Count
						winStart = existing.WindowStart
					}
				}
			} else if status.Code(getErr) != codes.NotFound {
				return getErr
			}

			if winStart.IsZero() {
				winStart = now
				count = 0
			}
			if count >= lim.Limit {
				allowed = false
				retry := winStart.Add(lim.Window).Sub(now)
				if retry < time.Second {
					retry = time.Second
				}
				if retry > maxRetry {
					maxRetry = retry
				}
			} else {
				writes = append(writes, pendingWrite{
					ref:         ref,
					count:       count + 1,
					windowStart: winStart,
					expiresAt:   winStart.Add(lim.Window),
				})
			}
		}

		if !allowed {
			return nil
		}

		for _, w := range writes {
			if err := tx.Set(w.ref, map[string]any{
				"uid":         uid,
				"bucket":      bucket,
				"count":       w.count,
				"windowStart": w.windowStart,
				"expiresAt":   w.expiresAt,
				"updatedAt":   now,
			}); err != nil {
				return err
			}
		}
		return nil
	})
	if err != nil {
		return false, 0, err
	}
	return allowed, maxRetry, nil
}

func (l *FirestoreUIDLimiter) RecordStrike(ctx context.Context, uid string) (time.Duration, error) {
	now := l.now().UTC()
	ref := l.client.Collection(CollectionBlocks).Doc(uid)
	var blockedUntil time.Time
	var retry time.Duration

	err := l.client.RunTransaction(ctx, func(ctx context.Context, tx *firestore.Transaction) error {
		var doc struct {
			Strikes           int       `firestore:"strikes"`
			StrikeWindowStart time.Time `firestore:"strikeWindowStart"`
			BlockLevel        int       `firestore:"blockLevel"`
			BlockedUntil      time.Time `firestore:"blockedUntil"`
		}
		snap, getErr := tx.Get(ref)
		if getErr == nil {
			_ = snap.DataTo(&doc)
		} else if status.Code(getErr) != codes.NotFound {
			return getErr
		}

		if now.Before(doc.BlockedUntil) {
			blockedUntil = doc.BlockedUntil
			retry = doc.BlockedUntil.Sub(now)
			return nil
		}

		if doc.StrikeWindowStart.IsZero() || now.Sub(doc.StrikeWindowStart) >= uidStrikeWindow {
			doc.StrikeWindowStart = now
			doc.Strikes = 0
		}
		doc.Strikes++

		if doc.Strikes >= uidStrikeThreshold {
			idx := doc.BlockLevel
			if idx >= len(uidBlockDurations) {
				idx = len(uidBlockDurations) - 1
			}
			dur := uidBlockDurations[idx]
			doc.BlockedUntil = now.Add(dur)
			doc.BlockLevel++
			doc.Strikes = 0
			blockedUntil = doc.BlockedUntil
			retry = dur
		}

		expiresAt := now.Add(24 * time.Hour)
		if doc.BlockedUntil.Add(24 * time.Hour).After(expiresAt) {
			expiresAt = doc.BlockedUntil.Add(24 * time.Hour)
		}

		return tx.Set(ref, map[string]any{
			"uid":               uid,
			"strikes":           doc.Strikes,
			"strikeWindowStart": doc.StrikeWindowStart,
			"blockLevel":        doc.BlockLevel,
			"blockedUntil":      doc.BlockedUntil,
			"expiresAt":         expiresAt,
			"updatedAt":         now,
		})
	})
	if err != nil {
		return 0, err
	}
	l.blocks.set(uid, blockedUntil)
	return retry, nil
}

// MemoryUIDLimiter provides an in-memory UIDLimiter for unit tests and local
// mock runs without Firestore.
type MemoryUIDLimiter struct {
	mu      sync.Mutex
	windows map[string]*memWindow
	blocks  map[string]*memBlock
	now     func() time.Time
}

type memWindow struct {
	count       int
	windowStart time.Time
}

type memBlock struct {
	strikes           int
	strikeWindowStart time.Time
	blockLevel        int
	blockedUntil      time.Time
}

// NewMemoryUIDLimiter creates an in-memory UID rate limiter.
func NewMemoryUIDLimiter() *MemoryUIDLimiter {
	return &MemoryUIDLimiter{
		windows: make(map[string]*memWindow),
		blocks:  make(map[string]*memBlock),
		now:     time.Now,
	}
}

func (m *MemoryUIDLimiter) CheckBlock(_ context.Context, uid string) (bool, time.Duration, error) {
	now := m.now()
	m.mu.Lock()
	defer m.mu.Unlock()
	b, ok := m.blocks[uid]
	if !ok || !now.Before(b.blockedUntil) {
		return false, 0, nil
	}
	return true, b.blockedUntil.Sub(now), nil
}

func (m *MemoryUIDLimiter) AllowAndConsume(_ context.Context, uid, bucket string, limits []WindowLimit) (bool, time.Duration, error) {
	now := m.now()
	m.mu.Lock()
	defer m.mu.Unlock()

	var maxRetry time.Duration
	allowed := true
	for _, lim := range limits {
		key := uid + "__" + bucket + "__" + lim.Name
		w := m.windows[key]
		if w == nil || now.Sub(w.windowStart) >= lim.Window {
			continue
		}
		if w.count >= lim.Limit {
			allowed = false
			retry := w.windowStart.Add(lim.Window).Sub(now)
			if retry < time.Second {
				retry = time.Second
			}
			if retry > maxRetry {
				maxRetry = retry
			}
		}
	}
	if !allowed {
		return false, maxRetry, nil
	}

	for _, lim := range limits {
		key := uid + "__" + bucket + "__" + lim.Name
		w := m.windows[key]
		if w == nil || now.Sub(w.windowStart) >= lim.Window {
			m.windows[key] = &memWindow{count: 1, windowStart: now}
		} else {
			w.count++
		}
	}
	return true, 0, nil
}

func (m *MemoryUIDLimiter) RecordStrike(_ context.Context, uid string) (time.Duration, error) {
	now := m.now()
	m.mu.Lock()
	defer m.mu.Unlock()

	b := m.blocks[uid]
	if b == nil {
		b = &memBlock{}
		m.blocks[uid] = b
	}
	if now.Before(b.blockedUntil) {
		return b.blockedUntil.Sub(now), nil
	}
	if b.strikeWindowStart.IsZero() || now.Sub(b.strikeWindowStart) >= uidStrikeWindow {
		b.strikeWindowStart = now
		b.strikes = 0
	}
	b.strikes++
	if b.strikes >= uidStrikeThreshold {
		idx := b.blockLevel
		if idx >= len(uidBlockDurations) {
			idx = len(uidBlockDurations) - 1
		}
		dur := uidBlockDurations[idx]
		b.blockedUntil = now.Add(dur)
		b.blockLevel++
		b.strikes = 0
		return dur, nil
	}
	return 0, nil
}

func sanitizeID(s string) string {
	return strings.NewReplacer("/", "_", ":", "_", " ", "_").Replace(s)
}
