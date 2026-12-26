package ratelimit

import (
	"sync"
	"time"
)

const (
	defaultMaxIPEntries = 50000
	ipWindow            = 15 * time.Minute
	unauthIPCap         = 20
	preAuthIPCap        = 60
	healthIPWindow      = 1 * time.Minute
	healthIPCap         = 120
	ipStrikeThreshold   = 5
)

var ipBlockDurations = []time.Duration{
	15 * time.Minute,
	1 * time.Hour,
	24 * time.Hour,
}

type ipEntry struct {
	unauthReqs   []time.Time
	preAuthReqs  []time.Time
	healthReqs   []time.Time
	strikes      []time.Time
	blockedUntil time.Time
	blockLevel   int
	lastSeen     time.Time
}

// IPLimiter provides a bounded-memory, pre-auth per-IP sliding-window rate
// limiter and automatic progressive lockout on repeated 401/403/429 strikes.
type IPLimiter struct {
	mu         sync.Mutex
	entries    map[string]*ipEntry
	maxEntries int
	now        func() time.Time
}

// NewIPLimiter creates a new pre-auth IP limiter.
func NewIPLimiter() *IPLimiter {
	return &IPLimiter{
		entries:    make(map[string]*ipEntry),
		maxEntries: defaultMaxIPEntries,
		now:        time.Now,
	}
}

// Check evaluates pre-auth IP limits before any Firebase or Firestore call.
// Returns (allowed, retryAfter).
func (l *IPLimiter) Check(ip string, hasAuthHeader bool) (bool, time.Duration) {
	if ip == "" {
		ip = "unknown"
	}
	now := l.now()

	l.mu.Lock()
	defer l.mu.Unlock()

	entry := l.getOrCreateLocked(ip, now)
	if now.Before(entry.blockedUntil) {
		return false, entry.blockedUntil.Sub(now)
	}

	cutoff := now.Add(-ipWindow)
	if !hasAuthHeader {
		entry.unauthReqs = pruneBefore(entry.unauthReqs, cutoff)
		if len(entry.unauthReqs) >= unauthIPCap {
			retry := entry.unauthReqs[0].Add(ipWindow).Sub(now)
			if retry < time.Second {
				retry = time.Second
			}
			l.recordStrikeLocked(entry, now)
			return false, retry
		}
		entry.unauthReqs = append(entry.unauthReqs, now)
	} else {
		entry.preAuthReqs = pruneBefore(entry.preAuthReqs, cutoff)
		if len(entry.preAuthReqs) >= preAuthIPCap {
			retry := entry.preAuthReqs[0].Add(ipWindow).Sub(now)
			if retry < time.Second {
				retry = time.Second
			}
			l.recordStrikeLocked(entry, now)
			return false, retry
		}
		entry.preAuthReqs = append(entry.preAuthReqs, now)
	}
	return true, 0
}

// CheckHealth evaluates a lightweight per-IP cap for /health liveness probes.
func (l *IPLimiter) CheckHealth(ip string) (bool, time.Duration) {
	if ip == "" {
		ip = "unknown"
	}
	now := l.now()

	l.mu.Lock()
	defer l.mu.Unlock()

	entry := l.getOrCreateLocked(ip, now)
	if now.Before(entry.blockedUntil) {
		return false, entry.blockedUntil.Sub(now)
	}

	cutoff := now.Add(-healthIPWindow)
	entry.healthReqs = pruneBefore(entry.healthReqs, cutoff)
	if len(entry.healthReqs) >= healthIPCap {
		retry := entry.healthReqs[0].Add(healthIPWindow).Sub(now)
		if retry < time.Second {
			retry = time.Second
		}
		return false, retry
	}
	entry.healthReqs = append(entry.healthReqs, now)
	return true, 0
}

// RecordStrike records a 401/403/429 strike against ip and triggers
// progressive lockout (15m -> 1h -> 24h) once ipStrikeThreshold is reached.
func (l *IPLimiter) RecordStrike(ip string) time.Duration {
	if ip == "" {
		ip = "unknown"
	}
	now := l.now()

	l.mu.Lock()
	defer l.mu.Unlock()

	entry := l.getOrCreateLocked(ip, now)
	return l.recordStrikeLocked(entry, now)
}

func (l *IPLimiter) recordStrikeLocked(entry *ipEntry, now time.Time) time.Duration {
	if now.Before(entry.blockedUntil) {
		return entry.blockedUntil.Sub(now)
	}
	cutoff := now.Add(-ipWindow)
	entry.strikes = pruneBefore(entry.strikes, cutoff)
	entry.strikes = append(entry.strikes, now)

	if len(entry.strikes) >= ipStrikeThreshold {
		idx := entry.blockLevel
		if idx >= len(ipBlockDurations) {
			idx = len(ipBlockDurations) - 1
		}
		dur := ipBlockDurations[idx]
		entry.blockedUntil = now.Add(dur)
		entry.blockLevel++
		entry.strikes = nil
		return dur
	}
	return 0
}

func (l *IPLimiter) getOrCreateLocked(ip string, now time.Time) *ipEntry {
	if entry, ok := l.entries[ip]; ok {
		entry.lastSeen = now
		return entry
	}
	if len(l.entries) >= l.maxEntries {
		staleCutoff := now.Add(-30 * time.Minute)
		for k, v := range l.entries {
			if v.lastSeen.Before(staleCutoff) && !now.Before(v.blockedUntil) {
				delete(l.entries, k)
			}
		}
		if len(l.entries) >= l.maxEntries {
			// Evict oldest unblocked entry (or oldest entry).
			var oldestKey string
			var oldestTime time.Time
			for k, v := range l.entries {
				if oldestKey == "" || v.lastSeen.Before(oldestTime) {
					oldestKey = k
					oldestTime = v.lastSeen
				}
			}
			if oldestKey != "" {
				delete(l.entries, oldestKey)
			}
		}
	}
	entry := &ipEntry{lastSeen: now}
	l.entries[ip] = entry
	return entry
}

func pruneBefore(ts []time.Time, cutoff time.Time) []time.Time {
	idx := 0
	for idx < len(ts) && ts[idx].Before(cutoff) {
		idx++
	}
	if idx == 0 {
		return ts
	}
	if idx >= len(ts) {
		return ts[:0]
	}
	return append(ts[:0], ts[idx:]...)
}
