package config

import (
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"fmt"
	"net/url"
	"os"
	"strconv"
	"strings"
)

const (
	EnvTest       = "test"
	EnvProduction = "production"
)

// Config holds validated runtime configuration for the Integration BFF and
// maintenance job.
type Config struct {
	AppEnv                    string
	Port                      string
	GCPProjectID              string
	GCPProjectNumber          string
	AllowMockProviders        bool
	DevAuthBypass             bool
	AppCheckEnforce           bool
	AllowedOrigins            []string
	AllowedOriginSet          map[string]struct{}
	TokenEncryptionKey        []byte
	QAEntitlementUIDs         map[string]struct{}
	IntegrationProvidersJSON  string
	IntegrationProvidersSecret string
}

// LoadFromEnv loads and validates BFF configuration from environment variables.
// In production, any insecure override or missing critical setting fails closed.
func LoadFromEnv() (*Config, error) {
	return Load(os.LookupEnv)
}

// Load loads and validates BFF configuration from the supplied lookup function.
func Load(lookup func(string) (string, bool)) (*Config, error) {
	get := func(key string) string {
		v, _ := lookup(key)
		return strings.TrimSpace(v)
	}

	appEnv := get("APP_ENV")
	if appEnv != EnvTest && appEnv != EnvProduction {
		return nil, fmt.Errorf("APP_ENV must be %q or %q, got %q", EnvTest, EnvProduction, appEnv)
	}

	port := get("PORT")
	if port == "" {
		port = "8080"
	}
	portNum, err := strconv.Atoi(port)
	if err != nil || portNum < 1 || portNum > 65535 {
		return nil, fmt.Errorf("PORT must be a valid TCP port (1-65535), got %q", port)
	}

	allowMock, err := parseBoolEnv(lookup, "ALLOW_MOCK_PROVIDERS", false)
	if err != nil {
		return nil, err
	}
	devAuthBypass, err := parseBoolEnv(lookup, "DEV_AUTH_BYPASS", false)
	if err != nil {
		return nil, err
	}
	appCheckEnforce, err := parseBoolEnv(lookup, "APP_CHECK_ENFORCE", true)
	if err != nil {
		return nil, err
	}

	rawOrigins := get("ALLOWED_ORIGINS")
	origins, originSet, hasWildcard, err := parseOrigins(rawOrigins)
	if err != nil {
		return nil, err
	}

	qaUIDs := parseSet(get("QA_ENTITLEMENT_UIDS"))
	projectID := get("GCP_PROJECT_ID")
	projectNumber := get("GCP_PROJECT_NUMBER")

	rawKey := get("TOKEN_ENCRYPTION_KEY")
	var encKey []byte
	if rawKey != "" {
		encKey, err = DecodeKey32(rawKey)
		if err != nil {
			return nil, fmt.Errorf("TOKEN_ENCRYPTION_KEY: %w", err)
		}
	}

	if appEnv == EnvProduction {
		if allowMock {
			return nil, errors.New("production fail-closed: ALLOW_MOCK_PROVIDERS must not be true")
		}
		if devAuthBypass {
			return nil, errors.New("production fail-closed: DEV_AUTH_BYPASS must not be true")
		}
		if !appCheckEnforce {
			return nil, errors.New("production fail-closed: APP_CHECK_ENFORCE must not be false")
		}
		if len(origins) == 0 || hasWildcard {
			return nil, errors.New("production fail-closed: ALLOWED_ORIGINS must be non-empty and must not contain '*'")
		}
		for _, origin := range origins {
			u, parseErr := url.Parse(origin)
			if parseErr != nil || u.Scheme != "https" {
				return nil, fmt.Errorf("production fail-closed: ALLOWED_ORIGINS entry %q must use https://", origin)
			}
		}
		if len(encKey) != 32 {
			return nil, errors.New("production fail-closed: TOKEN_ENCRYPTION_KEY is missing or not a valid 32-byte key")
		}
		if len(qaUIDs) > 0 {
			return nil, errors.New("production fail-closed: QA_ENTITLEMENT_UIDS must not be set in production")
		}
		if projectID == "" {
			return nil, errors.New("production fail-closed: GCP_PROJECT_ID is required")
		}
	} else {
		if hasWildcard {
			return nil, errors.New("ALLOWED_ORIGINS must not contain wildcard '*'")
		}
		if len(encKey) == 0 {
			if !allowMock {
				return nil, errors.New("TOKEN_ENCRYPTION_KEY is required when ALLOW_MOCK_PROVIDERS is false")
			}
			encKey = make([]byte, 32)
			if _, randErr := rand.Read(encKey); randErr != nil {
				return nil, fmt.Errorf("generate ephemeral test encryption key: %w", randErr)
			}
		}
	}

	return &Config{
		AppEnv:                     appEnv,
		Port:                       port,
		GCPProjectID:               projectID,
		GCPProjectNumber:           projectNumber,
		AllowMockProviders:         allowMock,
		DevAuthBypass:              devAuthBypass,
		AppCheckEnforce:            appCheckEnforce,
		AllowedOrigins:             origins,
		AllowedOriginSet:           originSet,
		TokenEncryptionKey:         encKey,
		QAEntitlementUIDs:          qaUIDs,
		IntegrationProvidersJSON:   get("INTEGRATION_PROVIDERS_JSON"),
		IntegrationProvidersSecret: get("INTEGRATION_PROVIDERS_SECRET"),
	}, nil
}

// LoadMaintenanceFromEnv validates the minimal configuration required by the
// maintenance job entrypoint.
func LoadMaintenanceFromEnv() (*Config, error) {
	return LoadMaintenance(os.LookupEnv)
}

// LoadMaintenance validates maintenance-job config from the supplied lookup.
func LoadMaintenance(lookup func(string) (string, bool)) (*Config, error) {
	get := func(key string) string {
		v, _ := lookup(key)
		return strings.TrimSpace(v)
	}
	appEnv := get("APP_ENV")
	if appEnv != EnvTest && appEnv != EnvProduction {
		return nil, fmt.Errorf("APP_ENV must be %q or %q, got %q", EnvTest, EnvProduction, appEnv)
	}
	projectID := get("GCP_PROJECT_ID")
	if projectID == "" {
		return nil, errors.New("GCP_PROJECT_ID is required for maintenance job")
	}
	return &Config{
		AppEnv:       appEnv,
		GCPProjectID: projectID,
	}, nil
}

// DecodeKey32 decodes a 32-byte key from 64-char hex or base64 (standard, URL,
// padded, or unpadded).
func DecodeKey32(raw string) ([]byte, error) {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return nil, errors.New("empty key")
	}
	if len(trimmed) == 64 {
		if decoded, err := hex.DecodeString(trimmed); err == nil && len(decoded) == 32 {
			return decoded, nil
		}
	}
	encodings := []*base64.Encoding{
		base64.StdEncoding,
		base64.RawStdEncoding,
		base64.URLEncoding,
		base64.RawURLEncoding,
	}
	for _, enc := range encodings {
		if decoded, err := enc.DecodeString(trimmed); err == nil && len(decoded) == 32 {
			return decoded, nil
		}
	}
	return nil, errors.New("key must be 32 bytes encoded as base64 or 64-char hex")
}

func parseBoolEnv(lookup func(string) (string, bool), key string, defaultVal bool) (bool, error) {
	raw, ok := lookup(key)
	if !ok || strings.TrimSpace(raw) == "" {
		return defaultVal, nil
	}
	val, err := strconv.ParseBool(strings.TrimSpace(raw))
	if err != nil {
		return false, fmt.Errorf("%s must be a boolean, got %q", key, raw)
	}
	return val, nil
}

func parseOrigins(raw string) ([]string, map[string]struct{}, bool, error) {
	if raw == "" {
		return nil, map[string]struct{}{}, false, nil
	}
	parts := strings.Split(raw, ",")
	origins := make([]string, 0, len(parts))
	originSet := make(map[string]struct{}, len(parts))
	hasWildcard := false
	for _, p := range parts {
		origin := strings.TrimSpace(p)
		if origin == "" {
			continue
		}
		if origin == "*" || strings.Contains(origin, "*") {
			hasWildcard = true
			continue
		}
		u, err := url.Parse(origin)
		if err != nil || (u.Scheme != "https" && u.Scheme != "http") || u.Host == "" || u.Path != "" && u.Path != "/" {
			return nil, nil, false, fmt.Errorf("invalid origin %q in ALLOWED_ORIGINS", origin)
		}
		normalized := u.Scheme + "://" + u.Host
		if _, exists := originSet[normalized]; !exists {
			originSet[normalized] = struct{}{}
			origins = append(origins, normalized)
		}
	}
	return origins, originSet, hasWildcard, nil
}

func parseSet(raw string) map[string]struct{} {
	res := make(map[string]struct{})
	if raw == "" {
		return res
	}
	for _, part := range strings.Split(raw, ",") {
		item := strings.TrimSpace(part)
		if item != "" {
			res[item] = struct{}{}
		}
	}
	return res
}
