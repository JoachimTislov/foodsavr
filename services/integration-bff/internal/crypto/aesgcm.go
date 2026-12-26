package crypto

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"errors"
	"fmt"
	"io"
)

// TokenCipher encrypts and decrypts user OAuth/session payloads with AES-256-GCM
// bound to an associated-data context (uid + ":" + sourceId).
type TokenCipher struct {
	aead cipher.AEAD
}

// NewTokenCipher constructs an AES-256-GCM cipher from a 32-byte key.
func NewTokenCipher(key []byte) (*TokenCipher, error) {
	if len(key) != 32 {
		return nil, fmt.Errorf("encryption key must be 32 bytes, got %d", len(key))
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, fmt.Errorf("create aes cipher: %w", err)
	}
	aead, err := cipher.NewGCM(block)
	if err != nil {
		return nil, fmt.Errorf("create gcm: %w", err)
	}
	return &TokenCipher{aead: aead}, nil
}

// AAD builds the canonical Additional Authenticated Data binding ciphertext to
// a specific user and integration source.
func AAD(uid, sourceID string) []byte {
	return []byte(uid + ":" + sourceID)
}

// Encrypt seals plaintext using a fresh random 12-byte nonce and the supplied AAD.
func (c *TokenCipher) Encrypt(plaintext, aad []byte) (nonce, ciphertext []byte, err error) {
	if c == nil || c.aead == nil {
		return nil, nil, errors.New("token cipher is not initialized")
	}
	nonce = make([]byte, c.aead.NonceSize())
	if _, err := io.ReadFull(rand.Reader, nonce); err != nil {
		return nil, nil, fmt.Errorf("generate nonce: %w", err)
	}
	ciphertext = c.aead.Seal(nil, nonce, plaintext, aad)
	return nonce, ciphertext, nil
}

// Decrypt authenticates and opens ciphertext using nonce and aad.
func (c *TokenCipher) Decrypt(nonce, ciphertext, aad []byte) ([]byte, error) {
	if c == nil || c.aead == nil {
		return nil, errors.New("token cipher is not initialized")
	}
	if len(nonce) != c.aead.NonceSize() {
		return nil, fmt.Errorf("invalid nonce length: got %d, want %d", len(nonce), c.aead.NonceSize())
	}
	plaintext, err := c.aead.Open(nil, nonce, ciphertext, aad)
	if err != nil {
		return nil, fmt.Errorf("decrypt token payload: %w", err)
	}
	return plaintext, nil
}
