package providers

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"

	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/store"
)

var (
	ErrUpstreamUnauthorized = errors.New("upstream unauthorized")
	ErrUpstreamRateLimited  = errors.New("upstream rate limited")
	ErrUpstreamUnavailable  = errors.New("upstream unavailable")
	ErrUpstreamSchema       = errors.New("upstream schema changed")
	ErrNotFound             = errors.New("not found")
)

type RateLimitError struct {
	RetryAfter time.Duration
}

func (e *RateLimitError) Error() string { return ErrUpstreamRateLimited.Error() }
func (e *RateLimitError) Unwrap() error { return ErrUpstreamRateLimited }

// TransactionPage matches IntegrationBffClient.listTransactions() JSON.
type TransactionPage struct {
	Cursor       string           `json:"cursor,omitempty"`
	Transactions []RawTransaction `json:"transactions"`
}

type RawTransaction struct {
	ExternalID string               `json:"externalId"`
	Chain      string               `json:"chain"`
	Lines      []RawTransactionLine `json:"lines"`
}

type RawTransactionLine struct {
	ExternalID string `json:"externalId"`
	Name       string `json:"name"`
	Quantity   int    `json:"quantity"`
	Barcode    string `json:"barcode,omitempty"`
}

// LoyaltyCodePayload matches lib/contracts/loyalty_code.dart JSON.
type LoyaltyCodePayload struct {
	SourceID     string           `json:"sourceId"`
	ChainName    string           `json:"chainName"`
	Format       string           `json:"format"`
	Value        string           `json:"value"`
	Mode         string           `json:"mode"`
	ExpiresAt    *string          `json:"expiresAt,omitempty"`
	TTLSeconds   *int             `json:"ttlSeconds,omitempty"`
	Refreshable  bool             `json:"refreshable"`
	MemberLabel  string           `json:"memberLabel,omitempty"`
	WalletPasses []WalletPassLink `json:"walletPasses"`
	FetchedAt    string           `json:"fetchedAt,omitempty"`
}

type WalletPassLink struct {
	Platform string `json:"platform"`
	URL      string `json:"url"`
	Label    string `json:"label,omitempty"`
}

// ProductEnrichmentHint matches lib/contracts/product_enrichment.dart JSON.
type ProductEnrichmentHint struct {
	GTIN               string   `json:"gtin"`
	ShelfLifeDays      *int     `json:"shelfLifeDays,omitempty"`
	StorageTemperature string   `json:"storageTemperature,omitempty"`
	MinTempCelsius     *float64 `json:"minTempCelsius,omitempty"`
	MaxTempCelsius     *float64 `json:"maxTempCelsius,omitempty"`
	Category           string   `json:"category,omitempty"`
	Source             string   `json:"source"`
}

// Client executes generic, config-driven upstream calls using an SSRF-safe HTTP client.
type Client struct {
	httpClient *SSRFClient
	now        func() time.Time
}

func NewClient(httpClient *SSRFClient) *Client {
	return &Client{
		httpClient: httpClient,
		now:        time.Now,
	}
}

// FetchTransactions fetches normalized transactions from a configured or mock provider.
func (c *Client) FetchTransactions(ctx context.Context, spec ProviderSpec, accessToken, since string) (*TransactionPage, error) {
	if spec.MockMode {
		return mockTransactions(spec, since), nil
	}
	if spec.Transactions == nil || spec.Transactions.URL == "" {
		return nil, ErrUpstreamUnavailable
	}

	ep := spec.Transactions
	targetURL, err := appendQueryParam(ep.URL, ep.CursorParam, since)
	if err != nil {
		return nil, ErrUpstreamUnavailable
	}

	method := ep.Method
	if method == "" {
		method = http.MethodGet
	}
	req, err := http.NewRequestWithContext(ctx, method, targetURL, nil)
	if err != nil {
		return nil, ErrUpstreamUnavailable
	}
	applyHeaders(req, ep.Headers, ep.AuthHeader, ep.AuthPrefix, accessToken)

	status, hdr, body, err := c.httpClient.Do(ctx, req)
	if err != nil {
		return nil, ErrUpstreamUnavailable
	}
	if err := mapUpstreamStatus(status, hdr); err != nil {
		return nil, err
	}

	return parseTransactionsResponse(body, spec)
}

// FetchLoyaltyCode fetches a normalized loyalty code payload from a configured or mock provider.
func (c *Client) FetchLoyaltyCode(ctx context.Context, spec ProviderSpec, accessToken, mode, memberLabel string) (*LoyaltyCodePayload, error) {
	if spec.MockMode {
		return mockLoyaltyCode(spec, mode, memberLabel, c.now().UTC()), nil
	}
	if spec.LoyaltyCode == nil || spec.LoyaltyCode.URL == "" {
		return nil, ErrUpstreamUnavailable
	}

	ep := spec.LoyaltyCode
	targetURL, err := appendQueryParam(ep.URL, ep.ModeParam, mode)
	if err != nil {
		return nil, ErrUpstreamUnavailable
	}

	method := ep.Method
	if method == "" {
		method = http.MethodGet
	}
	req, err := http.NewRequestWithContext(ctx, method, targetURL, nil)
	if err != nil {
		return nil, ErrUpstreamUnavailable
	}
	applyHeaders(req, ep.Headers, ep.AuthHeader, ep.AuthPrefix, accessToken)

	status, hdr, body, err := c.httpClient.Do(ctx, req)
	if err != nil {
		return nil, ErrUpstreamUnavailable
	}
	if err := mapUpstreamStatus(status, hdr); err != nil {
		return nil, err
	}

	return parseLoyaltyCodeResponse(body, spec, mode, memberLabel, c.now().UTC())
}

// FetchEnrichment fetches product shelf-life / storage hints for gtin.
func (c *Client) FetchEnrichment(ctx context.Context, doc *ProvidersDocument, gtin string) (*ProductEnrichmentHint, error) {
	if doc != nil && doc.Enrichment != nil && strings.HasPrefix(doc.Enrichment.URL, "https://mock.invalid") {
		return mockEnrichment(gtin)
	}
	if doc == nil || doc.Enrichment == nil || doc.Enrichment.URL == "" {
		return nil, ErrNotFound
	}
	ep := doc.Enrichment
	targetURL := strings.ReplaceAll(ep.URL, "{gtin}", url.PathEscape(gtin))
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, targetURL, nil)
	if err != nil {
		return nil, ErrUpstreamUnavailable
	}
	for k, v := range ep.Headers {
		req.Header.Set(k, v)
	}
	req.Header.Set("Accept", "application/json")

	status, hdr, body, err := c.httpClient.Do(ctx, req)
	if err != nil {
		return nil, ErrUpstreamUnavailable
	}
	if status == http.StatusNotFound {
		return nil, ErrNotFound
	}
	if err := mapUpstreamStatus(status, hdr); err != nil {
		return nil, err
	}
	return parseEnrichmentResponse(body, gtin, ep.ResponseMapping)
}

// RefreshToken exchanges a refresh token at the provider's configured OAuth token URL.
func (c *Client) RefreshToken(ctx context.Context, spec ProviderSpec, existing *store.StoredConnection) (*store.TokenInput, error) {
	if spec.MockMode {
		exp := c.now().UTC().Add(1 * time.Hour)
		return &store.TokenInput{
			AccessToken:    existing.Tokens.AccessToken + "-refreshed",
			RefreshToken:   existing.Tokens.RefreshToken,
			IDToken:        existing.Tokens.IDToken,
			ExpiresAt:      &exp,
			ConsentVersion: existing.ConsentVersion,
			MemberLabel:    existing.MemberLabel,
		}, nil
	}
	if spec.OAuthRefresh == nil || spec.OAuthRefresh.TokenURL == "" {
		return nil, ErrUpstreamUnauthorized
	}

	form := url.Values{}
	form.Set("grant_type", "refresh_token")
	form.Set("refresh_token", existing.Tokens.RefreshToken)
	if spec.OAuthRefresh.ClientID != "" {
		form.Set("client_id", spec.OAuthRefresh.ClientID)
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodPost, spec.OAuthRefresh.TokenURL, strings.NewReader(form.Encode()))
	if err != nil {
		return nil, ErrUpstreamUnavailable
	}
	for k, v := range spec.OAuthRefresh.Headers {
		req.Header.Set(k, v)
	}
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	req.Header.Set("Accept", "application/json")

	status, hdr, body, err := c.httpClient.Do(ctx, req)
	if err != nil {
		return nil, ErrUpstreamUnavailable
	}
	if status == http.StatusBadRequest || status == http.StatusUnauthorized || status == http.StatusForbidden {
		return nil, ErrUpstreamUnauthorized
	}
	if err := mapUpstreamStatus(status, hdr); err != nil {
		return nil, err
	}

	var parsed struct {
		AccessToken  string `json:"access_token"`
		RefreshToken string `json:"refresh_token"`
		IDToken      string `json:"id_token"`
		ExpiresIn    int    `json:"expires_in"`
	}
	if err := json.Unmarshal(body, &parsed); err != nil || strings.TrimSpace(parsed.AccessToken) == "" {
		return nil, ErrUpstreamSchema
	}

	newRefresh := parsed.RefreshToken
	if newRefresh == "" {
		newRefresh = existing.Tokens.RefreshToken
	}
	newID := parsed.IDToken
	if newID == "" {
		newID = existing.Tokens.IDToken
	}
	var exp *time.Time
	if parsed.ExpiresIn > 0 {
		t := c.now().UTC().Add(time.Duration(parsed.ExpiresIn) * time.Second)
		exp = &t
	}
	return &store.TokenInput{
		AccessToken:    parsed.AccessToken,
		RefreshToken:   newRefresh,
		IDToken:        newID,
		ExpiresAt:      exp,
		ConsentVersion: existing.ConsentVersion,
		MemberLabel:    existing.MemberLabel,
	}, nil
}

// RevokeToken attempts best-effort RFC 7009 token revocation when configured.
func (c *Client) RevokeToken(ctx context.Context, spec ProviderSpec, refreshToken string) error {
	if spec.MockMode || spec.OAuthRevoke == nil || spec.OAuthRevoke.RevocationURL == "" || refreshToken == "" {
		return nil
	}
	form := url.Values{}
	form.Set("token", refreshToken)
	form.Set("token_type_hint", "refresh_token")
	if spec.OAuthRevoke.ClientID != "" {
		form.Set("client_id", spec.OAuthRevoke.ClientID)
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, spec.OAuthRevoke.RevocationURL, strings.NewReader(form.Encode()))
	if err != nil {
		return err
	}
	for k, v := range spec.OAuthRevoke.Headers {
		req.Header.Set(k, v)
	}
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	_, _, _, err = c.httpClient.Do(ctx, req)
	return err
}

func appendQueryParam(rawURL, key, val string) (string, error) {
	if key == "" || val == "" {
		return rawURL, nil
	}
	u, err := url.Parse(rawURL)
	if err != nil {
		return "", err
	}
	q := u.Query()
	q.Set(key, val)
	u.RawQuery = q.Encode()
	return u.String(), nil
}

func applyHeaders(req *http.Request, headers map[string]string, authHeader, authPrefix, token string) {
	for k, v := range headers {
		req.Header.Set(k, v)
	}
	if req.Header.Get("Accept") == "" {
		req.Header.Set("Accept", "application/json")
	}
	if token != "" {
		hdr := authHeader
		if hdr == "" {
			hdr = "Authorization"
		}
		prefix := authPrefix
		if prefix == "" && strings.EqualFold(hdr, "Authorization") {
			prefix = "Bearer "
		}
		req.Header.Set(hdr, prefix+token)
	}
}

func mapUpstreamStatus(status int, hdr http.Header) error {
	switch {
	case status >= 200 && status < 300:
		return nil
	case status == http.StatusUnauthorized || status == http.StatusForbidden:
		return ErrUpstreamUnauthorized
	case status == http.StatusTooManyRequests:
		retry := 60 * time.Second
		if raw := hdr.Get("Retry-After"); raw != "" {
			if secs, err := strconv.Atoi(strings.TrimSpace(raw)); err == nil && secs > 0 {
				retry = time.Duration(secs) * time.Second
			}
		}
		return &RateLimitError{RetryAfter: retry}
	default:
		return ErrUpstreamUnavailable
	}
}

func parseTransactionsResponse(body []byte, spec ProviderSpec) (*TransactionPage, error) {
	var raw map[string]any
	if err := json.Unmarshal(body, &raw); err != nil {
		return nil, ErrUpstreamSchema
	}
	m := spec.Transactions.ResponseMapping
	itemsKey := firstNonEmpty(m.ItemsPath, "transactions")
	rawItems, ok := lookupField(raw, itemsKey).([]any)
	if !ok {
		return nil, ErrUpstreamSchema
	}
	cursorKey := firstNonEmpty(m.CursorPath, "cursor")
	cursor, _ := lookupField(raw, cursorKey).(string)

	txs := make([]RawTransaction, 0, len(rawItems))
	for _, entry := range rawItems {
		obj, ok := entry.(map[string]any)
		if !ok {
			return nil, ErrUpstreamSchema
		}
		txID, _ := stringFromAny(lookupAny(obj, m.TxIDField, "externalId", "external_id", "id"))
		chain, _ := stringFromAny(lookupAny(obj, m.ChainField, "chain", "chainName", "chain_name"))
		if chain == "" {
			chain = firstNonEmpty(m.DefaultChain, spec.DisplayName)
		}
		if txID == "" || chain == "" {
			return nil, ErrUpstreamSchema
		}

		linesKey := firstNonEmpty(m.LinesField, "lines")
		var parsedLines []RawTransactionLine
		if rawLines, exists := obj[linesKey]; exists && rawLines != nil {
			lineList, isList := rawLines.([]any)
			if !isList {
				return nil, ErrUpstreamSchema
			}
			parsedLines = make([]RawTransactionLine, 0, len(lineList))
			for _, rl := range lineList {
				lObj, ok := rl.(map[string]any)
				if !ok {
					return nil, ErrUpstreamSchema
				}
				lineID, _ := stringFromAny(lookupAny(lObj, m.LineIDField, "externalId", "external_id", "productCode", "id"))
				name, _ := stringFromAny(lookupAny(lObj, m.LineNameField, "name"))
				if lineID == "" || name == "" {
					return nil, ErrUpstreamSchema
				}
				qty := 1
				if qRaw := lookupAny(lObj, m.LineQuantityField, "quantity"); qRaw != nil {
					if qFloat, isNum := qRaw.(float64); isNum && qFloat >= 0 {
						qty = int(qFloat)
					}
				}
				barcode, _ := stringFromAny(lookupAny(lObj, m.LineBarcodeField, "barcode", "gtin"))
				parsedLines = append(parsedLines, RawTransactionLine{
					ExternalID: lineID,
					Name:       name,
					Quantity:   qty,
					Barcode:    barcode,
				})
			}
		} else {
			parsedLines = []RawTransactionLine{}
		}

		txs = append(txs, RawTransaction{
			ExternalID: txID,
			Chain:      chain,
			Lines:      parsedLines,
		})
	}
	return &TransactionPage{
		Cursor:       cursor,
		Transactions: txs,
	}, nil
}

func parseLoyaltyCodeResponse(body []byte, spec ProviderSpec, reqMode, fallbackMember string, now time.Time) (*LoyaltyCodePayload, error) {
	var raw map[string]any
	if err := json.Unmarshal(body, &raw); err != nil {
		return nil, ErrUpstreamSchema
	}
	m := spec.LoyaltyCode.ResponseMapping
	value, _ := stringFromAny(lookupAny(raw, m.ValueField, "value", "code"))
	if value == "" {
		return nil, ErrUpstreamSchema
	}
	format, _ := stringFromAny(lookupAny(raw, m.FormatField, "format"))
	if format == "" {
		format = firstNonEmpty(spec.LoyaltyCode.DefaultFormat, "ean13")
	}
	mode, _ := stringFromAny(lookupAny(raw, m.ModeField, "mode"))
	if mode == "" {
		mode = firstNonEmpty(reqMode, spec.LoyaltyCode.DefaultMode, "staticOffline")
	}

	var expiresAt *string
	if expStr, ok := stringFromAny(lookupAny(raw, m.ExpiresAtField, "expiresAt", "expires_at")); ok && expStr != "" {
		if t, err := time.Parse(time.RFC3339Nano, expStr); err == nil {
			formatted := t.UTC().Format(time.RFC3339)
			expiresAt = &formatted
		}
	}

	var ttlSecs *int
	if ttlRaw := lookupAny(raw, m.TTLSecondsField, "ttlSeconds", "ttl_seconds"); ttlRaw != nil {
		if f, ok := ttlRaw.(float64); ok && f >= 0 {
			v := int(f)
			ttlSecs = &v
		}
	}

	refreshable := false
	if rRaw := lookupAny(raw, m.RefreshableField, "refreshable"); rRaw != nil {
		if b, ok := rRaw.(bool); ok {
			refreshable = b
		}
	}

	memberLabel, _ := stringFromAny(lookupAny(raw, m.MemberLabelField, "memberLabel", "member_label"))
	if memberLabel == "" {
		memberLabel = fallbackMember
	}

	return &LoyaltyCodePayload{
		SourceID:     spec.SourceID,
		ChainName:    spec.DisplayName,
		Format:       format,
		Value:        value,
		Mode:         mode,
		ExpiresAt:    expiresAt,
		TTLSeconds:   ttlSecs,
		Refreshable:  refreshable,
		MemberLabel:  memberLabel,
		WalletPasses: []WalletPassLink{},
		FetchedAt:    now.UTC().Format(time.RFC3339),
	}, nil
}

func parseEnrichmentResponse(body []byte, gtin string, m EnrichmentMappingSpec) (*ProductEnrichmentHint, error) {
	var raw map[string]any
	if err := json.Unmarshal(body, &raw); err != nil {
		return nil, ErrUpstreamSchema
	}

	var shelfLifeDays *int
	if v := lookupAny(raw, m.ShelfLifeDaysField, "shelfLifeDays", "shelf_life_days"); v != nil {
		if f, ok := v.(float64); ok && f > 0 {
			days := int(f)
			shelfLifeDays = &days
		}
	}
	storageTemp, _ := stringFromAny(lookupAny(raw, m.StorageTemperatureField, "storageTemperature", "storage_temperature"))
	var minTemp, maxTemp *float64
	if v := lookupAny(raw, m.MinTempCelsiusField, "minTempCelsius", "min_temp_celsius"); v != nil {
		if f, ok := v.(float64); ok {
			minTemp = &f
		}
	}
	if v := lookupAny(raw, m.MaxTempCelsiusField, "maxTempCelsius", "max_temp_celsius"); v != nil {
		if f, ok := v.(float64); ok {
			maxTemp = &f
		}
	}
	category, _ := stringFromAny(lookupAny(raw, m.CategoryField, "category"))

	return &ProductEnrichmentHint{
		GTIN:               gtin,
		ShelfLifeDays:      shelfLifeDays,
		StorageTemperature: storageTemp,
		MinTempCelsius:     minTemp,
		MaxTempCelsius:     maxTemp,
		Category:           category,
		Source:             "bff",
	}, nil
}

func mockTransactions(spec ProviderSpec, since string) *TransactionPage {
	if since == "cursor-end" {
		return &TransactionPage{
			Transactions: []RawTransaction{},
		}
	}
	return &TransactionPage{
		Cursor: "cursor-end",
		Transactions: []RawTransaction{
			{
				ExternalID: spec.SourceID + "-tx-1001",
				Chain:      spec.DisplayName,
				Lines: []RawTransactionLine{
					{
						ExternalID: "item-1",
						Name:       "Organic Milk 1L",
						Quantity:   2,
						Barcode:    "7038010001234",
					},
					{
						ExternalID: "item-2",
						Name:       "Wholegrain Bread",
						Quantity:   1,
					},
				},
			},
		},
	}
}

func mockLoyaltyCode(spec ProviderSpec, reqMode, memberLabel string, now time.Time) *LoyaltyCodePayload {
	mode := reqMode
	if mode == "" && spec.LoyaltyCode != nil {
		mode = spec.LoyaltyCode.DefaultMode
	}
	if mode == "" {
		mode = "staticOffline"
	}

	if spec.SourceID == "chain-beta" || mode == "payment" {
		exp := now.Add(120 * time.Second).UTC().Format(time.RFC3339)
		ttl := 120
		return &LoyaltyCodePayload{
			SourceID:     spec.SourceID,
			ChainName:    spec.DisplayName,
			Format:       "qr",
			Value:        "MOCK-ROTATING-QR-" + spec.SourceID,
			Mode:         mode,
			ExpiresAt:    &exp,
			TTLSeconds:   &ttl,
			Refreshable:  true,
			MemberLabel:  memberLabel,
			WalletPasses: []WalletPassLink{},
			FetchedAt:    now.UTC().Format(time.RFC3339),
		}
	}

	return &LoyaltyCodePayload{
		SourceID:     spec.SourceID,
		ChainName:    spec.DisplayName,
		Format:       "ean13",
		Value:        "2901234567892",
		Mode:         mode,
		Refreshable:  false,
		MemberLabel:  memberLabel,
		WalletPasses: []WalletPassLink{},
		FetchedAt:    now.UTC().Format(time.RFC3339),
	}
}

func mockEnrichment(gtin string) (*ProductEnrichmentHint, error) {
	if gtin == "0000000000000" {
		return nil, ErrNotFound
	}
	days := 10
	minT := 2.0
	maxT := 4.0
	return &ProductEnrichmentHint{
		GTIN:               gtin,
		ShelfLifeDays:      &days,
		StorageTemperature: "chilled",
		MinTempCelsius:     &minT,
		MaxTempCelsius:     &maxT,
		Category:           "dairy",
		Source:             "bff",
	}, nil
}

func lookupField(m map[string]any, key string) any {
	if key == "" {
		return nil
	}
	if v, ok := m[key]; ok {
		return v
	}
	return nil
}

func lookupAny(m map[string]any, preferred string, fallbacks ...string) any {
	if preferred != "" {
		if v, ok := m[preferred]; ok && v != nil {
			return v
		}
	}
	for _, k := range fallbacks {
		if v, ok := m[k]; ok && v != nil {
			return v
		}
	}
	return nil
}

func stringFromAny(v any) (string, bool) {
	s, ok := v.(string)
	if !ok {
		return "", false
	}
	return strings.TrimSpace(s), true
}

func firstNonEmpty(vals ...string) string {
	for _, v := range vals {
		if strings.TrimSpace(v) != "" {
			return v
		}
	}
	return ""
}
