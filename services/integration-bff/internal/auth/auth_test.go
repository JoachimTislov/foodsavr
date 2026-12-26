package auth

import (
	"context"
	"crypto"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"math/big"
	"net/http"
	"net/http/httptest"
	"sync/atomic"
	"testing"
	"time"
)

func signAppCheckJWT(t *testing.T, priv *rsa.PrivateKey, kid string, claims map[string]any) string {
	t.Helper()
	headerJSON, _ := json.Marshal(map[string]any{
		"alg": "RS256",
		"kid": kid,
		"typ": "JWT",
	})
	payloadJSON, _ := json.Marshal(claims)
	h := base64.RawURLEncoding.EncodeToString(headerJSON)
	p := base64.RawURLEncoding.EncodeToString(payloadJSON)
	input := h + "." + p
	sum := sha256.Sum256([]byte(input))
	sig, err := rsa.SignPKCS1v15(rand.Reader, priv, crypto.SHA256, sum[:])
	if err != nil {
		t.Fatalf("sign jwt: %v", err)
	}
	return input + "." + base64.RawURLEncoding.EncodeToString(sig)
}

func TestAppCheckVerifierJWKSAndValidation(t *testing.T) {
	priv, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatalf("generate rsa key: %v", err)
	}
	const kid = "test-kid-1"

	var jwksCalls atomic.Int32
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		jwksCalls.Add(1)
		w.Header().Set("Cache-Control", "public, max-age=3600")
		_ = json.NewEncoder(w).Encode(map[string]any{
			"keys": []map[string]any{
				{
					"kty": "RSA",
					"kid": kid,
					"alg": "RS256",
					"n":   base64.RawURLEncoding.EncodeToString(priv.PublicKey.N.Bytes()),
					"e":   base64.RawURLEncoding.EncodeToString(big.NewInt(int64(priv.PublicKey.E)).Bytes()),
				},
			},
		})
	}))
	defer srv.Close()

	verifier := NewAppCheckVerifier("foodsavr-test", "123456789", srv.Client())
	verifier.jwksURL = srv.URL

	now := time.Now()
	validToken := signAppCheckJWT(t, priv, kid, map[string]any{
		"iss": "https://firebaseappcheck.googleapis.com/123456789",
		"sub": "1:123456789:web:abcdef",
		"aud": []string{"projects/123456789", "projects/foodsavr-test"},
		"iat": now.Add(-10 * time.Second).Unix(),
		"exp": now.Add(30 * time.Minute).Unix(),
	})

	sub, err := verifier.Verify(context.Background(), validToken)
	if err != nil {
		t.Fatalf("expected valid token, got: %v", err)
	}
	if sub != "1:123456789:web:abcdef" {
		t.Fatalf("unexpected sub: %q", sub)
	}

	// Second verification must hit in-memory JWKS cache (1 HTTP call total).
	if _, err := verifier.Verify(context.Background(), validToken); err != nil {
		t.Fatalf("second verify failed: %v", err)
	}
	if jwksCalls.Load() != 1 {
		t.Fatalf("expected 1 JWKS fetch, got %d", jwksCalls.Load())
	}

	// Expired token must fail.
	expiredToken := signAppCheckJWT(t, priv, kid, map[string]any{
		"iss": "https://firebaseappcheck.googleapis.com/123456789",
		"sub": "1:123456789:web:abcdef",
		"aud": []string{"projects/123456789"},
		"iat": now.Add(-2 * time.Hour).Unix(),
		"exp": now.Add(-1 * time.Hour).Unix(),
	})
	if _, err := verifier.Verify(context.Background(), expiredToken); err == nil {
		t.Fatal("expected expired token rejection")
	}

	// Wrong audience must fail.
	wrongAudToken := signAppCheckJWT(t, priv, kid, map[string]any{
		"iss": "https://firebaseappcheck.googleapis.com/123456789",
		"sub": "1:123456789:web:abcdef",
		"aud": []string{"projects/other-project"},
		"iat": now.Unix(),
		"exp": now.Add(10 * time.Minute).Unix(),
	})
	if _, err := verifier.Verify(context.Background(), wrongAudToken); err == nil {
		t.Fatal("expected wrong audience rejection")
	}

	// Unknown kid within cooldown must fail without refetching JWKS.
	unknownKidToken := signAppCheckJWT(t, priv, "forged-kid", map[string]any{
		"iss": "https://firebaseappcheck.googleapis.com/123456789",
		"sub": "1:123456789:web:abcdef",
		"aud": []string{"projects/123456789"},
		"iat": now.Unix(),
		"exp": now.Add(10 * time.Minute).Unix(),
	})
	if _, err := verifier.Verify(context.Background(), unknownKidToken); err == nil {
		t.Fatal("expected unknown kid rejection")
	}
	if jwksCalls.Load() != 1 {
		t.Fatalf("expected cooldown to block JWKS refetch storm, got %d", jwksCalls.Load())
	}
}

type stubEntitlementLookup struct {
	calls atomic.Int32
	grant bool
}

func (s *stubEntitlementLookup) HasCloudEntitlement(_ context.Context, _ string) (bool, error) {
	s.calls.Add(1)
	return s.grant, nil
}

func TestEntitlementCheckerClaimsFirstAndCachedFallback(t *testing.T) {
	fb := &stubEntitlementLookup{grant: true}
	checker := NewEntitlementChecker(false, map[string]struct{}{"qa-1": {}}, fb)

	// QA allowlist must be ignored when isTestEnv is false.
	ok, err := checker.Check(context.Background(), &VerifiedUser{UID: "qa-1", Claims: map[string]any{"plan": "free"}})
	if err != nil || ok {
		t.Fatalf("expected QA allowlist ignored in prod and free claim rejected, got ok=%v err=%v", ok, err)
	}
	if fb.calls.Load() != 0 {
		t.Fatalf("expected 0 fallback calls when claims decided, got %d", fb.calls.Load())
	}

	// Claims with plan=pro or family grant immediately with 0 fallback lookups.
	for _, claims := range []map[string]any{
		{"plan": "pro"},
		{"plan": "family"},
		{"tier": "pro"},
		{"entitlements": map[string]any{"cloud": true}},
		{"entitlements": []any{"cloud"}},
	} {
		ok, err := checker.Check(context.Background(), &VerifiedUser{UID: "u-pro", Claims: claims})
		if err != nil || !ok {
			t.Fatalf("expected claim %v to grant entitlement, got ok=%v err=%v", claims, ok, err)
		}
	}
	if fb.calls.Load() != 0 {
		t.Fatalf("expected 0 fallback calls for claim-based checks, got %d", fb.calls.Load())
	}

	// Absent claims fall back once and cache for 10m.
	for i := 0; i < 3; i++ {
		ok, err := checker.Check(context.Background(), &VerifiedUser{UID: "u-absent"})
		if err != nil || !ok {
			t.Fatalf("expected fallback grant, got ok=%v err=%v", ok, err)
		}
	}
	if fb.calls.Load() != 1 {
		t.Fatalf("expected exactly 1 fallback call due to 10m cache, got %d", fb.calls.Load())
	}

	// In test mode, QA allowlist grants immediately.
	testChecker := NewEntitlementChecker(true, map[string]struct{}{"qa-1": {}}, nil)
	ok, err = testChecker.Check(context.Background(), &VerifiedUser{UID: "qa-1"})
	if err != nil || !ok {
		t.Fatalf("expected QA allowlist grant in test mode, got ok=%v err=%v", ok, err)
	}
}
