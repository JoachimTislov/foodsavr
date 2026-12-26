package ratelimit

import (
	"context"
	"testing"
	"time"
)

func TestIPLimiterPreAuthCapsAndProgressiveLockout(t *testing.T) {
	now := time.Date(2026, 12, 26, 12, 0, 0, 0, time.UTC)
	lim := NewIPLimiter()
	lim.now = func() time.Time { return now }

	// Unauthenticated cap: 20 / 15m.
	for i := 0; i < 20; i++ {
		ok, _ := lim.Check("203.0.113.1", false)
		if !ok {
			t.Fatalf("expected unauth request %d to be allowed", i)
		}
	}
	if ok, retry := lim.Check("203.0.113.1", false); ok || retry <= 0 {
		t.Fatalf("expected 21st unauth request to be blocked, got ok=%v retry=%v", ok, retry)
	}

	// Strike escalation on a fresh IP: 5 strikes -> 15m -> 1h -> 24h.
	ip := "203.0.113.2"
	for i := 0; i < 4; i++ {
		if dur := lim.RecordStrike(ip); dur != 0 {
			t.Fatalf("expected no block on strike %d, got %v", i+1, dur)
		}
	}
	if dur := lim.RecordStrike(ip); dur != 15*time.Minute {
		t.Fatalf("expected 15m lockout on 5th strike, got %v", dur)
	}
	if ok, retry := lim.Check(ip, true); ok || retry != 15*time.Minute {
		t.Fatalf("expected blocked IP during 15m window, got ok=%v retry=%v", ok, retry)
	}

	// Advance past 15m, trigger 5 more strikes -> 1h lockout.
	now = now.Add(16 * time.Minute)
	for i := 0; i < 4; i++ {
		lim.RecordStrike(ip)
	}
	if dur := lim.RecordStrike(ip); dur != time.Hour {
		t.Fatalf("expected 1h lockout on 2nd offense, got %v", dur)
	}

	// Advance past 1h, trigger 5 more strikes -> 24h lockout.
	now = now.Add(61 * time.Minute)
	for i := 0; i < 4; i++ {
		lim.RecordStrike(ip)
	}
	if dur := lim.RecordStrike(ip); dur != 24*time.Hour {
		t.Fatalf("expected 24h lockout on 3rd offense, got %v", dur)
	}
}

func TestMemoryUIDLimiterPoliciesAndEscalation(t *testing.T) {
	now := time.Date(2026, 12, 26, 12, 0, 0, 0, time.UTC)
	lim := NewMemoryUIDLimiter()
	lim.now = func() time.Time { return now }
	ctx := context.Background()

	// Transactions policy: 1 / 15m, 4 / day, 15 / week.
	ok, _, err := lim.AllowAndConsume(ctx, "uid-1", "tx:chain-alpha:root", PolicyTransactions)
	if err != nil || !ok {
		t.Fatalf("expected first tx call allowed, got ok=%v err=%v", ok, err)
	}
	ok, retry, err := lim.AllowAndConsume(ctx, "uid-1", "tx:chain-alpha:root", PolicyTransactions)
	if err != nil || ok || retry <= 0 {
		t.Fatalf("expected 2nd tx call within 15m blocked, got ok=%v retry=%v err=%v", ok, retry, err)
	}

	// Strike escalation: 3 strikes -> 15m -> 1h -> 24h.
	for i := 0; i < 2; i++ {
		dur, err := lim.RecordStrike(ctx, "uid-bad")
		if err != nil || dur != 0 {
			t.Fatalf("unexpected strike %d result: dur=%v err=%v", i+1, dur, err)
		}
	}
	dur, err := lim.RecordStrike(ctx, "uid-bad")
	if err != nil || dur != 15*time.Minute {
		t.Fatalf("expected 15m UID block, got dur=%v err=%v", dur, err)
	}
	blocked, retry, err := lim.CheckBlock(ctx, "uid-bad")
	if err != nil || !blocked || retry != 15*time.Minute {
		t.Fatalf("expected active UID block, got blocked=%v retry=%v err=%v", blocked, retry, err)
	}

	now = now.Add(16 * time.Minute)
	for i := 0; i < 2; i++ {
		_, _ = lim.RecordStrike(ctx, "uid-bad")
	}
	if dur, _ := lim.RecordStrike(ctx, "uid-bad"); dur != time.Hour {
		t.Fatalf("expected 1h escalation, got %v", dur)
	}
}
