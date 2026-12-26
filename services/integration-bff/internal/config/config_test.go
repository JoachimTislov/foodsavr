package config

import (
	"encoding/base64"
	"encoding/hex"
	"strings"
	"testing"
)

func validBase64Key() string {
	key := make([]byte, 32)
	for i := range key {
		key[i] = byte(i + 1)
	}
	return base64.StdEncoding.EncodeToString(key)
}

func validHexKey() string {
	key := make([]byte, 32)
	for i := range key {
		key[i] = byte(i + 1)
	}
	return hex.EncodeToString(key)
}

func mapLookup(m map[string]string) func(string) (string, bool) {
	return func(k string) (string, bool) {
		v, ok := m[k]
		return v, ok
	}
}

func baseProdEnv() map[string]string {
	return map[string]string{
		"APP_ENV":              "production",
		"GCP_PROJECT_ID":       "foodsavr-prod",
		"ALLOWED_ORIGINS":      "https://foodsavr.web.app,https://foodsavr.firebaseapp.com",
		"TOKEN_ENCRYPTION_KEY": validBase64Key(),
		"APP_CHECK_ENFORCE":    "true",
		"ALLOW_MOCK_PROVIDERS": "false",
		"DEV_AUTH_BYPASS":      "false",
	}
}

func TestLoadProductionValid(t *testing.T) {
	cfg, err := Load(mapLookup(baseProdEnv()))
	if err != nil {
		t.Fatalf("expected valid prod config, got error: %v", err)
	}
	if cfg.AppEnv != EnvProduction || len(cfg.AllowedOrigins) != 2 || len(cfg.TokenEncryptionKey) != 32 {
		t.Fatalf("unexpected config values: %+v", cfg)
	}
}

func TestLoadProductionAcceptsHexKey(t *testing.T) {
	env := baseProdEnv()
	env["TOKEN_ENCRYPTION_KEY"] = validHexKey()
	cfg, err := Load(mapLookup(env))
	if err != nil {
		t.Fatalf("expected valid hex key in prod, got: %v", err)
	}
	if len(cfg.TokenEncryptionKey) != 32 {
		t.Fatalf("expected 32-byte key, got %d", len(cfg.TokenEncryptionKey))
	}
}

func TestLoadProductionFailsClosed(t *testing.T) {
	cases := []struct {
		name   string
		mutate func(map[string]string)
	}{
		{"invalid_app_env", func(m map[string]string) { m["APP_ENV"] = "staging" }},
		{"missing_app_env", func(m map[string]string) { delete(m, "APP_ENV") }},
		{"allow_mock_true", func(m map[string]string) { m["ALLOW_MOCK_PROVIDERS"] = "true" }},
		{"dev_auth_bypass_true", func(m map[string]string) { m["DEV_AUTH_BYPASS"] = "true" }},
		{"app_check_false", func(m map[string]string) { m["APP_CHECK_ENFORCE"] = "false" }},
		{"empty_origins", func(m map[string]string) { m["ALLOWED_ORIGINS"] = "" }},
		{"wildcard_origin", func(m map[string]string) { m["ALLOWED_ORIGINS"] = "*" }},
		{"wildcard_subdomain", func(m map[string]string) { m["ALLOWED_ORIGINS"] = "https://*.web.app" }},
		{"http_origin_in_prod", func(m map[string]string) { m["ALLOWED_ORIGINS"] = "http://localhost:8080" }},
		{"missing_enc_key", func(m map[string]string) { delete(m, "TOKEN_ENCRYPTION_KEY") }},
		{"short_enc_key", func(m map[string]string) { m["TOKEN_ENCRYPTION_KEY"] = base64.StdEncoding.EncodeToString([]byte("short")) }},
		{"qa_uids_in_prod", func(m map[string]string) { m["QA_ENTITLEMENT_UIDS"] = "uid-1" }},
		{"missing_project_id", func(m map[string]string) { delete(m, "GCP_PROJECT_ID") }},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			env := baseProdEnv()
			tc.mutate(env)
			if _, err := Load(mapLookup(env)); err == nil {
				t.Fatalf("expected error for %s, got nil", tc.name)
			}
		})
	}
}

func TestLoadTestEnvironment(t *testing.T) {
	env := map[string]string{
		"APP_ENV":              "test",
		"GCP_PROJECT_ID":       "foodsavr-test",
		"ALLOW_MOCK_PROVIDERS": "true",
		"APP_CHECK_ENFORCE":    "false",
		"ALLOWED_ORIGINS":      "https://foodsavr-test.web.app, http://localhost:3000",
		"QA_ENTITLEMENT_UIDS":  "qa-user-1, qa-user-2",
	}
	cfg, err := Load(mapLookup(env))
	if err != nil {
		t.Fatalf("expected valid test config, got: %v", err)
	}
	if !cfg.AllowMockProviders || cfg.AppCheckEnforce {
		t.Fatalf("unexpected flags: %+v", cfg)
	}
	if _, ok := cfg.AllowedOriginSet["http://localhost:3000"]; !ok {
		t.Fatalf("expected localhost in AllowedOriginSet: %+v", cfg.AllowedOriginSet)
	}
	if _, ok := cfg.QAEntitlementUIDs["qa-user-1"]; !ok {
		t.Fatalf("expected qa-user-1 in QAEntitlementUIDs")
	}
	if len(cfg.TokenEncryptionKey) != 32 {
		t.Fatalf("expected ephemeral 32-byte key in mock test mode, got %d", len(cfg.TokenEncryptionKey))
	}

	// Test env still rejects wildcard origins.
	env["ALLOWED_ORIGINS"] = "*"
	if _, err := Load(mapLookup(env)); err == nil || !strings.Contains(err.Error(), "wildcard") {
		t.Fatalf("expected wildcard rejection in test mode, got %v", err)
	}
}
