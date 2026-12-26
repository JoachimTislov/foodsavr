package cache

import (
	"container/list"
	"crypto/sha256"
	"encoding/hex"
	"strings"
	"sync"
	"time"
)

type lruEntry[V any] struct {
	key       string
	value     V
	expiresAt time.Time
}

// TTLLRUCache is a thread-safe, bounded-size LRU cache with per-entry TTL.
type TTLLRUCache[V any] struct {
	mu      sync.Mutex
	maxSize int
	ll      *list.List
	items   map[string]*list.Element
	now     func() time.Time
}

// NewTTLLRUCache constructs a bounded LRU cache.
func NewTTLLRUCache[V any](maxSize int) *TTLLRUCache[V] {
	if maxSize <= 0 {
		maxSize = 128
	}
	return &TTLLRUCache[V]{
		maxSize: maxSize,
		ll:      list.New(),
		items:   make(map[string]*list.Element, maxSize),
		now:     time.Now,
	}
}

// Get retrieves a non-expired value and promotes it to the front.
func (c *TTLLRUCache[V]) Get(key string) (V, bool) {
	now := c.now()
	c.mu.Lock()
	defer c.mu.Unlock()

	elem, ok := c.items[key]
	if !ok {
		var zero V
		return zero, false
	}
	entry := elem.Value.(*lruEntry[V])
	if !now.Before(entry.expiresAt) {
		c.removeElementLocked(elem)
		var zero V
		return zero, false
	}
	c.ll.MoveToFront(elem)
	return entry.value, true
}

// Set inserts or updates a key with ttl.
func (c *TTLLRUCache[V]) Set(key string, value V, ttl time.Duration) {
	if ttl <= 0 {
		return
	}
	expiresAt := c.now().Add(ttl)

	c.mu.Lock()
	defer c.mu.Unlock()

	if elem, ok := c.items[key]; ok {
		c.ll.MoveToFront(elem)
		entry := elem.Value.(*lruEntry[V])
		entry.value = value
		entry.expiresAt = expiresAt
		return
	}

	entry := &lruEntry[V]{
		key:       key,
		value:     value,
		expiresAt: expiresAt,
	}
	elem := c.ll.PushFront(entry)
	c.items[key] = elem

	for len(c.items) > c.maxSize {
		oldest := c.ll.Back()
		if oldest == nil {
			break
		}
		c.removeElementLocked(oldest)
	}
}

// Delete removes a single key.
func (c *TTLLRUCache[V]) Delete(key string) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if elem, ok := c.items[key]; ok {
		c.removeElementLocked(elem)
	}
}

// DeletePrefix removes all keys starting with prefix.
func (c *TTLLRUCache[V]) DeletePrefix(prefix string) {
	c.mu.Lock()
	defer c.mu.Unlock()
	for k, elem := range c.items {
		if strings.HasPrefix(k, prefix) {
			c.removeElementLocked(elem)
		}
	}
}

func (c *TTLLRUCache[V]) removeElementLocked(elem *list.Element) {
	c.ll.Remove(elem)
	entry := elem.Value.(*lruEntry[V])
	delete(c.items, entry.key)
}

// ComputeETag computes a strong ETag header value from payload bytes.
func ComputeETag(payload []byte) string {
	sum := sha256.Sum256(payload)
	return `"` + hex.EncodeToString(sum[:16]) + `"`
}

// MatchesETag checks an HTTP If-None-Match header against etag per RFC 9110.
func MatchesETag(ifNoneMatch, etag string) bool {
	if ifNoneMatch == "" || etag == "" {
		return false
	}
	normTarget := strings.TrimPrefix(strings.TrimSpace(etag), "W/")
	for _, candidate := range strings.Split(ifNoneMatch, ",") {
		c := strings.TrimSpace(candidate)
		if c == "*" {
			return true
		}
		if strings.TrimPrefix(c, "W/") == normTarget {
			return true
		}
	}
	return false
}
