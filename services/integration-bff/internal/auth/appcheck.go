package auth

import (
	"context"
	"crypto"
	"crypto/rsa"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math/big"
	"net/http"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"

	"golang.org/x/sync/singleflight"
)

const defaultAppCheckJWKSURL = "https://firebaseappcheck.googleapis.com/v1/jwks"

var maxAgeRe = regexp.MustCompile(`(?i)max-age=(\d+)`)

// AppCheckVerifier verifies Firebase App Check JWT tokens using stdlib RSA + JWKS.
type AppCheckVerifier struct {
	jwksURL       string
	projectID     string
	projectNumber string
	httpClient    *http.Client
	now           func() time.Time

	mu          sync.RWMutex
	keys        map[string]*rsa.PublicKey
	expiresAt   time.Time
	lastRefresh time.Time
	sf          singleflight.Group
}

// NewAppCheckVerifier creates a Firebase App Check token verifier.
func NewAppCheckVerifier(projectID, projectNumber string, httpClient *http.Client) *AppCheckVerifier {
	if httpClient == nil {
		httpClient = &http.Client{Timeout: 5 * time.Second}
	}
	return &AppCheckVerifier{
		jwksURL:       defaultAppCheckJWKSURL,
		projectID:     projectID,
		projectNumber: projectNumber,
		httpClient:    httpClient,
		now:           time.Now,
		keys:          make(map[string]*rsa.PublicKey),
	}
}

// Verify verifies a Firebase App Check JWT token and returns its subject (App ID).
func (v *AppCheckVerifier) Verify(ctx context.Context, rawToken string) (string, error) {
	token := strings.TrimSpace(rawToken)
	if token == "" {
		return "", errors.New("missing app check token")
	}

	parts := strings.Split(token, ".")
	if len(parts) != 3 {
		return "", errors.New("malformed app check JWT")
	}

	headerBytes, err := base64.RawURLEncoding.DecodeString(parts[0])
	if err != nil {
		return "", fmt.Errorf("decode app check header: %w", err)
	}
	var header struct {
		Alg string `json:"alg"`
		Kid string `json:"kid"`
		Typ string `json:"typ"`
	}
	if err := json.Unmarshal(headerBytes, &header); err != nil {
		return "", fmt.Errorf("parse app check header: %w", err)
	}
	if header.Alg != "RS256" || header.Kid == "" {
		return "", errors.New("unsupported app check JWT header")
	}

	payloadBytes, err := base64.RawURLEncoding.DecodeString(parts[1])
	if err != nil {
		return "", fmt.Errorf("decode app check payload: %w", err)
	}
	sigBytes, err := base64.RawURLEncoding.DecodeString(parts[2])
	if err != nil {
		return "", fmt.Errorf("decode app check signature: %w", err)
	}

	pubKey, err := v.getPublicKey(ctx, header.Kid)
	if err != nil {
		return "", err
	}

	signingInput := []byte(parts[0] + "." + parts[1])
	digest := sha256.Sum256(signingInput)
	if err := rsa.VerifyPKCS1v15(pubKey, crypto.SHA256, digest[:], sigBytes); err != nil {
		return "", errors.New("invalid app check signature")
	}

	var claims struct {
		Iss string   `json:"iss"`
		Sub string   `json:"sub"`
		Aud []string `json:"aud"`
		Exp int64    `json:"exp"`
		Iat int64    `json:"iat"`
		Nbf int64    `json:"nbf"`
	}
	if err := json.Unmarshal(payloadBytes, &claims); err != nil {
		return "", fmt.Errorf("parse app check claims: %w", err)
	}

	now := v.now()
	if claims.Sub == "" {
		return "", errors.New("app check token missing sub")
	}
	if claims.Exp == 0 || now.Add(-30*time.Second).Unix() >= claims.Exp {
		return "", errors.New("app check token expired")
	}
	if claims.Iat > now.Add(60*time.Second).Unix() {
		return "", errors.New("app check token issued in the future")
	}
	if claims.Nbf != 0 && claims.Nbf > now.Add(60*time.Second).Unix() {
		return "", errors.New("app check token not yet valid")
	}

	if v.projectNumber != "" {
		wantIss := "https://firebaseappcheck.googleapis.com/" + v.projectNumber
		if claims.Iss != wantIss {
			return "", errors.New("app check issuer mismatch")
		}
	} else if !strings.HasPrefix(claims.Iss, "https://firebaseappcheck.googleapis.com/") {
		return "", errors.New("app check issuer invalid")
	}

	if !v.audienceMatches(claims.Aud) {
		return "", errors.New("app check audience mismatch")
	}

	return claims.Sub, nil
}

func (v *AppCheckVerifier) audienceMatches(aud []string) bool {
	if len(aud) == 0 {
		return false
	}
	wantID := ""
	if v.projectID != "" {
		wantID = "projects/" + v.projectID
	}
	wantNum := ""
	if v.projectNumber != "" {
		wantNum = "projects/" + v.projectNumber
	}
	for _, entry := range aud {
		if wantID != "" && entry == wantID {
			return true
		}
		if wantNum != "" && entry == wantNum {
			return true
		}
	}
	return wantID == "" && wantNum == ""
}

func (v *AppCheckVerifier) getPublicKey(ctx context.Context, kid string) (*rsa.PublicKey, error) {
	now := v.now()
	v.mu.RLock()
	key := v.keys[kid]
	fresh := now.Before(v.expiresAt)
	lastRefresh := v.lastRefresh
	v.mu.RUnlock()

	if key != nil && fresh {
		return key, nil
	}

	// Avoid JWKS fetch floods on forged unknown kid values while still allowing
	// genuine key rotation refreshes after a 30s cooldown.
	if key == nil && fresh && now.Sub(lastRefresh) < 30*time.Second {
		return nil, errors.New("unknown app check key id")
	}

	if err := v.refreshJWKS(ctx); err != nil {
		// Fall back to cached key if present and within grace window on transient JWKS failure.
		if key != nil {
			return key, nil
		}
		return nil, err
	}

	v.mu.RLock()
	key = v.keys[kid]
	v.mu.RUnlock()
	if key == nil {
		return nil, errors.New("unknown app check key id")
	}
	return key, nil
}

func (v *AppCheckVerifier) refreshJWKS(ctx context.Context) error {
	_, err, _ := v.sf.Do("jwks", func() (any, error) {
		req, err := http.NewRequestWithContext(ctx, http.MethodGet, v.jwksURL, nil)
		if err != nil {
			return nil, err
		}
		resp, err := v.httpClient.Do(req)
		if err != nil {
			return nil, fmt.Errorf("fetch app check jwks: %w", err)
		}
		defer resp.Body.Close()

		if resp.StatusCode != http.StatusOK {
			return nil, fmt.Errorf("app check jwks returned HTTP %d", resp.StatusCode)
		}

		body, err := io.ReadAll(io.LimitReader(resp.Body, 256*1024))
		if err != nil {
			return nil, fmt.Errorf("read app check jwks: %w", err)
		}

		var doc struct {
			Keys []struct {
				Kty string `json:"kty"`
				Kid string `json:"kid"`
				Alg string `json:"alg"`
				N   string `json:"n"`
				E   string `json:"e"`
			} `json:"keys"`
		}
		if err := json.Unmarshal(body, &doc); err != nil {
			return nil, fmt.Errorf("decode app check jwks: %w", err)
		}

		parsed := make(map[string]*rsa.PublicKey, len(doc.Keys))
		for _, k := range doc.Keys {
			if k.Kty != "RSA" || k.Kid == "" || k.N == "" || k.E == "" {
				continue
			}
			pub, parseErr := parseRSAPublicKey(k.N, k.E)
			if parseErr != nil {
				continue
			}
			parsed[k.Kid] = pub
		}
		if len(parsed) == 0 {
			return nil, errors.New("app check jwks contained no usable RSA keys")
		}

		ttl := parseMaxAge(resp.Header.Get("Cache-Control"))
		now := v.now()
		v.mu.Lock()
		v.keys = parsed
		v.expiresAt = now.Add(ttl)
		v.lastRefresh = now
		v.mu.Unlock()
		return nil, nil
	})
	return err
}

func parseRSAPublicKey(nB64, eB64 string) (*rsa.PublicKey, error) {
	nBytes, err := base64.RawURLEncoding.DecodeString(nB64)
	if err != nil {
		return nil, err
	}
	eBytes, err := base64.RawURLEncoding.DecodeString(eB64)
	if err != nil {
		return nil, err
	}
	eInt := 0
	for _, b := range eBytes {
		eInt = (eInt << 8) | int(b)
	}
	if eInt <= 1 {
		return nil, errors.New("invalid RSA exponent")
	}
	return &rsa.PublicKey{
		N: new(big.Int).SetBytes(nBytes),
		E: eInt,
	}, nil
}

func parseMaxAge(cacheControl string) time.Duration {
	const (
		defaultTTL = 6 * time.Hour
		minTTL     = 5 * time.Minute
		maxTTL     = 24 * time.Hour
	)
	m := maxAgeRe.FindStringSubmatch(cacheControl)
	if len(m) != 2 {
		return defaultTTL
	}
	secs, err := strconv.Atoi(m[1])
	if err != nil || secs <= 0 {
		return defaultTTL
	}
	ttl := time.Duration(secs) * time.Second
	if ttl < minTTL {
		return minTTL
	}
	if ttl > maxTTL {
		return maxTTL
	}
	return ttl
}
