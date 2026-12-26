package providers

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"sync/atomic"
	"testing"
	"time"

	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/config"
)

func TestSSRFClientBlocksPrivateAndMetadataTargets(t *testing.T) {
	prodClient := NewSSRFClient(true, false)
	blocked := []string{
		"http://example.com/path",
		"https://127.0.0.1/admin",
		"https://10.0.0.1/internal",
		"https://169.254.169.254/latest/meta-data/",
		"https://metadata.google.internal/computeMetadata/v1/",
		"https://[::1]/local",
		"ftp://example.com/file",
		"https://user:pass@example.com/file",
	}
	for _, raw := range blocked {
		if _, err := prodClient.ValidateURL(raw); err == nil {
			t.Fatalf("expected SSRF validation error for %q", raw)
		}
	}
	if _, err := prodClient.ValidateURL("https://api.example.com/v1/data"); err != nil {
		t.Fatalf("expected valid https URL to pass, got: %v", err)
	}
}

type stubSecretLoader struct {
	calls atomic.Int32
	val   string
}

func (s *stubSecretLoader) AccessSecretVersion(_ context.Context, _ string) (string, error) {
	s.calls.Add(1)
	return s.val, nil
}

func TestRegistrySecretManager15mCache(t *testing.T) {
	now := time.Date(2026, 12, 26, 12, 0, 0, 0, time.UTC)
	loader := &stubSecretLoader{
		val: `{"providers":{"chain-alpha":{"sourceId":"chain-alpha","displayName":"Chain Alpha","capabilities":["loyaltyCode"]}}}`,
	}
	cfg := &config.Config{
		AppEnv:                     config.EnvProduction,
		IntegrationProvidersSecret: "projects/p/secrets/s/versions/latest",
	}
	reg, err := NewRegistry(cfg, loader)
	if err != nil {
		t.Fatalf("NewRegistry: %v", err)
	}
	reg.now = func() time.Time { return now }
	reg.loadedAt = now

	if loader.calls.Load() != 1 {
		t.Fatalf("expected 1 startup secret load, got %d", loader.calls.Load())
	}

	// Within 15m: 0 Secret Manager calls.
	for i := 0; i < 5; i++ {
		if _, err := reg.Snapshot(context.Background()); err != nil {
			t.Fatalf("Snapshot: %v", err)
		}
	}
	if loader.calls.Load() != 1 {
		t.Fatalf("expected 0 per-request secret calls within 15m, got %d total", loader.calls.Load())
	}

	// After 15m: refreshes once.
	now = now.Add(16 * time.Minute)
	if _, err := reg.Snapshot(context.Background()); err != nil {
		t.Fatalf("Snapshot after 15m: %v", err)
	}
	if loader.calls.Load() != 2 {
		t.Fatalf("expected refresh after 15m, got %d calls", loader.calls.Load())
	}
}

func TestGenericClientFetchesFromConfiguredUpstream(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/tx":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"nextCursor": "c2",
				"items": []map[string]any{
					{
						"id":    "tx-1",
						"chain": "Chain Alpha",
						"lines": []map[string]any{
							{"id": "l1", "name": "Apples", "quantity": 3, "barcode": "7038010001234"},
						},
					},
				},
			})
		case "/loyalty":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"code":        "2901234567892",
				"format":      "ean13",
				"memberLabel": "Member 42",
			})
		default:
			http.NotFound(w, r)
		}
	}))
	defer srv.Close()

	client := NewClient(NewSSRFClient(false, true))
	spec := ProviderSpec{
		SourceID:    "chain-alpha",
		DisplayName: "Chain Alpha",
		Transactions: &TransactionsEndpointSpec{
			URL:         srv.URL + "/tx",
			CursorParam: "since",
			ResponseMapping: TxMappingSpec{
				ItemsPath:  "items",
				CursorPath: "nextCursor",
			},
		},
		LoyaltyCode: &LoyaltyEndpointSpec{
			URL:       srv.URL + "/loyalty",
			ModeParam: "mode",
		},
	}

	page, err := client.FetchTransactions(context.Background(), spec, "at-1", "c1")
	if err != nil {
		t.Fatalf("FetchTransactions: %v", err)
	}
	if page.Cursor != "c2" || len(page.Transactions) != 1 || page.Transactions[0].Lines[0].Quantity != 3 {
		t.Fatalf("unexpected page: %+v", page)
	}

	code, err := client.FetchLoyaltyCode(context.Background(), spec, "at-1", "staticOffline", "")
	if err != nil {
		t.Fatalf("FetchLoyaltyCode: %v", err)
	}
	if code.Value != "2901234567892" || code.MemberLabel != "Member 42" {
		t.Fatalf("unexpected loyalty code: %+v", code)
	}
}
