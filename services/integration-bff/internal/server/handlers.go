package server

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"regexp"
	"strings"
	"time"

	"golang.org/x/sync/singleflight"

	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/auth"
	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/cache"
	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/config"
	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/providers"
	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/ratelimit"
	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/store"
)

const (
	maxTokenBodyBytes = 16 << 10 // 16 KiB
	connectionsTTL    = 60 * time.Second
	capabilitiesTTL   = 5 * time.Minute
	tokenSkew         = 30 * time.Second
)

var (
	gtinPattern = regexp.MustCompile(`^[0-9]{8,14}$`)

	validLoyaltyModes = map[string]struct{}{
		"staticOffline": {},
		"bonusId":       {},
		"payment":       {},
		"membership":    {},
	}

	policyCacheRead = []ratelimit.WindowLimit{
		{Name: "cache_hour", Window: 1 * time.Hour, Limit: 120},
	}
)

// AppCheckChecker verifies Firebase App Check tokens.
type AppCheckChecker interface {
	Verify(ctx context.Context, rawToken string) (string, error)
}

// Dependencies wires all BFF collaborators into Server.
type Dependencies struct {
	AuthVerifier    auth.IDTokenVerifier
	AppCheck        AppCheckChecker
	Entitlement     *auth.EntitlementChecker
	IPLimiter       *ratelimit.IPLimiter
	UIDLimiter      ratelimit.UIDLimiter
	TokenStore      store.TokenStore
	Registry        *providers.Registry
	ProviderClient  *providers.Client
	EnrichmentCache *cache.MultiTierEnrichmentCache
	TxCache         *cache.TransactionCache
	Logger          *slog.Logger
	Now             func() time.Time
}

// Server serves the chain-agnostic FoodSavr Integration BFF HTTP API.
type Server struct {
	cfg            *config.Config
	authVerifier   auth.IDTokenVerifier
	appCheck       AppCheckChecker
	entitlement    *auth.EntitlementChecker
	ipLimiter      *ratelimit.IPLimiter
	uidLimiter     ratelimit.UIDLimiter
	tokenStore     store.TokenStore
	registry       *providers.Registry
	providerClient *providers.Client
	enrichment     *cache.MultiTierEnrichmentCache
	txCache        *cache.TransactionCache
	logger         *slog.Logger
	now            func() time.Time

	connCache    *cache.TTLLRUCache[cachedPayload]
	loyaltyCache *cache.TTLLRUCache[cachedLoyaltyEntry]
	capCache     *cache.TTLLRUCache[cachedPayload]
	sf           singleflight.Group
	handler      http.Handler
}

type cachedPayload struct {
	body []byte
	etag string
}

type cachedLoyaltyEntry struct {
	body        []byte
	etag        string
	expiresAt   *time.Time
	refreshable bool
	cachedAt    time.Time
}

// New constructs a configured HTTP BFF Server with all routes and middlewares.
func New(cfg *config.Config, deps Dependencies) *Server {
	nowFn := deps.Now
	if nowFn == nil {
		nowFn = time.Now
	}
	logger := deps.Logger
	if logger == nil {
		logger = slog.New(slog.NewJSONHandler(io.Discard, nil))
	}
	ipLimiter := deps.IPLimiter
	if ipLimiter == nil {
		ipLimiter = ratelimit.NewIPLimiter()
	}
	uidLimiter := deps.UIDLimiter
	if uidLimiter == nil {
		uidLimiter = ratelimit.NewMemoryUIDLimiter()
	}
	enrichmentCache := deps.EnrichmentCache
	if enrichmentCache == nil {
		enrichmentCache = cache.NewMultiTierEnrichmentCache(1024, nil)
	}
	txCache := deps.TxCache
	if txCache == nil {
		txCache = cache.NewTransactionCache(1024, nil)
	}
	entitlement := deps.Entitlement
	if entitlement == nil {
		entitlement = auth.NewEntitlementChecker(cfg.AppEnv == config.EnvTest, cfg.QAEntitlementUIDs, nil)
	}

	s := &Server{
		cfg:            cfg,
		authVerifier:   deps.AuthVerifier,
		appCheck:       deps.AppCheck,
		entitlement:    entitlement,
		ipLimiter:      ipLimiter,
		uidLimiter:     uidLimiter,
		tokenStore:     deps.TokenStore,
		registry:       deps.Registry,
		providerClient: deps.ProviderClient,
		enrichment:     enrichmentCache,
		txCache:        txCache,
		logger:         logger,
		now:            nowFn,
		connCache:      cache.NewTTLLRUCache[cachedPayload](4096),
		loyaltyCache:   cache.NewTTLLRUCache[cachedLoyaltyEntry](4096),
		capCache:       cache.NewTTLLRUCache[cachedPayload](4),
	}

	mux := http.NewServeMux()
	mux.HandleFunc("GET /health", s.handleHealth)
	mux.HandleFunc("GET /integrations/capabilities", s.handleCapabilities)
	mux.HandleFunc("GET /integrations/connections", s.handleListConnections)
	mux.HandleFunc("GET /integrations/{source}/status", s.handleConnectionStatus)
	mux.HandleFunc("PUT /integrations/{source}/tokens", s.handlePutTokens)
	mux.HandleFunc("DELETE /integrations/{source}/tokens", s.handleDeleteTokens)
	mux.HandleFunc("GET /integrations/{source}/transactions", s.handleTransactions)
	mux.HandleFunc("GET /integrations/{source}/loyalty-code", s.handleLoyaltyCode)
	mux.HandleFunc("GET /enrichment/products/{gtin}", s.handleEnrichment)

	s.handler = s.withMiddleware(mux)
	return s
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	s.handler.ServeHTTP(w, r)
}

func (s *Server) handleHealth(w http.ResponseWriter, _ *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	writeJSON(w, http.StatusOK, map[string]string{
		"status": "ok",
		"env":    s.cfg.AppEnv,
	})
}

func (s *Server) authenticate(w http.ResponseWriter, r *http.Request) (*auth.VerifiedUser, bool) {
	ctx := r.Context()

	if s.cfg.AppCheckEnforce {
		appCheckToken := strings.TrimSpace(r.Header.Get("X-Firebase-AppCheck"))
		if appCheckToken == "" {
			writeError(w, http.StatusUnauthorized, "app_check_required", "missing X-Firebase-AppCheck token")
			return nil, false
		}
		if s.appCheck == nil {
			writeError(w, http.StatusServiceUnavailable, "app_check_unavailable", "App Check verifier unavailable")
			return nil, false
		}
		if _, err := s.appCheck.Verify(ctx, appCheckToken); err != nil {
			writeError(w, http.StatusUnauthorized, "app_check_invalid", "invalid App Check token")
			return nil, false
		}
	}

	rawAuth := r.Header.Get("Authorization")
	if !strings.HasPrefix(rawAuth, "Bearer ") {
		writeError(w, http.StatusUnauthorized, "unauthorized", "missing bearer token")
		return nil, false
	}
	idToken := strings.TrimSpace(strings.TrimPrefix(rawAuth, "Bearer "))
	if idToken == "" {
		writeError(w, http.StatusUnauthorized, "unauthorized", "empty bearer token")
		return nil, false
	}

	var user *auth.VerifiedUser
	if s.cfg.AppEnv == config.EnvTest && s.cfg.DevAuthBypass && strings.HasPrefix(idToken, "dev:") {
		uid := strings.TrimSpace(strings.TrimPrefix(idToken, "dev:"))
		if uid == "" {
			writeError(w, http.StatusUnauthorized, "unauthorized", "invalid dev auth token")
			return nil, false
		}
		user = &auth.VerifiedUser{UID: uid}
	} else {
		if s.authVerifier == nil {
			writeError(w, http.StatusServiceUnavailable, "auth_unavailable", "auth verifier unavailable")
			return nil, false
		}
		verified, err := s.authVerifier.VerifyIDToken(ctx, idToken)
		if err != nil || verified == nil || strings.TrimSpace(verified.UID) == "" {
			writeError(w, http.StatusUnauthorized, "unauthorized", "invalid Firebase ID token")
			return nil, false
		}
		user = verified
	}

	blocked, retry, err := s.uidLimiter.CheckBlock(ctx, user.UID)
	if err != nil {
		writeError(w, http.StatusServiceUnavailable, "rate_limiter_unavailable", "rate limiter error")
		return nil, false
	}
	if blocked {
		setRetryAfter(w, retry)
		writeError(w, http.StatusTooManyRequests, "rate_limited", "account temporarily locked out")
		return nil, false
	}

	entitled, err := s.entitlement.Check(ctx, user)
	if err != nil {
		writeError(w, http.StatusServiceUnavailable, "entitlement_unavailable", "failed to verify entitlement")
		return nil, false
	}
	if !entitled {
		s.recordUIDViolation(ctx, s.uidLimiter, user.UID)
		writeError(w, http.StatusForbidden, "entitlement_required", "cloud entitlement required")
		return nil, false
	}

	return user, true
}

type uidQuotaError struct {
	retryAfter time.Duration
}

func (e *uidQuotaError) Error() string { return "rate limit exceeded" }

var errRateLimiterUnavailable = errors.New("rate limiter error")

func (s *Server) consumeUIDQuotaErr(ctx context.Context, uid, bucket string, limits []ratelimit.WindowLimit) error {
	allowed, retry, err := s.uidLimiter.AllowAndConsume(ctx, uid, bucket, limits)
	if err != nil {
		return errRateLimiterUnavailable
	}
	if !allowed {
		s.recordUIDViolation(ctx, s.uidLimiter, uid)
		return &uidQuotaError{retryAfter: retry}
	}
	return nil
}

func (s *Server) consumeUIDQuota(ctx context.Context, w http.ResponseWriter, uid, bucket string, limits []ratelimit.WindowLimit) bool {
	if err := s.consumeUIDQuotaErr(ctx, uid, bucket, limits); err != nil {
		var quotaErr *uidQuotaError
		if errors.As(err, &quotaErr) {
			setRetryAfter(w, quotaErr.retryAfter)
			writeError(w, http.StatusTooManyRequests, "rate_limited", "rate limit exceeded")
			return false
		}
		writeError(w, http.StatusServiceUnavailable, "rate_limiter_unavailable", "rate limiter error")
		return false
	}
	return true
}

// --- Capabilities ---

type capabilityStateJSON struct {
	Availability        string `json:"availability"`
	Reason              string `json:"reason"`
	RetryAfterSeconds   *int   `json:"retryAfterSeconds,omitempty"`
	ConsecutiveFailures int    `json:"consecutiveFailures"`
	ConsecutivePasses   int    `json:"consecutivePasses"`
	OperatorAlertActive bool   `json:"operatorAlertActive"`
}

type storeCapabilitiesJSON struct {
	SourceID     string                         `json:"sourceId"`
	StoreState   capabilityStateJSON            `json:"storeState"`
	Capabilities map[string]capabilityStateJSON `json:"capabilities"`
}

type capabilitiesSnapshotJSON struct {
	FetchedAt string                           `json:"fetchedAt"`
	Stores    map[string]storeCapabilitiesJSON `json:"stores"`
}

func (s *Server) handleCapabilities(w http.ResponseWriter, r *http.Request) {
	user, ok := s.authenticate(w, r)
	if !ok {
		return
	}
	ctx := r.Context()

	doc, err := s.registry.Snapshot(ctx)
	if err != nil {
		writeError(w, http.StatusServiceUnavailable, "providers_unavailable", "provider registry unavailable")
		return
	}

	if cached, hit := s.capCache.Get("current"); hit {
		w.Header().Set("Cache-Control", "public, max-age=3600, stale-while-revalidate=86400")
		w.Header().Set("ETag", cached.etag)
		if cache.MatchesETag(r.Header.Get("If-None-Match"), cached.etag) {
			w.WriteHeader(http.StatusNotModified)
			return
		}
		if !s.consumeUIDQuota(ctx, w, user.UID, "capabilities", ratelimit.PolicyConnections) {
			return
		}
		writeRawJSON(w, http.StatusOK, cached.body)
		return
	}

	if !s.consumeUIDQuota(ctx, w, user.UID, "capabilities", ratelimit.PolicyConnections) {
		return
	}

	val, err, _ := s.sf.Do("capabilities", func() (any, error) {
		snap := buildCapabilitiesSnapshot(doc, s.now().UTC())
		body, marshalErr := json.Marshal(snap)
		if marshalErr != nil {
			return cachedPayload{}, marshalErr
		}
		entry := cachedPayload{
			body: body,
			etag: cache.ComputeETag(body),
		}
		s.capCache.Set("current", entry, capabilitiesTTL)
		return entry, nil
	})
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal_error", "failed to build capabilities")
		return
	}
	entry := val.(cachedPayload)
	w.Header().Set("Cache-Control", "public, max-age=3600, stale-while-revalidate=86400")
	w.Header().Set("ETag", entry.etag)
	if cache.MatchesETag(r.Header.Get("If-None-Match"), entry.etag) {
		w.WriteHeader(http.StatusNotModified)
		return
	}
	writeRawJSON(w, http.StatusOK, entry.body)
}

func buildCapabilitiesSnapshot(doc *providers.ProvidersDocument, now time.Time) capabilitiesSnapshotJSON {
	stores := make(map[string]storeCapabilitiesJSON, len(doc.Providers))
	for _, id := range doc.SortedProviderIDs() {
		spec := doc.Providers[id]
		storeState := capabilityStateJSON{
			Availability: "enabled",
			Reason:       "none",
		}
		caps := make(map[string]capabilityStateJSON)

		if spec.CapabilityStates != nil {
			if spec.CapabilityStates.StoreState != nil {
				storeState = toCapStateJSON(*spec.CapabilityStates.StoreState)
			}
			for k, v := range spec.CapabilityStates.Capabilities {
				caps[k] = toCapStateJSON(v)
			}
		} else {
			for _, capName := range spec.Capabilities {
				switch capName {
				case "purchaseHistory":
					caps["receipts"] = capabilityStateJSON{Availability: "enabled", Reason: "none"}
				case "loyaltyCode":
					caps["loyaltyStatic"] = capabilityStateJSON{Availability: "enabled", Reason: "none"}
					if spec.LoyaltyCode != nil && (spec.LoyaltyCode.DefaultMode == "payment" || spec.LoyaltyCode.DefaultFormat == "qr") {
						caps["loyaltyRotatingQr"] = capabilityStateJSON{Availability: "enabled", Reason: "none"}
					}
				case "productEnrichment":
					caps["productEnrichment"] = capabilityStateJSON{Availability: "enabled", Reason: "none"}
				}
			}
			if spec.Transactions != nil {
				if _, exists := caps["receipts"]; !exists {
					caps["receipts"] = capabilityStateJSON{Availability: "enabled", Reason: "none"}
				}
			}
			if spec.LoyaltyCode != nil {
				if _, exists := caps["loyaltyStatic"]; !exists {
					caps["loyaltyStatic"] = capabilityStateJSON{Availability: "enabled", Reason: "none"}
				}
			}
		}

		stores[id] = storeCapabilitiesJSON{
			SourceID:     id,
			StoreState:   storeState,
			Capabilities: caps,
		}
	}
	return capabilitiesSnapshotJSON{
		FetchedAt: now.Format(time.RFC3339),
		Stores:    stores,
	}
}

func toCapStateJSON(in providers.CapabilityStateSpec) capabilityStateJSON {
	avail := in.Availability
	if avail == "" {
		avail = "enabled"
	}
	reason := in.Reason
	if reason == "" {
		reason = "none"
	}
	return capabilityStateJSON{
		Availability:        avail,
		Reason:              reason,
		RetryAfterSeconds:   in.RetryAfterSeconds,
		ConsecutiveFailures: in.ConsecutiveFailures,
		ConsecutivePasses:   in.ConsecutivePasses,
		OperatorAlertActive: in.OperatorAlertActive,
	}
}

// --- Connections & Status ---

type connectionStatusJSON struct {
	SourceID     string   `json:"sourceId"`
	State        string   `json:"state"`
	Capabilities []string `json:"capabilities"`
	UpdatedAt    string   `json:"updatedAt,omitempty"`
	MemberLabel  string   `json:"memberLabel,omitempty"`
}

func (s *Server) handleListConnections(w http.ResponseWriter, r *http.Request) {
	user, ok := s.authenticate(w, r)
	if !ok {
		return
	}
	ctx := r.Context()

	if !s.consumeUIDQuota(ctx, w, user.UID, "connections", ratelimit.PolicyConnections) {
		return
	}

	if cached, hit := s.connCache.Get(user.UID); hit {
		w.Header().Set("Cache-Control", "private, max-age=60")
		w.Header().Set("ETag", cached.etag)
		if cache.MatchesETag(r.Header.Get("If-None-Match"), cached.etag) {
			w.WriteHeader(http.StatusNotModified)
			return
		}
		writeRawJSON(w, http.StatusOK, cached.body)
		return
	}

	doc, err := s.registry.Snapshot(ctx)
	if err != nil {
		writeError(w, http.StatusServiceUnavailable, "providers_unavailable", "provider registry unavailable")
		return
	}
	storedList, err := s.tokenStore.ListMetadata(ctx, user.UID)
	if err != nil {
		writeError(w, http.StatusServiceUnavailable, "store_unavailable", "failed to read connections")
		return
	}
	bySource := make(map[string]*store.StoredConnection, len(storedList))
	for _, c := range storedList {
		bySource[c.SourceID] = c
	}

	connections := make([]connectionStatusJSON, 0, len(doc.Providers))
	for _, id := range doc.SortedProviderIDs() {
		spec := doc.Providers[id]
		connections = append(connections, buildConnectionStatus(spec, bySource[id]))
	}

	payloadBytes, err := json.Marshal(map[string]any{
		"connections": connections,
	})
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal_error", "failed to encode connections")
		return
	}
	etag := cache.ComputeETag(payloadBytes)
	s.connCache.Set(user.UID, cachedPayload{body: payloadBytes, etag: etag}, connectionsTTL)

	w.Header().Set("Cache-Control", "private, max-age=60")
	w.Header().Set("ETag", etag)
	if cache.MatchesETag(r.Header.Get("If-None-Match"), etag) {
		w.WriteHeader(http.StatusNotModified)
		return
	}
	writeRawJSON(w, http.StatusOK, payloadBytes)
}

func (s *Server) handleConnectionStatus(w http.ResponseWriter, r *http.Request) {
	user, ok := s.authenticate(w, r)
	if !ok {
		return
	}
	sourceID := r.PathValue("source")
	if !providers.SourceIDPattern.MatchString(sourceID) {
		writeError(w, http.StatusBadRequest, "invalid_source", "invalid source identifier")
		return
	}
	ctx := r.Context()

	doc, err := s.registry.Snapshot(ctx)
	if err != nil {
		writeError(w, http.StatusServiceUnavailable, "providers_unavailable", "provider registry unavailable")
		return
	}
	spec, exists := doc.Providers[sourceID]
	if !exists {
		writeError(w, http.StatusNotFound, "unknown_source", "unknown integration source")
		return
	}

	if !s.consumeUIDQuota(ctx, w, user.UID, "connections", ratelimit.PolicyConnections) {
		return
	}

	conn, found, err := s.tokenStore.Get(ctx, user.UID, sourceID, false)
	if err != nil {
		writeError(w, http.StatusServiceUnavailable, "store_unavailable", "failed to read connection status")
		return
	}
	if !found {
		conn = nil
	}

	w.Header().Set("Cache-Control", "private, no-store")
	writeJSON(w, http.StatusOK, buildConnectionStatus(spec, conn))
}

func buildConnectionStatus(spec providers.ProviderSpec, conn *store.StoredConnection) connectionStatusJSON {
	caps := append([]string(nil), spec.Capabilities...)
	if caps == nil {
		caps = []string{}
	}
	status := connectionStatusJSON{
		SourceID:     spec.SourceID,
		State:        "disconnected",
		Capabilities: caps,
	}
	if spec.CapabilityStates != nil && spec.CapabilityStates.StoreState != nil {
		avail := spec.CapabilityStates.StoreState.Availability
		if avail == "disabled" || avail == "quarantined" {
			status.State = "unavailable"
			return status
		}
	}
	if conn != nil {
		status.State = conn.State
		if status.State == "" {
			status.State = store.StateConnected
		}
		if !conn.UpdatedAt.IsZero() {
			status.UpdatedAt = conn.UpdatedAt.UTC().Format(time.RFC3339)
		}
		status.MemberLabel = conn.MemberLabel
	}
	return status
}

// --- Tokens Put & Delete ---

type putTokensRequest struct {
	AccessToken    string  `json:"accessToken"`
	RefreshToken   string  `json:"refreshToken"`
	IDToken        string  `json:"idToken"`
	ExpiresAt      *string `json:"expiresAt"`
	ConsentVersion string  `json:"consentVersion"`
	MemberLabel    string  `json:"memberLabel"`
}

func (s *Server) handlePutTokens(w http.ResponseWriter, r *http.Request) {
	user, ok := s.authenticate(w, r)
	if !ok {
		return
	}
	sourceID := r.PathValue("source")
	if !providers.SourceIDPattern.MatchString(sourceID) {
		writeError(w, http.StatusBadRequest, "invalid_source", "invalid source identifier")
		return
	}
	ctx := r.Context()

	doc, err := s.registry.Snapshot(ctx)
	if err != nil {
		writeError(w, http.StatusServiceUnavailable, "providers_unavailable", "provider registry unavailable")
		return
	}
	spec, exists := doc.Providers[sourceID]
	if !exists {
		writeError(w, http.StatusNotFound, "unknown_source", "unknown integration source")
		return
	}

	r.Body = http.MaxBytesReader(w, r.Body, maxTokenBodyBytes)
	dec := json.NewDecoder(r.Body)
	dec.DisallowUnknownFields()

	var body putTokensRequest
	if err := dec.Decode(&body); err != nil {
		var maxErr *http.MaxBytesError
		if errors.As(err, &maxErr) {
			writeError(w, http.StatusRequestEntityTooLarge, "payload_too_large", "request body exceeds 16 KiB limit")
			return
		}
		writeError(w, http.StatusBadRequest, "invalid_json", "invalid token handoff payload")
		return
	}
	if err := dec.Decode(&struct{}{}); err != io.EOF {
		writeError(w, http.StatusBadRequest, "invalid_json", "unexpected trailing data")
		return
	}

	body.AccessToken = strings.TrimSpace(body.AccessToken)
	body.RefreshToken = strings.TrimSpace(body.RefreshToken)
	body.IDToken = strings.TrimSpace(body.IDToken)
	body.ConsentVersion = strings.TrimSpace(body.ConsentVersion)
	body.MemberLabel = strings.TrimSpace(body.MemberLabel)
	if body.AccessToken == "" || body.RefreshToken == "" || body.ConsentVersion == "" {
		writeError(w, http.StatusBadRequest, "invalid_payload", "accessToken, refreshToken, and consentVersion are required")
		return
	}
	if len(body.ConsentVersion) > 64 || len(body.MemberLabel) > 128 {
		writeError(w, http.StatusBadRequest, "invalid_payload", "consentVersion or memberLabel too long")
		return
	}

	var expiresAt *time.Time
	if body.ExpiresAt != nil && strings.TrimSpace(*body.ExpiresAt) != "" {
		parsed, parseErr := time.Parse(time.RFC3339Nano, strings.TrimSpace(*body.ExpiresAt))
		if parseErr != nil {
			writeError(w, http.StatusBadRequest, "invalid_expires_at", "expiresAt must be RFC3339")
			return
		}
		utc := parsed.UTC()
		expiresAt = &utc
	}

	if !s.consumeUIDQuota(ctx, w, user.UID, "tokens_put_"+sourceID, ratelimit.PolicyTokensPut) {
		return
	}

	stored, err := s.tokenStore.Put(ctx, user.UID, sourceID, store.TokenInput{
		AccessToken:    body.AccessToken,
		RefreshToken:   body.RefreshToken,
		IDToken:        body.IDToken,
		ExpiresAt:      expiresAt,
		ConsentVersion: body.ConsentVersion,
		MemberLabel:    body.MemberLabel,
	})
	if err != nil {
		writeError(w, http.StatusServiceUnavailable, "store_unavailable", "failed to store integration tokens")
		return
	}

	s.invalidateUserSourceCaches(ctx, user.UID, sourceID)

	w.Header().Set("Cache-Control", "no-store")
	writeJSON(w, http.StatusOK, buildConnectionStatus(spec, stored))
}

func (s *Server) handleDeleteTokens(w http.ResponseWriter, r *http.Request) {
	user, ok := s.authenticate(w, r)
	if !ok {
		return
	}
	sourceID := r.PathValue("source")
	if !providers.SourceIDPattern.MatchString(sourceID) {
		writeError(w, http.StatusBadRequest, "invalid_source", "invalid source identifier")
		return
	}
	ctx := r.Context()

	if !s.consumeUIDQuota(ctx, w, user.UID, "tokens_del_"+sourceID, ratelimit.PolicyTokensDelete) {
		return
	}

	// Best-effort upstream token revocation when possible.
	if conn, found, err := s.tokenStore.Get(ctx, user.UID, sourceID, true); err == nil && found && conn.Tokens != nil {
		if doc, docErr := s.registry.Snapshot(ctx); docErr == nil {
			if spec, ok := doc.Providers[sourceID]; ok {
				_ = s.providerClient.RevokeToken(ctx, spec, conn.Tokens.RefreshToken)
			}
		}
	}

	if err := s.tokenStore.Delete(ctx, user.UID, sourceID); err != nil {
		writeError(w, http.StatusServiceUnavailable, "store_unavailable", "failed to delete tokens")
		return
	}

	s.invalidateUserSourceCaches(ctx, user.UID, sourceID)

	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) invalidateUserSourceCaches(ctx context.Context, uid, sourceID string) {
	s.connCache.Delete(uid)
	s.loyaltyCache.DeletePrefix(uid + ":" + sourceID + ":")
	_ = s.txCache.InvalidateUserSource(ctx, uid, sourceID)
}

// --- Transactions ---

func (s *Server) handleTransactions(w http.ResponseWriter, r *http.Request) {
	user, ok := s.authenticate(w, r)
	if !ok {
		return
	}
	sourceID := r.PathValue("source")
	if !providers.SourceIDPattern.MatchString(sourceID) {
		writeError(w, http.StatusBadRequest, "invalid_source", "invalid source identifier")
		return
	}
	since := strings.TrimSpace(r.URL.Query().Get("since"))
	if len(since) > 512 {
		writeError(w, http.StatusBadRequest, "invalid_cursor", "cursor exceeds maximum length")
		return
	}
	ctx := r.Context()

	doc, err := s.registry.Snapshot(ctx)
	if err != nil {
		writeError(w, http.StatusServiceUnavailable, "providers_unavailable", "provider registry unavailable")
		return
	}
	spec, exists := doc.Providers[sourceID]
	if !exists {
		writeError(w, http.StatusNotFound, "unknown_source", "unknown integration source")
		return
	}

	conn, found, err := s.tokenStore.Get(ctx, user.UID, sourceID, true)
	if err != nil {
		writeError(w, http.StatusServiceUnavailable, "store_unavailable", "failed to read connection")
		return
	}
	if !found || conn.Tokens == nil {
		writeError(w, http.StatusForbidden, "not_connected", "integration is not connected")
		return
	}
	if conn.State == store.StateNeedsReconnect {
		writeError(w, http.StatusForbidden, "reconnect_required", "reconnection required")
		return
	}

	// Serve valid 15-minute cooldown cache hit before charging upstream quota.
	if cached, hit, cacheErr := s.txCache.Get(ctx, user.UID, sourceID, since, conn.UpdatedAt); cacheErr == nil && hit {
		w.Header().Set("Cache-Control", "private, max-age=900")
		w.Header().Set("ETag", cached.ETag)
		if cache.MatchesETag(r.Header.Get("If-None-Match"), cached.ETag) {
			w.WriteHeader(http.StatusNotModified)
			return
		}
		if !s.consumeUIDQuota(ctx, w, user.UID, "tx_cache_"+sourceID, policyCacheRead) {
			return
		}
		writeRawJSON(w, http.StatusOK, cached.Payload)
		return
	}

	sfKey := fmt.Sprintf("tx:%s:%s:%s", user.UID, sourceID, since)
	val, err, _ := s.sf.Do(sfKey, func() (any, error) {
		if cached, hit, cacheErr := s.txCache.Get(ctx, user.UID, sourceID, since, conn.UpdatedAt); cacheErr == nil && hit {
			return cached, nil
		}

		// Charge 15m per (uid, source, cursor) AND daily/weekly per (uid, source) so
		// cursor pagination still works without blowing the 15m cooldown.
		if err := s.consumeUIDQuotaErr(ctx, user.UID, "tx15m_"+sourceID+"_"+ratelimit.SanitizeBucketComponent(since), ratelimit.PolicyTransactions[:1]); err != nil {
			return nil, err
		}
		if err := s.consumeUIDQuotaErr(ctx, user.UID, "tx_"+sourceID, ratelimit.PolicyTransactions[1:]); err != nil {
			return nil, err
		}

		accessToken, refreshErr := s.ensureFreshToken(ctx, spec, conn)
		if refreshErr != nil {
			return nil, refreshErr
		}
		page, fetchErr := s.providerClient.FetchTransactions(ctx, spec, accessToken, since)
		if errors.Is(fetchErr, providers.ErrUpstreamUnauthorized) {
			refreshed, retryErr := s.refreshAndPersistToken(ctx, spec, conn)
			if retryErr != nil {
				return nil, retryErr
			}
			page, fetchErr = s.providerClient.FetchTransactions(ctx, spec, refreshed, since)
			if errors.Is(fetchErr, providers.ErrUpstreamUnauthorized) {
				s.markReconnect(ctx, user.UID, sourceID)
				return nil, providers.ErrUpstreamUnauthorized
			}
		}
		if fetchErr != nil {
			return nil, fetchErr
		}

		payload, marshalErr := json.Marshal(page)
		if marshalErr != nil {
			return nil, marshalErr
		}
		entry, _ := s.txCache.Set(ctx, user.UID, sourceID, since, payload)
		return entry, nil
	})
	if err != nil {
		s.writeUpstreamError(w, err)
		return
	}

	entry := val.(*cache.TxCacheEntry)
	w.Header().Set("Cache-Control", "private, max-age=900")
	w.Header().Set("ETag", entry.ETag)
	if cache.MatchesETag(r.Header.Get("If-None-Match"), entry.ETag) {
		w.WriteHeader(http.StatusNotModified)
		return
	}
	writeRawJSON(w, http.StatusOK, entry.Payload)
}

// --- Loyalty Code ---

func (s *Server) handleLoyaltyCode(w http.ResponseWriter, r *http.Request) {
	user, ok := s.authenticate(w, r)
	if !ok {
		return
	}
	sourceID := r.PathValue("source")
	if !providers.SourceIDPattern.MatchString(sourceID) {
		writeError(w, http.StatusBadRequest, "invalid_source", "invalid source identifier")
		return
	}
	mode := strings.TrimSpace(r.URL.Query().Get("mode"))
	if mode != "" {
		if _, valid := validLoyaltyModes[mode]; !valid {
			writeError(w, http.StatusBadRequest, "invalid_mode", "unsupported loyalty code mode")
			return
		}
	}
	ctx := r.Context()

	doc, err := s.registry.Snapshot(ctx)
	if err != nil {
		writeError(w, http.StatusServiceUnavailable, "providers_unavailable", "provider registry unavailable")
		return
	}
	spec, exists := doc.Providers[sourceID]
	if !exists {
		writeError(w, http.StatusNotFound, "unknown_source", "unknown integration source")
		return
	}

	conn, found, err := s.tokenStore.Get(ctx, user.UID, sourceID, true)
	if err != nil {
		writeError(w, http.StatusServiceUnavailable, "store_unavailable", "failed to read connection")
		return
	}
	if !found || conn.Tokens == nil {
		writeError(w, http.StatusForbidden, "not_connected", "integration is not connected")
		return
	}
	if conn.State == store.StateNeedsReconnect {
		writeError(w, http.StatusForbidden, "reconnect_required", "reconnection required")
		return
	}

	cacheKey := user.UID + ":" + sourceID + ":" + mode
	if cached, hit := s.loyaltyCache.Get(cacheKey); hit && !cached.cachedAt.Before(conn.UpdatedAt) {
		cc, usable := loyaltyCacheControl(cached.expiresAt, cached.refreshable, s.now().UTC())
		if usable {
			w.Header().Set("Cache-Control", cc)
			w.Header().Set("ETag", cached.etag)
			if cache.MatchesETag(r.Header.Get("If-None-Match"), cached.etag) {
				w.WriteHeader(http.StatusNotModified)
				return
			}
			if !s.consumeUIDQuota(ctx, w, user.UID, "loyalty_cache_"+sourceID, policyCacheRead) {
				return
			}
			writeRawJSON(w, http.StatusOK, cached.body)
			return
		}
	}

	sfKey := fmt.Sprintf("loyalty:%s:%s:%s", user.UID, sourceID, mode)
	val, err, _ := s.sf.Do(sfKey, func() (any, error) {
		if cached, hit := s.loyaltyCache.Get(cacheKey); hit && !cached.cachedAt.Before(conn.UpdatedAt) {
			if _, usable := loyaltyCacheControl(cached.expiresAt, cached.refreshable, s.now().UTC()); usable {
				return cached, nil
			}
		}
		if err := s.consumeUIDQuotaErr(ctx, user.UID, "loyalty_"+sourceID, ratelimit.PolicyLoyaltyCode); err != nil {
			return cachedLoyaltyEntry{}, err
		}

		accessToken, refreshErr := s.ensureFreshToken(ctx, spec, conn)
		if refreshErr != nil {
			return cachedLoyaltyEntry{}, refreshErr
		}
		payloadObj, fetchErr := s.providerClient.FetchLoyaltyCode(ctx, spec, accessToken, mode, conn.MemberLabel)
		if errors.Is(fetchErr, providers.ErrUpstreamUnauthorized) {
			refreshed, retryErr := s.refreshAndPersistToken(ctx, spec, conn)
			if retryErr != nil {
				return cachedLoyaltyEntry{}, retryErr
			}
			payloadObj, fetchErr = s.providerClient.FetchLoyaltyCode(ctx, spec, refreshed, mode, conn.MemberLabel)
			if errors.Is(fetchErr, providers.ErrUpstreamUnauthorized) {
				s.markReconnect(ctx, user.UID, sourceID)
				return cachedLoyaltyEntry{}, providers.ErrUpstreamUnauthorized
			}
		}
		if fetchErr != nil {
			return cachedLoyaltyEntry{}, fetchErr
		}

		rawBytes, marshalErr := json.Marshal(payloadObj)
		if marshalErr != nil {
			return cachedLoyaltyEntry{}, marshalErr
		}
		var expTime *time.Time
		if payloadObj.ExpiresAt != nil {
			if t, parseErr := time.Parse(time.RFC3339Nano, *payloadObj.ExpiresAt); parseErr == nil {
				u := t.UTC()
				expTime = &u
			}
		}
		entry := cachedLoyaltyEntry{
			body:        rawBytes,
			etag:        cache.ComputeETag(rawBytes),
			expiresAt:   expTime,
			refreshable: payloadObj.Refreshable,
			cachedAt:    s.now().UTC(),
		}
		if !payloadObj.Refreshable && expTime == nil {
			s.loyaltyCache.Set(cacheKey, entry, 24*time.Hour)
		} else if expTime != nil {
			if ttl := expTime.Sub(s.now().UTC()) - 5*time.Second; ttl > 0 {
				s.loyaltyCache.Set(cacheKey, entry, ttl)
			}
		}
		return entry, nil
	})
	if err != nil {
		s.writeUpstreamError(w, err)
		return
	}

	entry := val.(cachedLoyaltyEntry)
	cc, _ := loyaltyCacheControl(entry.expiresAt, entry.refreshable, s.now().UTC())
	w.Header().Set("Cache-Control", cc)
	w.Header().Set("ETag", entry.etag)
	if cache.MatchesETag(r.Header.Get("If-None-Match"), entry.etag) {
		w.WriteHeader(http.StatusNotModified)
		return
	}
	writeRawJSON(w, http.StatusOK, entry.body)
}

func loyaltyCacheControl(expiresAt *time.Time, refreshable bool, now time.Time) (header string, reusable bool) {
	if expiresAt == nil && !refreshable {
		return "private, max-age=86400", true
	}
	if expiresAt != nil {
		rem := int(expiresAt.Sub(now).Seconds())
		if rem <= 0 {
			return "private, no-store", false
		}
		if rem <= 5 {
			return fmt.Sprintf("private, max-age=%d", rem), false
		}
		return fmt.Sprintf("private, max-age=%d", rem), true
	}
	return "private, no-store", false
}

// --- Product Enrichment ---

func (s *Server) handleEnrichment(w http.ResponseWriter, r *http.Request) {
	user, ok := s.authenticate(w, r)
	if !ok {
		return
	}
	gtin := strings.TrimSpace(r.PathValue("gtin"))
	if !gtinPattern.MatchString(gtin) {
		writeError(w, http.StatusBadRequest, "invalid_gtin", "GTIN must be 8 to 14 digits")
		return
	}
	ctx := r.Context()

	if entry, hit, err := s.enrichment.Get(ctx, gtin); err == nil && hit {
		if !entry.Found {
			w.Header().Set("Cache-Control", "public, max-age=86400")
			writeError(w, http.StatusNotFound, "not_found", "product enrichment not found")
			return
		}
		w.Header().Set("Cache-Control", "public, max-age=86400, stale-while-revalidate=604800")
		w.Header().Set("ETag", entry.ETag)
		if cache.MatchesETag(r.Header.Get("If-None-Match"), entry.ETag) {
			w.WriteHeader(http.StatusNotModified)
			return
		}
		if !s.consumeUIDQuota(ctx, w, user.UID, "enrichment_cache", policyCacheRead) {
			return
		}
		writeRawJSON(w, http.StatusOK, entry.Payload)
		return
	}

	val, err, _ := s.sf.Do("enrichment:"+gtin, func() (any, error) {
		if entry, hit, getErr := s.enrichment.Get(ctx, gtin); getErr == nil && hit {
			return entry, nil
		}
		if err := s.consumeUIDQuotaErr(ctx, user.UID, "enrichment", ratelimit.PolicyEnrichment); err != nil {
			return nil, err
		}
		doc, docErr := s.registry.Snapshot(ctx)
		if docErr != nil {
			return nil, docErr
		}
		hint, fetchErr := s.providerClient.FetchEnrichment(ctx, doc, gtin)
		if errors.Is(fetchErr, providers.ErrNotFound) {
			entry, _ := s.enrichment.Set(ctx, gtin, false, nil)
			return entry, nil
		}
		if fetchErr != nil {
			return nil, fetchErr
		}
		payload, marshalErr := json.Marshal(hint)
		if marshalErr != nil {
			return nil, marshalErr
		}
		entry, _ := s.enrichment.Set(ctx, gtin, true, payload)
		return entry, nil
	})
	if err != nil {
		s.writeUpstreamError(w, err)
		return
	}

	entry := val.(*cache.EnrichmentEntry)
	if !entry.Found {
		w.Header().Set("Cache-Control", "public, max-age=86400")
		writeError(w, http.StatusNotFound, "not_found", "product enrichment not found")
		return
	}
	w.Header().Set("Cache-Control", "public, max-age=86400, stale-while-revalidate=604800")
	w.Header().Set("ETag", entry.ETag)
	if cache.MatchesETag(r.Header.Get("If-None-Match"), entry.ETag) {
		w.WriteHeader(http.StatusNotModified)
		return
	}
	writeRawJSON(w, http.StatusOK, entry.Payload)
}

// --- OAuth Refresh & Error Mapping ---

func (s *Server) ensureFreshToken(ctx context.Context, spec providers.ProviderSpec, conn *store.StoredConnection) (string, error) {
	if conn.ExpiresAt != nil && !s.now().UTC().Add(tokenSkew).Before(*conn.ExpiresAt) {
		return s.refreshAndPersistToken(ctx, spec, conn)
	}
	return conn.Tokens.AccessToken, nil
}

func (s *Server) refreshAndPersistToken(ctx context.Context, spec providers.ProviderSpec, conn *store.StoredConnection) (string, error) {
	sfKey := "refresh:" + conn.UID + ":" + conn.SourceID
	val, err, _ := s.sf.Do(sfKey, func() (any, error) {
		refreshed, err := s.providerClient.RefreshToken(ctx, spec, conn)
		if err != nil {
			if errors.Is(err, providers.ErrUpstreamUnauthorized) {
				s.markReconnect(ctx, conn.UID, conn.SourceID)
			}
			return "", err
		}
		if _, putErr := s.tokenStore.Put(ctx, conn.UID, conn.SourceID, *refreshed); putErr != nil {
			return "", putErr
		}
		s.connCache.Delete(conn.UID)
		return refreshed.AccessToken, nil
	})
	if err != nil {
		return "", err
	}
	return val.(string), nil
}

func (s *Server) markReconnect(ctx context.Context, uid, sourceID string) {
	_ = s.tokenStore.MarkNeedsReconnect(ctx, uid, sourceID)
	s.connCache.Delete(uid)
}

func (s *Server) writeUpstreamError(w http.ResponseWriter, err error) {
	var rlErr *providers.RateLimitError
	var quotaErr *uidQuotaError
	switch {
	case errors.As(err, &quotaErr):
		setRetryAfter(w, quotaErr.retryAfter)
		writeError(w, http.StatusTooManyRequests, "rate_limited", "rate limit exceeded")
	case errors.Is(err, errRateLimiterUnavailable):
		writeError(w, http.StatusServiceUnavailable, "rate_limiter_unavailable", "rate limiter error")
	case errors.Is(err, providers.ErrUpstreamUnauthorized):
		writeError(w, http.StatusForbidden, "reconnect_required", "upstream authentication expired; reconnect required")
	case errors.As(err, &rlErr):
		setRetryAfter(w, rlErr.RetryAfter)
		writeError(w, http.StatusTooManyRequests, "upstream_rate_limited", "upstream provider rate limited")
	case errors.Is(err, providers.ErrUpstreamSchema):
		writeError(w, http.StatusBadGateway, "upstream_schema_error", "upstream response format invalid")
	default:
		writeError(w, http.StatusServiceUnavailable, "upstream_unavailable", "upstream provider unavailable")
	}
}
