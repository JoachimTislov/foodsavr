package server_test

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/auth"
	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/cache"
	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/config"
	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/crypto"
	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/providers"
	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/ratelimit"
	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/server"
	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/store"
)

type stubAuthVerifier struct {
	users map[string]*auth.VerifiedUser
}

func (s *stubAuthVerifier) VerifyIDToken(_ context.Context, idToken string) (*auth.VerifiedUser, error) {
	u, ok := s.users[idToken]
	if !ok {
		return nil, errors.New("invalid token")
	}
	return u, nil
}

type stubAppCheck struct {
	validToken string
}

func (s *stubAppCheck) Verify(_ context.Context, rawToken string) (string, error) {
	if rawToken == s.validToken && rawToken != "" {
		return "app-1", nil
	}
	return "", errors.New("invalid app check")
}

func newTestServer(t *testing.T, customProvidersJSON string, enforceAppCheck bool, logBuf *bytes.Buffer) (*server.Server, *store.MemoryTokenStore) {
	t.Helper()
	key := make([]byte, 32)
	for i := range key {
		key[i] = byte(i + 1)
	}
	cipher, err := crypto.NewTokenCipher(key)
	if err != nil {
		t.Fatalf("NewTokenCipher: %v", err)
	}
	tokenStore := store.NewMemoryTokenStore(cipher)

	cfg := &config.Config{
		AppEnv:                   config.EnvTest,
		Port:                     "8080",
		AllowMockProviders:       customProvidersJSON == "",
		AppCheckEnforce:          enforceAppCheck,
		AllowedOrigins:           []string{"https://app.example.test"},
		AllowedOriginSet:         map[string]struct{}{"https://app.example.test": {}},
		TokenEncryptionKey:       key,
		QAEntitlementUIDs:        map[string]struct{}{"qa-user": {}},
		IntegrationProvidersJSON: customProvidersJSON,
	}

	reg, err := providers.NewRegistry(cfg, nil)
	if err != nil {
		t.Fatalf("NewRegistry: %v", err)
	}

	ssrfClient := providers.NewSSRFClient(false, true)
	provClient := providers.NewClient(ssrfClient)

	if logBuf == nil {
		logBuf = &bytes.Buffer{}
	}
	logger := slog.New(slog.NewJSONHandler(logBuf, nil))

	srv := server.New(cfg, server.Dependencies{
		AuthVerifier: &stubAuthVerifier{
			users: map[string]*auth.VerifiedUser{
				"pro-token":  {UID: "pro-user", Claims: map[string]any{"plan": "pro"}},
				"qa-token":   {UID: "qa-user"},
				"free-token": {UID: "free-user", Claims: map[string]any{"plan": "free"}},
			},
		},
		AppCheck:        &stubAppCheck{validToken: "valid-appcheck"},
		Entitlement:     auth.NewEntitlementChecker(true, cfg.QAEntitlementUIDs, nil),
		IPLimiter:       ratelimit.NewIPLimiter(),
		UIDLimiter:      ratelimit.NewMemoryUIDLimiter(),
		TokenStore:      tokenStore,
		Registry:        reg,
		ProviderClient:  provClient,
		EnrichmentCache: cache.NewMultiTierEnrichmentCache(128, nil),
		TxCache:         cache.NewTransactionCache(128, nil),
		Logger:          logger,
	})
	return srv, tokenStore
}

func doReq(srv http.Handler, method, path, body, authToken, appCheck, origin, etag string) *httptest.ResponseRecorder {
	var rBody *bytes.Reader
	if body != "" {
		rBody = bytes.NewReader([]byte(body))
	} else {
		rBody = bytes.NewReader(nil)
	}
	req := httptest.NewRequest(method, path, rBody)
	req.RemoteAddr = "203.0.113.10:12345"
	if authToken != "" {
		req.Header.Set("Authorization", "Bearer "+authToken)
	}
	if appCheck != "" {
		req.Header.Set("X-Firebase-AppCheck", appCheck)
	}
	if origin != "" {
		req.Header.Set("Origin", origin)
	}
	if etag != "" {
		req.Header.Set("If-None-Match", etag)
	}
	if body != "" {
		req.Header.Set("Content-Type", "application/json")
	}
	rec := httptest.NewRecorder()
	srv.ServeHTTP(rec, req)
	return rec
}

func TestHealthAndSecurityHeadersAndCORS(t *testing.T) {
	srv, _ := newTestServer(t, "", true, nil)

	rec := doReq(srv, http.MethodGet, "/health", "", "", "", "https://app.example.test", "")
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200, got %d", rec.Code)
	}
	if got := rec.Header().Get("Cache-Control"); got != "no-store" {
		t.Fatalf("expected no-store, got %q", got)
	}
	if got := rec.Header().Get("X-Content-Type-Options"); got != "nosniff" {
		t.Fatalf("missing nosniff header: %q", got)
	}
	if got := rec.Header().Get("X-Frame-Options"); got != "DENY" {
		t.Fatalf("missing X-Frame-Options: %q", got)
	}
	if got := rec.Header().Get("Content-Security-Policy"); got != "default-src 'none'" {
		t.Fatalf("missing CSP: %q", got)
	}
	if got := rec.Header().Get("Access-Control-Allow-Origin"); got != "https://app.example.test" {
		t.Fatalf("unexpected ACAO: %q", got)
	}

	// Disallowed CORS preflight rejected with 403.
	optDenied := doReq(srv, http.MethodOptions, "/integrations/capabilities", "", "", "", "https://evil.example", "")
	if optDenied.Code != http.StatusForbidden {
		t.Fatalf("expected 403 on disallowed origin preflight, got %d", optDenied.Code)
	}

	// Allowed CORS preflight succeeds with 204 without auth headers.
	optOK := doReq(srv, http.MethodOptions, "/integrations/capabilities", "", "", "", "https://app.example.test", "")
	if optOK.Code != http.StatusNoContent {
		t.Fatalf("expected 204 on allowed origin preflight, got %d", optOK.Code)
	}
}

func TestAuthAppCheckAndEntitlements(t *testing.T) {
	srv, _ := newTestServer(t, "", true, nil)

	// Missing App Check -> 401
	rec := doReq(srv, http.MethodGet, "/integrations/capabilities", "", "pro-token", "", "", "")
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 without app check, got %d", rec.Code)
	}

	// Invalid App Check -> 401
	rec = doReq(srv, http.MethodGet, "/integrations/capabilities", "", "pro-token", "bad-ac", "", "")
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 on bad app check, got %d", rec.Code)
	}

	// Free plan -> 403, then 3rd strike triggers 429 lockout on 4th attempt
	for i := 0; i < 3; i++ {
		rec = doReq(srv, http.MethodGet, "/integrations/capabilities", "", "free-token", "valid-appcheck", "", "")
		if rec.Code != http.StatusForbidden {
			t.Fatalf("attempt %d: expected 403 for free user, got %d", i+1, rec.Code)
		}
	}
	rec = doReq(srv, http.MethodGet, "/integrations/capabilities", "", "free-token", "valid-appcheck", "", "")
	if rec.Code != http.StatusTooManyRequests {
		t.Fatalf("expected 429 progressive lockout for free-user, got %d", rec.Code)
	}

	// QA allowlist user works in test mode (from a non-locked-out IP)
	qaReq := httptest.NewRequest(http.MethodGet, "/integrations/capabilities", nil)
	qaReq.RemoteAddr = "203.0.113.11:12345"
	qaReq.Header.Set("Authorization", "Bearer qa-token")
	qaReq.Header.Set("X-Firebase-AppCheck", "valid-appcheck")
	rec = httptest.NewRecorder()
	srv.ServeHTTP(rec, qaReq)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 for QA user, got %d (%s)", rec.Code, rec.Body.String())
	}
	var snap map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &snap); err != nil {
		t.Fatalf("decode capabilities: %v", err)
	}
	if _, ok := snap["stores"]; !ok {
		t.Fatalf("expected stores key in CapabilitiesSnapshot, got %v", snap)
	}
	if got := rec.Header().Get("Cache-Control"); !strings.Contains(got, "public, max-age=3600") {
		t.Fatalf("unexpected Cache-Control for capabilities: %q", got)
	}
	etag := rec.Header().Get("ETag")
	if etag == "" {
		t.Fatal("expected ETag header on capabilities")
	}

	// ETag 304 Not Modified
	qaReq304 := httptest.NewRequest(http.MethodGet, "/integrations/capabilities", nil)
	qaReq304.RemoteAddr = "203.0.113.11:12345"
	qaReq304.Header.Set("Authorization", "Bearer qa-token")
	qaReq304.Header.Set("X-Firebase-AppCheck", "valid-appcheck")
	qaReq304.Header.Set("If-None-Match", etag)
	rec304 := httptest.NewRecorder()
	srv.ServeHTTP(rec304, qaReq304)
	if rec304.Code != http.StatusNotModified {
		t.Fatalf("expected 304 on matching ETag, got %d", rec304.Code)
	}
}

func TestTokenLifecycleAndSecretRedaction(t *testing.T) {
	var logs bytes.Buffer
	srv, _ := newTestServer(t, "", false, &logs)

	// Reject unknown fields
	badFields := doReq(srv, http.MethodPut, "/integrations/chain-alpha/tokens",
		`{"accessToken":"a","refreshToken":"r","consentVersion":"v1","extraField":1}`, "pro-token", "", "", "")
	if badFields.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for unknown JSON field, got %d", badFields.Code)
	}

	// Reject >16 KiB payload
	oversized := `{"accessToken":"` + strings.Repeat("a", 17*1024) + `","refreshToken":"r","consentVersion":"v1"}`
	tooBig := doReq(srv, http.MethodPut, "/integrations/chain-alpha/tokens", oversized, "pro-token", "", "", "")
	if tooBig.Code != http.StatusRequestEntityTooLarge {
		t.Fatalf("expected 413 for oversized body, got %d", tooBig.Code)
	}

	// PUT tokens
	secretAccess := "super-secret-access-token-value"
	secretRefresh := "super-secret-refresh-token-value"
	putBody := `{"accessToken":"` + secretAccess + `","refreshToken":"` + secretRefresh + `","consentVersion":"v1","memberLabel":"Card 42"}`
	putRec := doReq(srv, http.MethodPut, "/integrations/chain-alpha/tokens", putBody, "pro-token", "", "", "")
	if putRec.Code != http.StatusOK {
		t.Fatalf("PUT tokens failed: %d (%s)", putRec.Code, putRec.Body.String())
	}
	if strings.Contains(putRec.Body.String(), secretAccess) || strings.Contains(putRec.Body.String(), secretRefresh) {
		t.Fatal("PUT tokens response echoed secret token values")
	}

	// GET /integrations/connections caches 60s (private) + ETag
	connRec := doReq(srv, http.MethodGet, "/integrations/connections", "", "pro-token", "", "", "")
	if connRec.Code != http.StatusOK {
		t.Fatalf("GET connections failed: %d", connRec.Code)
	}
	if cc := connRec.Header().Get("Cache-Control"); cc != "private, max-age=60" {
		t.Fatalf("expected private max-age=60 on connections, got %q", cc)
	}
	conn304 := doReq(srv, http.MethodGet, "/integrations/connections", "", "pro-token", "", "", connRec.Header().Get("ETag"))
	if conn304.Code != http.StatusNotModified {
		t.Fatalf("expected 304 on connections ETag match, got %d", conn304.Code)
	}

	// GET /integrations/chain-alpha/status
	statusRec := doReq(srv, http.MethodGet, "/integrations/chain-alpha/status", "", "pro-token", "", "", "")
	if statusRec.Code != http.StatusOK {
		t.Fatalf("GET status failed: %d", statusRec.Code)
	}
	if !strings.Contains(statusRec.Body.String(), `"connected"`) {
		t.Fatalf("expected connected state, got %s", statusRec.Body.String())
	}

	// DELETE tokens invalidates connections cache & returns 204
	delRec := doReq(srv, http.MethodDelete, "/integrations/chain-alpha/tokens", "", "pro-token", "", "", "")
	if delRec.Code != http.StatusNoContent {
		t.Fatalf("DELETE tokens failed: %d (%s)", delRec.Code, delRec.Body.String())
	}

	connAfter := doReq(srv, http.MethodGet, "/integrations/connections", "", "pro-token", "", "", "")
	if strings.Contains(connAfter.Body.String(), `"connected"`) {
		t.Fatalf("expected connections cache invalidated after DELETE, got %s", connAfter.Body.String())
	}

	// Verify logs never contain token secrets
	logStr := logs.String()
	if strings.Contains(logStr, secretAccess) || strings.Contains(logStr, secretRefresh) || strings.Contains(logStr, "pro-token") {
		t.Fatalf("logs leaked sensitive token material: %s", logStr)
	}
}

func TestTransactionsRefreshSingleflightAndPagination(t *testing.T) {
	var txCalls atomic.Int32
	var refreshCalls atomic.Int32
	var forceExpired atomic.Bool
	forceExpired.Store(true)

	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/tx":
			if forceExpired.Load() && r.Header.Get("Authorization") != "Bearer fresh-access" {
				w.WriteHeader(http.StatusUnauthorized)
				return
			}
			txCalls.Add(1)
			cursor := r.URL.Query().Get("since")
			nextCursor := "page-2"
			if cursor == "page-2" {
				nextCursor = ""
			}
			_ = json.NewEncoder(w).Encode(map[string]any{
				"cursor": nextCursor,
				"transactions": []map[string]any{
					{
						"externalId": "tx-" + cursor,
						"chain":      "Chain Gamma",
						"lines": []map[string]any{
							{"externalId": "line-1", "name": "Apples", "quantity": 2},
						},
					},
				},
			})
		case "/oauth/token":
			refreshCalls.Add(1)
			_ = json.NewEncoder(w).Encode(map[string]any{
				"access_token":  "fresh-access",
				"refresh_token": "fresh-refresh",
				"expires_in":    3600,
			})
		default:
			w.WriteHeader(http.StatusNotFound)
		}
	}))
	defer upstream.Close()

	provDoc := `{
		"providers": {
			"chain-gamma": {
				"sourceId": "chain-gamma",
				"displayName": "Chain Gamma",
				"capabilities": ["purchaseHistory", "loyaltyCode"],
				"transactions": {
					"url": "` + upstream.URL + `/tx",
					"cursorParam": "since",
					"responseMapping": {}
				},
				"oauthRefresh": {
					"tokenUrl": "` + upstream.URL + `/oauth/token",
					"clientId": "client-1"
				}
			}
		}
	}`
	srv, _ := newTestServer(t, provDoc, false, nil)

	// Before connecting -> 403 not_connected
	unlinked := doReq(srv, http.MethodGet, "/integrations/chain-gamma/transactions", "", "pro-token", "", "", "")
	if unlinked.Code != http.StatusForbidden || !strings.Contains(unlinked.Body.String(), "not_connected") {
		t.Fatalf("expected 403 not_connected, got %d (%s)", unlinked.Code, unlinked.Body.String())
	}

	// Link account with stale token
	putRec := doReq(srv, http.MethodPut, "/integrations/chain-gamma/tokens",
		`{"accessToken":"stale-access","refreshToken":"rt-1","consentVersion":"v1"}`, "pro-token", "", "", "")
	if putRec.Code != http.StatusOK {
		t.Fatalf("PUT failed: %d", putRec.Code)
	}

	// Concurrent initial sync requests deduplicated via singleflight + auto OAuth refresh
	var wg sync.WaitGroup
	for i := 0; i < 4; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			rec := doReq(srv, http.MethodGet, "/integrations/chain-gamma/transactions", "", "pro-token", "", "", "")
			if rec.Code != http.StatusOK {
				t.Errorf("concurrent tx failed: %d (%s)", rec.Code, rec.Body.String())
			}
			if cc := rec.Header().Get("Cache-Control"); cc != "private, max-age=900" {
				t.Errorf("unexpected tx Cache-Control: %q", cc)
			}
		}()
	}
	wg.Wait()

	if got := txCalls.Load(); got != 1 {
		t.Fatalf("expected 1 upstream tx call via singleflight, got %d", got)
	}
	if got := refreshCalls.Load(); got != 1 {
		t.Fatalf("expected 1 OAuth refresh call, got %d", got)
	}

	// Pagination with ?since=page-2 succeeds within the same 15m window
	p2 := doReq(srv, http.MethodGet, "/integrations/chain-gamma/transactions?since=page-2", "", "pro-token", "", "", "")
	if p2.Code != http.StatusOK {
		t.Fatalf("expected cursor page-2 200, got %d (%s)", p2.Code, p2.Body.String())
	}

	// Cached initial call returns 304 on ETag
	cachedTx := doReq(srv, http.MethodGet, "/integrations/chain-gamma/transactions", "", "pro-token", "", "", "")
	etag := cachedTx.Header().Get("ETag")
	tx304 := doReq(srv, http.MethodGet, "/integrations/chain-gamma/transactions", "", "pro-token", "", "", etag)
	if tx304.Code != http.StatusNotModified {
		t.Fatalf("expected 304 on cached transactions, got %d", tx304.Code)
	}
}

func TestLoyaltyCodeAndEnrichmentCaching(t *testing.T) {
	var enrichCalls atomic.Int32
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/enrich/7038010001234":
			enrichCalls.Add(1)
			_ = json.NewEncoder(w).Encode(map[string]any{
				"shelfLifeDays":      7,
				"storageTemperature": "chilled",
			})
		case "/enrich/9999999999999":
			enrichCalls.Add(1)
			w.WriteHeader(http.StatusNotFound)
		default:
			w.WriteHeader(http.StatusNotFound)
		}
	}))
	defer upstream.Close()

	provDoc := `{
		"providers": {},
		"enrichment": {
			"url": "` + upstream.URL + `/enrich/{gtin}",
			"responseMapping": {}
		}
	}`
	srv, _ := newTestServer(t, provDoc, false, nil)

	// Invalid GTIN -> 400
	badGtin := doReq(srv, http.MethodGet, "/enrichment/products/abc", "", "pro-token", "", "", "")
	if badGtin.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for invalid GTIN, got %d", badGtin.Code)
	}

	// Positive enrichment cached
	hit1 := doReq(srv, http.MethodGet, "/enrichment/products/7038010001234", "", "pro-token", "", "", "")
	if hit1.Code != http.StatusOK {
		t.Fatalf("expected 200 on enrichment hit, got %d (%s)", hit1.Code, hit1.Body.String())
	}
	if cc := hit1.Header().Get("Cache-Control"); !strings.Contains(cc, "public, max-age=86400") {
		t.Fatalf("unexpected enrichment Cache-Control: %q", cc)
	}
	hit2 := doReq(srv, http.MethodGet, "/enrichment/products/7038010001234", "", "pro-token", "", "", hit1.Header().Get("ETag"))
	if hit2.Code != http.StatusNotModified {
		t.Fatalf("expected 304 on enrichment ETag match, got %d", hit2.Code)
	}
	if enrichCalls.Load() != 1 {
		t.Fatalf("expected 1 upstream enrichment call, got %d", enrichCalls.Load())
	}

	// Negative enrichment 404 cached for 24h
	miss1 := doReq(srv, http.MethodGet, "/enrichment/products/9999999999999", "", "pro-token", "", "", "")
	if miss1.Code != http.StatusNotFound {
		t.Fatalf("expected 404, got %d", miss1.Code)
	}
	miss2 := doReq(srv, http.MethodGet, "/enrichment/products/9999999999999", "", "pro-token", "", "", "")
	if miss2.Code != http.StatusNotFound {
		t.Fatalf("expected cached 404, got %d", miss2.Code)
	}
	if enrichCalls.Load() != 2 {
		t.Fatalf("expected negative cache to avoid second upstream 404 call, got %d total calls", enrichCalls.Load())
	}

	// Mock loyalty code static vs rotating
	mockSrv, _ := newTestServer(t, "", false, nil)
	_ = doReq(mockSrv, http.MethodPut, "/integrations/chain-alpha/tokens",
		`{"accessToken":"a","refreshToken":"r","consentVersion":"v1"}`, "pro-token", "", "", "")
	_ = doReq(mockSrv, http.MethodPut, "/integrations/chain-beta/tokens",
		`{"accessToken":"a","refreshToken":"r","consentVersion":"v1"}`, "pro-token", "", "", "")

	staticCode := doReq(mockSrv, http.MethodGet, "/integrations/chain-alpha/loyalty-code?mode=staticOffline", "", "pro-token", "", "", "")
	if staticCode.Code != http.StatusOK || staticCode.Header().Get("Cache-Control") != "private, max-age=86400" {
		t.Fatalf("unexpected static loyalty response: code=%d cc=%q", staticCode.Code, staticCode.Header().Get("Cache-Control"))
	}

	rotCode := doReq(mockSrv, http.MethodGet, "/integrations/chain-beta/loyalty-code?mode=payment", "", "pro-token", "", "", "")
	if rotCode.Code != http.StatusOK || !strings.HasPrefix(rotCode.Header().Get("Cache-Control"), "private, max-age=") {
		t.Fatalf("unexpected rotating loyalty response: code=%d cc=%q", rotCode.Code, rotCode.Header().Get("Cache-Control"))
	}

	badMode := doReq(mockSrv, http.MethodGet, "/integrations/chain-alpha/loyalty-code?mode=bogus", "", "pro-token", "", "", "")
	if badMode.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for invalid loyalty mode, got %d", badMode.Code)
	}
}

func TestIPPreAuthLockoutWithRightmostXFF(t *testing.T) {
	srv, _ := newTestServer(t, "", false, nil)

	for i := 0; i < 5; i++ {
		req := httptest.NewRequest(http.MethodGet, "/integrations/capabilities", nil)
		// Spoofed left entry changes every time, real rightmost client IP is constant.
		req.Header.Set("X-Forwarded-For", "198.51.100."+string(rune('1'+i))+", 192.0.2.77")
		rec := httptest.NewRecorder()
		srv.ServeHTTP(rec, req)
		if rec.Code != http.StatusUnauthorized {
			t.Fatalf("strike %d: expected 401, got %d", i+1, rec.Code)
		}
	}

	// 6th request from same rightmost IP should be locked out immediately with 429 before auth.
	req := httptest.NewRequest(http.MethodGet, "/integrations/capabilities", nil)
	req.Header.Set("X-Forwarded-For", "198.51.100.99, 192.0.2.77")
	req.Header.Set("Authorization", "Bearer pro-token")
	rec := httptest.NewRecorder()
	srv.ServeHTTP(rec, req)
	if rec.Code != http.StatusTooManyRequests {
		t.Fatalf("expected 429 IP lockout even with valid bearer token, got %d", rec.Code)
	}
}

func TestClientIPExtraction(t *testing.T) {
	req := httptest.NewRequest(http.MethodGet, "/health", nil)
	req.Header.Set("X-Forwarded-For", "bad-ip, 198.51.100.2, 203.0.113.5")
	if got := server.ClientIP(req); got != "203.0.113.5" {
		t.Fatalf("expected rightmost valid XFF IP 203.0.113.5, got %q", got)
	}
}

func TestNeedsReconnectOnFailedRefresh(t *testing.T) {
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusUnauthorized)
	}))
	defer upstream.Close()

	provDoc := `{
		"providers": {
			"chain-delta": {
				"sourceId": "chain-delta",
				"displayName": "Chain Delta",
				"capabilities": ["purchaseHistory"],
				"transactions": {
					"url": "` + upstream.URL + `/tx",
					"responseMapping": {}
				},
				"oauthRefresh": {
					"tokenUrl": "` + upstream.URL + `/oauth/token"
				}
			}
		}
	}`
	srv, _ := newTestServer(t, provDoc, false, nil)

	expiredAt := time.Now().Add(-time.Minute).UTC().Format(time.RFC3339)
	putRec := doReq(srv, http.MethodPut, "/integrations/chain-delta/tokens",
		`{"accessToken":"old-at","refreshToken":"revoked-rt","expiresAt":"`+expiredAt+`","consentVersion":"v1"}`,
		"pro-token", "", "", "")
	if putRec.Code != http.StatusOK {
		t.Fatalf("PUT failed: %d", putRec.Code)
	}

	txRec := doReq(srv, http.MethodGet, "/integrations/chain-delta/transactions", "", "pro-token", "", "", "")
	if txRec.Code != http.StatusForbidden || !strings.Contains(txRec.Body.String(), "reconnect_required") {
		t.Fatalf("expected 403 reconnect_required, got %d (%s)", txRec.Code, txRec.Body.String())
	}

	statusRec := doReq(srv, http.MethodGet, "/integrations/chain-delta/status", "", "pro-token", "", "", "")
	if statusRec.Code != http.StatusOK || !strings.Contains(statusRec.Body.String(), `"needsReconnect"`) {
		t.Fatalf("expected needsReconnect status after failed refresh, got %d (%s)", statusRec.Code, statusRec.Body.String())
	}
}

