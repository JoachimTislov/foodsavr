package providers

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"regexp"
	"sort"
	"sync"
	"time"

	secretmanager "cloud.google.com/go/secretmanager/apiv1"
	"cloud.google.com/go/secretmanager/apiv1/secretmanagerpb"
	"golang.org/x/sync/singleflight"

	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/config"
)

const secretRefreshInterval = 15 * time.Minute

var SourceIDPattern = regexp.MustCompile(`^[a-z0-9][a-z0-9_-]{1,31}$`)

// ProvidersDocument is the runtime JSON contract injected via
// INTEGRATION_PROVIDERS_JSON (Secret Manager). No store hostnames, client IDs,
// or headers live in the repository.
type ProvidersDocument struct {
	Providers  map[string]ProviderSpec `json:"providers"`
	Enrichment *EnrichmentSpec         `json:"enrichment,omitempty"`
}

// ProviderSpec configures one generic grocery/loyalty integration source.
type ProviderSpec struct {
	SourceID         string                    `json:"sourceId"`
	DisplayName      string                    `json:"displayName"`
	Capabilities     []string                  `json:"capabilities"`
	CapabilityStates *ProviderCapabilityConfig `json:"capabilityStates,omitempty"`
	Transactions     *TransactionsEndpointSpec `json:"transactions,omitempty"`
	LoyaltyCode      *LoyaltyEndpointSpec      `json:"loyaltyCode,omitempty"`
	OAuthRefresh     *OAuthRefreshSpec         `json:"oauthRefresh,omitempty"`
	OAuthRevoke      *OAuthRevokeSpec          `json:"oauthRevoke,omitempty"`
	MockMode         bool                      `json:"-"`
}

type ProviderCapabilityConfig struct {
	StoreState   *CapabilityStateSpec           `json:"storeState,omitempty"`
	Capabilities map[string]CapabilityStateSpec `json:"capabilities,omitempty"`
}

type CapabilityStateSpec struct {
	Availability        string `json:"availability"`
	Reason              string `json:"reason,omitempty"`
	RetryAfterSeconds   *int   `json:"retryAfterSeconds,omitempty"`
	ConsecutiveFailures int    `json:"consecutiveFailures,omitempty"`
	ConsecutivePasses   int    `json:"consecutivePasses,omitempty"`
	OperatorAlertActive bool   `json:"operatorAlertActive,omitempty"`
}

type TransactionsEndpointSpec struct {
	URL             string            `json:"url"`
	Method          string            `json:"method,omitempty"`
	CursorParam     string            `json:"cursorParam,omitempty"`
	Headers         map[string]string `json:"headers,omitempty"`
	AuthHeader      string            `json:"authHeader,omitempty"`
	AuthPrefix      string            `json:"authPrefix,omitempty"`
	ResponseMapping TxMappingSpec     `json:"responseMapping"`
}

type TxMappingSpec struct {
	ItemsPath         string `json:"itemsPath,omitempty"`
	CursorPath        string `json:"cursorPath,omitempty"`
	TxIDField         string `json:"txIdField,omitempty"`
	ChainField        string `json:"chainField,omitempty"`
	DefaultChain      string `json:"defaultChain,omitempty"`
	LinesField        string `json:"linesField,omitempty"`
	LineIDField       string `json:"lineIdField,omitempty"`
	LineNameField     string `json:"lineNameField,omitempty"`
	LineQuantityField string `json:"lineQuantityField,omitempty"`
	LineBarcodeField  string `json:"lineBarcodeField,omitempty"`
}

type LoyaltyEndpointSpec struct {
	URL             string              `json:"url"`
	Method          string              `json:"method,omitempty"`
	ModeParam       string              `json:"modeParam,omitempty"`
	Headers         map[string]string   `json:"headers,omitempty"`
	AuthHeader      string              `json:"authHeader,omitempty"`
	AuthPrefix      string              `json:"authPrefix,omitempty"`
	DefaultFormat   string              `json:"defaultFormat,omitempty"`
	DefaultMode     string              `json:"defaultMode,omitempty"`
	ResponseMapping LoyaltyMappingSpec  `json:"responseMapping"`
}

type LoyaltyMappingSpec struct {
	ValueField       string `json:"valueField,omitempty"`
	FormatField      string `json:"formatField,omitempty"`
	ModeField        string `json:"modeField,omitempty"`
	ExpiresAtField   string `json:"expiresAtField,omitempty"`
	TTLSecondsField  string `json:"ttlSecondsField,omitempty"`
	RefreshableField string `json:"refreshableField,omitempty"`
	MemberLabelField string `json:"memberLabelField,omitempty"`
}

type OAuthRefreshSpec struct {
	TokenURL string            `json:"tokenUrl"`
	ClientID string            `json:"clientId,omitempty"`
	Headers  map[string]string `json:"headers,omitempty"`
}

type OAuthRevokeSpec struct {
	RevocationURL string            `json:"revocationUrl"`
	ClientID      string            `json:"clientId,omitempty"`
	Headers       map[string]string `json:"headers,omitempty"`
}

type EnrichmentSpec struct {
	URL             string                `json:"url"`
	Headers         map[string]string     `json:"headers,omitempty"`
	ResponseMapping EnrichmentMappingSpec `json:"responseMapping"`
}

type EnrichmentMappingSpec struct {
	ShelfLifeDaysField      string `json:"shelfLifeDaysField,omitempty"`
	StorageTemperatureField string `json:"storageTemperatureField,omitempty"`
	MinTempCelsiusField     string `json:"minTempCelsiusField,omitempty"`
	MaxTempCelsiusField     string `json:"maxTempCelsiusField,omitempty"`
	CategoryField           string `json:"categoryField,omitempty"`
}

// SecretLoader fetches raw INTEGRATION_PROVIDERS_JSON from Secret Manager.
type SecretLoader interface {
	AccessSecretVersion(ctx context.Context, name string) (string, error)
}

// GCPSecretLoader wraps cloud.google.com/go/secretmanager.
type GCPSecretLoader struct {
	client *secretmanager.Client
}

func NewGCPSecretLoader(client *secretmanager.Client) *GCPSecretLoader {
	return &GCPSecretLoader{client: client}
}

func (l *GCPSecretLoader) AccessSecretVersion(ctx context.Context, name string) (string, error) {
	if l == nil || l.client == nil {
		return "", errors.New("secret manager client not initialized")
	}
	res, err := l.client.AccessSecretVersion(ctx, &secretmanagerpb.AccessSecretVersionRequest{
		Name: name,
	})
	if err != nil {
		return "", err
	}
	if res.GetPayload() == nil {
		return "", errors.New("empty secret payload")
	}
	return string(res.GetPayload().GetData()), nil
}

// Registry caches parsed provider configurations in memory with a 15-minute
// Secret Manager refresh interval (0 per-request Secret Manager calls).
type Registry struct {
	secretName   string
	secretLoader SecretLoader
	allowMock    bool
	now          func() time.Time

	mu        sync.RWMutex
	doc       *ProvidersDocument
	loadedAt  time.Time
	sf        singleflight.Group
}

// NewRegistry initializes the provider registry from env JSON and optional
// Secret Manager resource name, falling back to generic mock providers only in
// `test` mode when ALLOW_MOCK_PROVIDERS=true and no real config is supplied.
func NewRegistry(cfg *config.Config, loader SecretLoader) (*Registry, error) {
	r := &Registry{
		secretName:   cfg.IntegrationProvidersSecret,
		secretLoader: loader,
		allowMock:    cfg.AppEnv == config.EnvTest && cfg.AllowMockProviders,
		now:          time.Now,
	}

	if cfg.IntegrationProvidersJSON != "" {
		doc, err := parseProvidersJSON(cfg.IntegrationProvidersJSON)
		if err != nil {
			return nil, fmt.Errorf("parse INTEGRATION_PROVIDERS_JSON: %w", err)
		}
		r.doc = doc
		r.loadedAt = r.now()
		return r, nil
	}

	if r.secretName != "" && loader != nil {
		raw, err := loader.AccessSecretVersion(context.Background(), r.secretName)
		if err != nil {
			return nil, fmt.Errorf("load secret %s: %w", r.secretName, err)
		}
		doc, err := parseProvidersJSON(raw)
		if err != nil {
			return nil, fmt.Errorf("parse secret %s: %w", r.secretName, err)
		}
		r.doc = doc
		r.loadedAt = r.now()
		return r, nil
	}

	if r.allowMock {
		r.doc = defaultMockProvidersDocument()
		r.loadedAt = r.now()
		return r, nil
	}

	r.doc = &ProvidersDocument{Providers: map[string]ProviderSpec{}}
	r.loadedAt = r.now()
	return r, nil
}

// Snapshot returns the current provider document, refreshing from Secret
// Manager at most once every 15 minutes when configured.
func (r *Registry) Snapshot(ctx context.Context) (*ProvidersDocument, error) {
	now := r.now()
	r.mu.RLock()
	doc := r.doc
	fresh := now.Sub(r.loadedAt) < secretRefreshInterval
	r.mu.RUnlock()

	if doc != nil && (fresh || r.secretName == "" || r.secretLoader == nil) {
		return doc, nil
	}

	val, err, _ := r.sf.Do("refresh", func() (any, error) {
		raw, fetchErr := r.secretLoader.AccessSecretVersion(ctx, r.secretName)
		if fetchErr != nil {
			return nil, fetchErr
		}
		parsed, parseErr := parseProvidersJSON(raw)
		if parseErr != nil {
			return nil, parseErr
		}
		r.mu.Lock()
		r.doc = parsed
		r.loadedAt = r.now()
		r.mu.Unlock()
		return parsed, nil
	})
	if err != nil {
		if doc != nil {
			return doc, nil
		}
		return nil, err
	}
	return val.(*ProvidersDocument), nil
}

// SortedProviderIDs returns configured source IDs in deterministic sorted order.
func (d *ProvidersDocument) SortedProviderIDs() []string {
	ids := make([]string, 0, len(d.Providers))
	for id := range d.Providers {
		ids = append(ids, id)
	}
	sort.Strings(ids)
	return ids
}

func parseProvidersJSON(raw string) (*ProvidersDocument, error) {
	var doc ProvidersDocument
	if err := json.Unmarshal([]byte(raw), &doc); err != nil {
		return nil, err
	}
	if doc.Providers == nil {
		doc.Providers = make(map[string]ProviderSpec)
	}
	normalized := make(map[string]ProviderSpec, len(doc.Providers))
	for key, spec := range doc.Providers {
		id := spec.SourceID
		if id == "" {
			id = key
		}
		if !SourceIDPattern.MatchString(id) {
			return nil, fmt.Errorf("invalid provider sourceId %q", id)
		}
		spec.SourceID = id
		if spec.DisplayName == "" {
			spec.DisplayName = id
		}
		normalized[id] = spec
	}
	doc.Providers = normalized
	return &doc, nil
}

func defaultMockProvidersDocument() *ProvidersDocument {
	return &ProvidersDocument{
		Providers: map[string]ProviderSpec{
			"chain-alpha": {
				SourceID:     "chain-alpha",
				DisplayName:  "Chain Alpha",
				Capabilities: []string{"purchaseHistory", "loyaltyCode"},
				MockMode:     true,
				Transactions: &TransactionsEndpointSpec{
					URL: "https://mock.invalid/chain-alpha/transactions",
				},
				LoyaltyCode: &LoyaltyEndpointSpec{
					URL:           "https://mock.invalid/chain-alpha/loyalty-code",
					DefaultFormat: "ean13",
					DefaultMode:   "staticOffline",
				},
			},
			"chain-beta": {
				SourceID:     "chain-beta",
				DisplayName:  "Chain Beta",
				Capabilities: []string{"purchaseHistory", "loyaltyCode", "productEnrichment"},
				MockMode:     true,
				Transactions: &TransactionsEndpointSpec{
					URL: "https://mock.invalid/chain-beta/transactions",
				},
				LoyaltyCode: &LoyaltyEndpointSpec{
					URL:           "https://mock.invalid/chain-beta/loyalty-code",
					DefaultFormat: "qr",
					DefaultMode:   "payment",
				},
			},
		},
		Enrichment: &EnrichmentSpec{
			URL: "https://mock.invalid/enrichment/products/{gtin}",
		},
	}
}
