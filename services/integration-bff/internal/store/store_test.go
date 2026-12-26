package store

import (
	"context"
	"testing"
	"time"

	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/config"
	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/crypto"
)

func TestMemoryTokenStoreLifecycle(t *testing.T) {
	key := make([]byte, 32)
	for i := range key {
		key[i] = byte(i + 1)
	}
	cipher, err := crypto.NewTokenCipher(key)
	if err != nil {
		t.Fatalf("NewTokenCipher: %v", err)
	}
	st := NewMemoryTokenStore(cipher)
	ctx := context.Background()
	exp := time.Date(2026, 12, 27, 12, 0, 0, 0, time.UTC)

	created, err := st.Put(ctx, "uid-1", "chain-alpha", TokenInput{
		AccessToken:    "at-1",
		RefreshToken:   "rt-1",
		IDToken:        "id-1",
		ExpiresAt:      &exp,
		ConsentVersion: "2026-12",
		MemberLabel:    "Gold",
	})
	if err != nil {
		t.Fatalf("Put: %v", err)
	}
	if created.State != StateConnected || created.Tokens.AccessToken != "at-1" {
		t.Fatalf("unexpected created record: %+v", created)
	}

	metaList, err := st.ListMetadata(ctx, "uid-1")
	if err != nil || len(metaList) != 1 {
		t.Fatalf("expected 1 metadata record, got %v err=%v", metaList, err)
	}
	if metaList[0].Tokens != nil {
		t.Fatal("ListMetadata must not decrypt token payloads")
	}

	got, ok, err := st.Get(ctx, "uid-1", "chain-alpha", true)
	if err != nil || !ok || got.Tokens == nil || got.Tokens.RefreshToken != "rt-1" {
		t.Fatalf("expected decrypted tokens, got ok=%v err=%v conn=%+v", ok, err, got)
	}

	if err := st.MarkNeedsReconnect(ctx, "uid-1", "chain-alpha"); err != nil {
		t.Fatalf("MarkNeedsReconnect: %v", err)
	}
	got2, _, _ := st.Get(ctx, "uid-1", "chain-alpha", false)
	if got2.State != StateNeedsReconnect {
		t.Fatalf("expected needsReconnect state, got %q", got2.State)
	}

	if err := st.Delete(ctx, "uid-1", "chain-alpha"); err != nil {
		t.Fatalf("Delete: %v", err)
	}
	if _, ok, _ := st.Get(ctx, "uid-1", "chain-alpha", false); ok {
		t.Fatal("expected deleted token to be absent")
	}
}

func TestMaintenanceLimitsDifferByEnv(t *testing.T) {
	testBatch, testMax := MaintenanceLimits(config.EnvTest)
	prodBatch, prodMax := MaintenanceLimits(config.EnvProduction)
	if testBatch <= 0 || testMax <= 0 || prodBatch <= testBatch || prodMax <= testMax {
		t.Fatalf("unexpected maintenance limits: test=(%d,%d) prod=(%d,%d)", testBatch, testMax, prodBatch, prodMax)
	}
}
