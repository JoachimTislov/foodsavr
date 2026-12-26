package auth

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"sync"
	"time"

	"cloud.google.com/go/firestore"
	firebase "firebase.google.com/go/v4"
	fbauth "firebase.google.com/go/v4/auth"
	"golang.org/x/sync/singleflight"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"
)

// VerifiedUser represents the authenticated Firebase caller.
type VerifiedUser struct {
	UID    string
	Claims map[string]any
}

// IDTokenVerifier verifies Firebase ID tokens.
type IDTokenVerifier interface {
	VerifyIDToken(ctx context.Context, idToken string) (*VerifiedUser, error)
}

// FirebaseAuthVerifier wraps firebase.google.com/go/v4/auth.Client.
type FirebaseAuthVerifier struct {
	client *fbauth.Client
}

// NewFirebaseAuthVerifier initializes Firebase Auth client for projectID.
func NewFirebaseAuthVerifier(ctx context.Context, projectID string) (*FirebaseAuthVerifier, error) {
	app, err := firebase.NewApp(ctx, &firebase.Config{ProjectID: projectID})
	if err != nil {
		return nil, fmt.Errorf("init firebase app: %w", err)
	}
	client, err := app.Auth(ctx)
	if err != nil {
		return nil, fmt.Errorf("init firebase auth client: %w", err)
	}
	return &FirebaseAuthVerifier{client: client}, nil
}

// VerifyIDToken verifies a Firebase Auth JWT (including public-key caching).
func (v *FirebaseAuthVerifier) VerifyIDToken(ctx context.Context, idToken string) (*VerifiedUser, error) {
	tok, err := v.client.VerifyIDToken(ctx, idToken)
	if err != nil {
		return nil, err
	}
	return &VerifiedUser{
		UID:    tok.UID,
		Claims: tok.Claims,
	}, nil
}

// EntitlementLookup reads fallback entitlement state when custom claims are absent.
type EntitlementLookup interface {
	HasCloudEntitlement(ctx context.Context, uid string) (bool, error)
}

// FirestoreEntitlementLookup reads trusted entitlement state from Firestore.
type FirestoreEntitlementLookup struct {
	client *firestore.Client
}

// NewFirestoreEntitlementLookup constructs a Firestore-backed fallback lookup.
func NewFirestoreEntitlementLookup(client *firestore.Client) *FirestoreEntitlementLookup {
	return &FirestoreEntitlementLookup{client: client}
}

// HasCloudEntitlement checks users/{uid} and entitlements/{uid} for pro/family
// plan or explicit cloud entitlement.
func (f *FirestoreEntitlementLookup) HasCloudEntitlement(ctx context.Context, uid string) (bool, error) {
	if f == nil || f.client == nil {
		return false, nil
	}
	if ok, found, err := f.checkDoc(ctx, "users", uid); err != nil {
		return false, err
	} else if found {
		return ok, nil
	}
	if ok, found, err := f.checkDoc(ctx, "entitlements", uid); err != nil {
		return false, err
	} else if found {
		return ok, nil
	}
	return false, nil
}

func (f *FirestoreEntitlementLookup) checkDoc(ctx context.Context, collection, uid string) (granted bool, found bool, err error) {
	snap, err := f.client.Collection(collection).Doc(uid).Get(ctx)
	if err != nil {
		if status.Code(err) == codes.NotFound {
			return false, false, nil
		}
		return false, false, err
	}
	data := snap.Data()
	ok, decided := claimsGrantCloud(data)
	if decided {
		return ok, true, nil
	}
	return false, false, nil
}

// EntitlementChecker resolves whether a user holds the `cloud` (`pro`/`family`)
// entitlement using:
//  1. QA allowlist in `test` mode only
//  2. Firebase Auth Custom Claims (`plan`, `entitlements`, `tier`) — 0 Firestore reads
//  3. 10-minute in-memory cached Firestore fallback when claims are absent
type EntitlementChecker struct {
	allowQA   bool
	qaUIDs    map[string]struct{}
	fallback  EntitlementLookup
	cacheTTL  time.Duration
	maxCached int
	now       func() time.Time

	mu    sync.RWMutex
	cache map[string]cachedEntitlement
	sf    singleflight.Group
}

type cachedEntitlement struct {
	granted   bool
	expiresAt time.Time
}

// NewEntitlementChecker constructs an EntitlementChecker.
func NewEntitlementChecker(isTestEnv bool, qaUIDs map[string]struct{}, fallback EntitlementLookup) *EntitlementChecker {
	copiedQA := make(map[string]struct{}, len(qaUIDs))
	if isTestEnv {
		for k := range qaUIDs {
			copiedQA[k] = struct{}{}
		}
	}
	return &EntitlementChecker{
		allowQA:   isTestEnv,
		qaUIDs:    copiedQA,
		fallback:  fallback,
		cacheTTL:  10 * time.Minute,
		maxCached: 10000,
		now:       time.Now,
		cache:     make(map[string]cachedEntitlement),
	}
}

// Check verifies whether user holds the `cloud` entitlement.
func (c *EntitlementChecker) Check(ctx context.Context, user *VerifiedUser) (bool, error) {
	if user == nil || strings.TrimSpace(user.UID) == "" {
		return false, errors.New("missing authenticated user")
	}
	if c.allowQA {
		if _, ok := c.qaUIDs[user.UID]; ok {
			return true, nil
		}
	}

	if granted, decided := claimsGrantCloud(user.Claims); decided {
		return granted, nil
	}

	now := c.now()
	c.mu.RLock()
	entry, ok := c.cache[user.UID]
	c.mu.RUnlock()
	if ok && now.Before(entry.expiresAt) {
		return entry.granted, nil
	}

	if c.fallback == nil {
		return false, nil
	}

	val, err, _ := c.sf.Do(user.UID, func() (any, error) {
		granted, lookupErr := c.fallback.HasCloudEntitlement(ctx, user.UID)
		if lookupErr != nil {
			return false, lookupErr
		}
		c.storeCached(user.UID, granted, c.now().Add(c.cacheTTL))
		return granted, nil
	})
	if err != nil {
		return false, err
	}
	return val.(bool), nil
}

func (c *EntitlementChecker) storeCached(uid string, granted bool, expiresAt time.Time) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if len(c.cache) >= c.maxCached {
		now := c.now()
		for k, v := range c.cache {
			if !now.Before(v.expiresAt) {
				delete(c.cache, k)
			}
		}
		if len(c.cache) >= c.maxCached {
			// Evict an arbitrary entry to stay strictly memory-bounded.
			for k := range c.cache {
				delete(c.cache, k)
				break
			}
		}
	}
	c.cache[uid] = cachedEntitlement{granted: granted, expiresAt: expiresAt}
}

// claimsGrantCloud inspects custom claims (`plan`, `tier`, `entitlements`,
// `cloud`). Returns (granted, decided) where decided=false means the claims had
// no entitlement signal and a fallback lookup may be consulted.
func claimsGrantCloud(claims map[string]any) (bool, bool) {
	if len(claims) == 0 {
		return false, false
	}

	if rawCloud, ok := claims["cloud"]; ok {
		if b, isBool := rawCloud.(bool); isBool {
			return b, true
		}
	}

	if rawEnt, ok := claims["entitlements"]; ok && rawEnt != nil {
		switch ent := rawEnt.(type) {
		case map[string]any:
			if v, ok := ent["cloud"].(bool); ok {
				return v, true
			}
			if v, ok := ent["pro"].(bool); ok && v {
				return true, true
			}
			if v, ok := ent["family"].(bool); ok && v {
				return true, true
			}
			return false, true
		case []any:
			for _, item := range ent {
				if s, ok := item.(string); ok && isCloudKey(s) {
					return true, true
				}
			}
			return false, true
		case []string:
			for _, s := range ent {
				if isCloudKey(s) {
					return true, true
				}
			}
			return false, true
		}
	}

	for _, key := range []string{"plan", "tier"} {
		if raw, ok := claims[key]; ok {
			if s, isStr := raw.(string); isStr && strings.TrimSpace(s) != "" {
				return isCloudPlan(s), true
			}
		}
	}

	return false, false
}

func isCloudPlan(plan string) bool {
	switch strings.ToLower(strings.TrimSpace(plan)) {
	case "pro", "family":
		return true
	default:
		return false
	}
}

func isCloudKey(key string) bool {
	switch strings.ToLower(strings.TrimSpace(key)) {
	case "cloud", "pro", "family":
		return true
	default:
		return false
	}
}
