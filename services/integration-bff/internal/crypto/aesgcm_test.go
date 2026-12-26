package crypto

import (
	"bytes"
	"testing"
)

func testKey() []byte {
	k := make([]byte, 32)
	for i := range k {
		k[i] = byte(i + 10)
	}
	return k
}

func TestTokenCipherRoundTripAndAADBinding(t *testing.T) {
	c, err := NewTokenCipher(testKey())
	if err != nil {
		t.Fatalf("NewTokenCipher: %v", err)
	}

	aad := AAD("uid-123", "chain-alpha")
	plain := []byte(`{"accessToken":"secret-at","refreshToken":"secret-rt"}`)

	nonce1, ct1, err := c.Encrypt(plain, aad)
	if err != nil {
		t.Fatalf("Encrypt 1: %v", err)
	}
	if len(nonce1) != 12 {
		t.Fatalf("expected 12-byte nonce, got %d", len(nonce1))
	}

	nonce2, ct2, err := c.Encrypt(plain, aad)
	if err != nil {
		t.Fatalf("Encrypt 2: %v", err)
	}
	if bytes.Equal(nonce1, nonce2) {
		t.Fatal("expected distinct random nonces per encryption")
	}
	if bytes.Equal(ct1, ct2) {
		t.Fatal("expected distinct ciphertexts for distinct nonces")
	}

	got, err := c.Decrypt(nonce1, ct1, aad)
	if err != nil {
		t.Fatalf("Decrypt: %v", err)
	}
	if !bytes.Equal(got, plain) {
		t.Fatalf("plaintext mismatch: got %q, want %q", got, plain)
	}

	// Cross-user or cross-source AAD tampering must fail authentication.
	if _, err := c.Decrypt(nonce1, ct1, AAD("uid-999", "chain-alpha")); err == nil {
		t.Fatal("expected decryption failure for mismatched uid AAD")
	}
	if _, err := c.Decrypt(nonce1, ct1, AAD("uid-123", "chain-beta")); err == nil {
		t.Fatal("expected decryption failure for mismatched source AAD")
	}

	// Tampered ciphertext must fail authentication.
	tampered := append([]byte(nil), ct1...)
	tampered[0] ^= 0xff
	if _, err := c.Decrypt(nonce1, tampered, aad); err == nil {
		t.Fatal("expected decryption failure for tampered ciphertext")
	}
}
