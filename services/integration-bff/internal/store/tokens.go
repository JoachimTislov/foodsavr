package store

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"sort"
	"sync"
	"time"

	"cloud.google.com/go/firestore"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"

	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/crypto"
)

const CollectionTokens = "bff_tokens"

const (
	StateConnected      = "connected"
	StateNeedsReconnect = "needsReconnect"
)

// TokenPayload contains the sensitive user OAuth/session tokens encrypted at rest.
type TokenPayload struct {
	AccessToken  string `json:"accessToken"`
	RefreshToken string `json:"refreshToken"`
	IDToken      string `json:"idToken,omitempty"`
}

// TokenInput carries decrypted token material and metadata to persist.
type TokenInput struct {
	AccessToken    string
	RefreshToken   string
	IDToken        string
	ExpiresAt      *time.Time
	ConsentVersion string
	MemberLabel    string
}

// StoredConnection represents a user's stored connection metadata and
// optionally decrypted token payload.
type StoredConnection struct {
	UID            string
	SourceID       string
	State          string
	ConsentVersion string
	MemberLabel    string
	ExpiresAt      *time.Time
	UpdatedAt      time.Time
	Tokens         *TokenPayload
}

// TokenStore persists encrypted per-user integration tokens in `bff_tokens/{uid}__{source}`.
type TokenStore interface {
	Put(ctx context.Context, uid, sourceID string, in TokenInput) (*StoredConnection, error)
	Get(ctx context.Context, uid, sourceID string, decrypt bool) (*StoredConnection, bool, error)
	ListMetadata(ctx context.Context, uid string) ([]*StoredConnection, error)
	MarkNeedsReconnect(ctx context.Context, uid, sourceID string) error
	Delete(ctx context.Context, uid, sourceID string) error
}

func tokenDocID(uid, sourceID string) string {
	return uid + "__" + sourceID
}

// FirestoreTokenStore encrypts tokens with AES-256-GCM before writing to Firestore.
type FirestoreTokenStore struct {
	client *firestore.Client
	cipher *crypto.TokenCipher
	now    func() time.Time
}

// NewFirestoreTokenStore constructs a Firestore-backed TokenStore.
func NewFirestoreTokenStore(client *firestore.Client, cipher *crypto.TokenCipher) *FirestoreTokenStore {
	return &FirestoreTokenStore{
		client: client,
		cipher: cipher,
		now:    time.Now,
	}
}

func (s *FirestoreTokenStore) Put(ctx context.Context, uid, sourceID string, in TokenInput) (*StoredConnection, error) {
	if s.cipher == nil {
		return nil, errors.New("token cipher required")
	}
	payloadBytes, err := json.Marshal(TokenPayload{
		AccessToken:  in.AccessToken,
		RefreshToken: in.RefreshToken,
		IDToken:      in.IDToken,
	})
	if err != nil {
		return nil, fmt.Errorf("marshal tokens: %w", err)
	}
	nonce, ciphertext, err := s.cipher.Encrypt(payloadBytes, crypto.AAD(uid, sourceID))
	if err != nil {
		return nil, err
	}

	now := s.now().UTC()
	fields := map[string]any{
		"uid":            uid,
		"sourceId":       sourceID,
		"state":          StateConnected,
		"consentVersion": in.ConsentVersion,
		"nonce":          nonce,
		"ciphertext":     ciphertext,
		"keyVersion":     1,
		"updatedAt":      now,
	}
	if in.MemberLabel != "" {
		fields["memberLabel"] = in.MemberLabel
	}
	if in.ExpiresAt != nil {
		exp := in.ExpiresAt.UTC()
		fields["expiresAt"] = exp
	}

	_, err = s.client.Collection(CollectionTokens).Doc(tokenDocID(uid, sourceID)).Set(ctx, fields)
	if err != nil {
		return nil, err
	}
	return &StoredConnection{
		UID:            uid,
		SourceID:       sourceID,
		State:          StateConnected,
		ConsentVersion: in.ConsentVersion,
		MemberLabel:    in.MemberLabel,
		ExpiresAt:      in.ExpiresAt,
		UpdatedAt:      now,
		Tokens: &TokenPayload{
			AccessToken:  in.AccessToken,
			RefreshToken: in.RefreshToken,
			IDToken:      in.IDToken,
		},
	}, nil
}

type firestoreTokenDoc struct {
	UID            string     `firestore:"uid"`
	SourceID       string     `firestore:"sourceId"`
	State          string     `firestore:"state"`
	ConsentVersion string     `firestore:"consentVersion"`
	MemberLabel    string     `firestore:"memberLabel"`
	ExpiresAt      *time.Time `firestore:"expiresAt"`
	UpdatedAt      time.Time  `firestore:"updatedAt"`
	Nonce          []byte     `firestore:"nonce"`
	Ciphertext     []byte     `firestore:"ciphertext"`
}

func (s *FirestoreTokenStore) Get(ctx context.Context, uid, sourceID string, decrypt bool) (*StoredConnection, bool, error) {
	snap, err := s.client.Collection(CollectionTokens).Doc(tokenDocID(uid, sourceID)).Get(ctx)
	if err != nil {
		if status.Code(err) == codes.NotFound {
			return nil, false, nil
		}
		return nil, false, err
	}
	var doc firestoreTokenDoc
	if err := snap.DataTo(&doc); err != nil {
		return nil, false, err
	}
	conn := &StoredConnection{
		UID:            doc.UID,
		SourceID:       doc.SourceID,
		State:          doc.State,
		ConsentVersion: doc.ConsentVersion,
		MemberLabel:    doc.MemberLabel,
		ExpiresAt:      doc.ExpiresAt,
		UpdatedAt:      doc.UpdatedAt,
	}
	if decrypt {
		plain, err := s.cipher.Decrypt(doc.Nonce, doc.Ciphertext, crypto.AAD(uid, sourceID))
		if err != nil {
			return nil, false, err
		}
		var tp TokenPayload
		if err := json.Unmarshal(plain, &tp); err != nil {
			return nil, false, fmt.Errorf("unmarshal decrypted tokens: %w", err)
		}
		conn.Tokens = &tp
	}
	return conn, true, nil
}

func (s *FirestoreTokenStore) ListMetadata(ctx context.Context, uid string) ([]*StoredConnection, error) {
	docs, err := s.client.Collection(CollectionTokens).
		Where("uid", "==", uid).
		Limit(50).
		Documents(ctx).
		GetAll()
	if err != nil {
		return nil, err
	}
	res := make([]*StoredConnection, 0, len(docs))
	for _, d := range docs {
		var doc firestoreTokenDoc
		if err := d.DataTo(&doc); err != nil {
			return nil, err
		}
		res = append(res, &StoredConnection{
			UID:            doc.UID,
			SourceID:       doc.SourceID,
			State:          doc.State,
			ConsentVersion: doc.ConsentVersion,
			MemberLabel:    doc.MemberLabel,
			ExpiresAt:      doc.ExpiresAt,
			UpdatedAt:      doc.UpdatedAt,
		})
	}
	sort.Slice(res, func(i, j int) bool {
		return res[i].SourceID < res[j].SourceID
	})
	return res, nil
}

func (s *FirestoreTokenStore) MarkNeedsReconnect(ctx context.Context, uid, sourceID string) error {
	now := s.now().UTC()
	_, err := s.client.Collection(CollectionTokens).Doc(tokenDocID(uid, sourceID)).Update(ctx, []firestore.Update{
		{Path: "state", Value: StateNeedsReconnect},
		{Path: "updatedAt", Value: now},
	})
	if status.Code(err) == codes.NotFound {
		return nil
	}
	return err
}

func (s *FirestoreTokenStore) Delete(ctx context.Context, uid, sourceID string) error {
	_, err := s.client.Collection(CollectionTokens).Doc(tokenDocID(uid, sourceID)).Delete(ctx)
	if status.Code(err) == codes.NotFound {
		return nil
	}
	return err
}

// MemoryTokenStore is an AES-256-GCM-backed in-memory TokenStore for unit tests
// and local mock execution without Firestore.
type MemoryTokenStore struct {
	mu     sync.RWMutex
	cipher *crypto.TokenCipher
	docs   map[string]memTokenDoc
	now    func() time.Time
}

type memTokenDoc struct {
	uid            string
	sourceID       string
	state          string
	consentVersion string
	memberLabel    string
	expiresAt      *time.Time
	updatedAt      time.Time
	nonce          []byte
	ciphertext     []byte
}

// NewMemoryTokenStore creates an encrypted in-memory TokenStore.
func NewMemoryTokenStore(cipher *crypto.TokenCipher) *MemoryTokenStore {
	return &MemoryTokenStore{
		cipher: cipher,
		docs:   make(map[string]memTokenDoc),
		now:    time.Now,
	}
}

func (m *MemoryTokenStore) Put(_ context.Context, uid, sourceID string, in TokenInput) (*StoredConnection, error) {
	payloadBytes, err := json.Marshal(TokenPayload{
		AccessToken:  in.AccessToken,
		RefreshToken: in.RefreshToken,
		IDToken:      in.IDToken,
	})
	if err != nil {
		return nil, err
	}
	nonce, ct, err := m.cipher.Encrypt(payloadBytes, crypto.AAD(uid, sourceID))
	if err != nil {
		return nil, err
	}
	now := m.now().UTC()
	var expCopy *time.Time
	if in.ExpiresAt != nil {
		t := in.ExpiresAt.UTC()
		expCopy = &t
	}

	m.mu.Lock()
	m.docs[tokenDocID(uid, sourceID)] = memTokenDoc{
		uid:            uid,
		sourceID:       sourceID,
		state:          StateConnected,
		consentVersion: in.ConsentVersion,
		memberLabel:    in.MemberLabel,
		expiresAt:      expCopy,
		updatedAt:      now,
		nonce:          nonce,
		ciphertext:     ct,
	}
	m.mu.Unlock()

	return &StoredConnection{
		UID:            uid,
		SourceID:       sourceID,
		State:          StateConnected,
		ConsentVersion: in.ConsentVersion,
		MemberLabel:    in.MemberLabel,
		ExpiresAt:      expCopy,
		UpdatedAt:      now,
		Tokens: &TokenPayload{
			AccessToken:  in.AccessToken,
			RefreshToken: in.RefreshToken,
			IDToken:      in.IDToken,
		},
	}, nil
}

func (m *MemoryTokenStore) Get(_ context.Context, uid, sourceID string, decrypt bool) (*StoredConnection, bool, error) {
	m.mu.RLock()
	doc, ok := m.docs[tokenDocID(uid, sourceID)]
	m.mu.RUnlock()
	if !ok {
		return nil, false, nil
	}
	conn := &StoredConnection{
		UID:            doc.uid,
		SourceID:       doc.sourceID,
		State:          doc.state,
		ConsentVersion: doc.consentVersion,
		MemberLabel:    doc.memberLabel,
		ExpiresAt:      doc.expiresAt,
		UpdatedAt:      doc.updatedAt,
	}
	if decrypt {
		plain, err := m.cipher.Decrypt(doc.nonce, doc.ciphertext, crypto.AAD(uid, sourceID))
		if err != nil {
			return nil, false, err
		}
		var tp TokenPayload
		if err := json.Unmarshal(plain, &tp); err != nil {
			return nil, false, err
		}
		conn.Tokens = &tp
	}
	return conn, true, nil
}

func (m *MemoryTokenStore) ListMetadata(_ context.Context, uid string) ([]*StoredConnection, error) {
	m.mu.RLock()
	var res []*StoredConnection
	for _, doc := range m.docs {
		if doc.uid != uid {
			continue
		}
		res = append(res, &StoredConnection{
			UID:            doc.uid,
			SourceID:       doc.sourceID,
			State:          doc.state,
			ConsentVersion: doc.consentVersion,
			MemberLabel:    doc.memberLabel,
			ExpiresAt:      doc.expiresAt,
			UpdatedAt:      doc.updatedAt,
		})
	}
	m.mu.RUnlock()
	sort.Slice(res, func(i, j int) bool {
		return res[i].SourceID < res[j].SourceID
	})
	return res, nil
}

func (m *MemoryTokenStore) MarkNeedsReconnect(_ context.Context, uid, sourceID string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	key := tokenDocID(uid, sourceID)
	doc, ok := m.docs[key]
	if !ok {
		return nil
	}
	doc.state = StateNeedsReconnect
	doc.updatedAt = m.now().UTC()
	m.docs[key] = doc
	return nil
}

func (m *MemoryTokenStore) Delete(_ context.Context, uid, sourceID string) error {
	m.mu.Lock()
	delete(m.docs, tokenDocID(uid, sourceID))
	m.mu.Unlock()
	return nil
}
