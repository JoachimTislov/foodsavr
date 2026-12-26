package providers

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"strings"
	"syscall"
	"time"
)

const (
	upstreamTimeout      = 10 * time.Second
	maxUpstreamBodyBytes = 2 << 20 // 2 MiB
)

// SSRFClient wraps an *http.Client that enforces scheme rules, blocks private,
// loopback, link-local, and cloud-metadata IPs at dial time, disables redirects,
// enforces a 10s timeout, and caps response body reads.
type SSRFClient struct {
	httpClient         *http.Client
	requireHTTPS       bool
	allowLoopbackTests bool
}

// NewSSRFClient constructs an SSRF-safe HTTP client. In production, requireHTTPS
// is true and private/loopback/metadata IPs are strictly blocked.
func NewSSRFClient(requireHTTPS, allowLoopbackForTests bool) *SSRFClient {
	dialer := &net.Dialer{
		Timeout:   5 * time.Second,
		KeepAlive: 30 * time.Second,
		Control: func(network, address string, c syscall.RawConn) error {
			host, _, err := net.SplitHostPort(address)
			if err != nil {
				return err
			}
			addr, err := netip.ParseAddr(host)
			if err != nil {
				return fmt.Errorf("invalid dial IP %q: %w", host, err)
			}
			if isBlockedIP(addr, allowLoopbackForTests) {
				return fmt.Errorf("blocked SSRF target IP %s", addr.String())
			}
			return nil
		},
	}

	transport := &http.Transport{
		DialContext:           dialer.DialContext,
		ForceAttemptHTTP2:     true,
		MaxIdleConns:          20,
		IdleConnTimeout:       60 * time.Second,
		TLSHandshakeTimeout:   5 * time.Second,
		ResponseHeaderTimeout: 10 * time.Second,
	}

	client := &http.Client{
		Timeout:   upstreamTimeout,
		Transport: transport,
		CheckRedirect: func(_ *http.Request, _ []*http.Request) error {
			return http.ErrUseLastResponse
		},
	}

	return &SSRFClient{
		httpClient:         client,
		requireHTTPS:       requireHTTPS,
		allowLoopbackTests: allowLoopbackForTests,
	}
}

// ValidateURL checks scheme and literal-IP rules before issuing a request.
func (c *SSRFClient) ValidateURL(rawURL string) (*url.URL, error) {
	u, err := url.Parse(strings.TrimSpace(rawURL))
	if err != nil || !u.IsAbs() || u.Host == "" {
		return nil, errors.New("invalid upstream URL")
	}
	scheme := strings.ToLower(u.Scheme)
	if c.requireHTTPS && scheme != "https" {
		return nil, fmt.Errorf("upstream URL must use https in production, got %q", u.Scheme)
	}
	if scheme != "https" && scheme != "http" {
		return nil, fmt.Errorf("unsupported upstream URL scheme %q", u.Scheme)
	}
	if u.User != nil {
		return nil, errors.New("upstream URL must not embed userinfo")
	}
	hostname := u.Hostname()
	if strings.EqualFold(hostname, "metadata.google.internal") ||
		strings.HasSuffix(strings.ToLower(hostname), ".internal") {
		return nil, fmt.Errorf("blocked internal hostname %q", hostname)
	}
	if addr, parseErr := netip.ParseAddr(hostname); parseErr == nil {
		if isBlockedIP(addr, c.allowLoopbackTests) {
			return nil, fmt.Errorf("blocked IP literal %q", hostname)
		}
	}
	return u, nil
}

// Do executes req after validating its URL and reads at most maxUpstreamBodyBytes.
func (c *SSRFClient) Do(ctx context.Context, req *http.Request) (int, http.Header, []byte, error) {
	if _, err := c.ValidateURL(req.URL.String()); err != nil {
		return 0, nil, nil, err
	}
	resp, err := c.httpClient.Do(req.WithContext(ctx))
	if err != nil {
		return 0, nil, nil, err
	}
	defer resp.Body.Close()

	body, err := io.ReadAll(io.LimitReader(resp.Body, maxUpstreamBodyBytes+1))
	if err != nil {
		return resp.StatusCode, resp.Header, nil, err
	}
	if len(body) > maxUpstreamBodyBytes {
		return resp.StatusCode, resp.Header, nil, errors.New("upstream response exceeded size limit")
	}
	return resp.StatusCode, resp.Header, body, nil
}

func isBlockedIP(addr netip.Addr, allowLoopback bool) bool {
	addr = addr.Unmap()
	if allowLoopback && addr.IsLoopback() {
		return false
	}
	if addr.IsLoopback() ||
		addr.IsPrivate() ||
		addr.IsLinkLocalUnicast() ||
		addr.IsLinkLocalMulticast() ||
		addr.IsMulticast() ||
		addr.IsUnspecified() {
		return true
	}
	// Block IPv4 CGNAT (100.64.0.0/10) and benchmark ranges just in case.
	if addr.Is4() {
		b := addr.As4()
		if b[0] == 100 && b[1] >= 64 && b[1] <= 127 {
			return true
		}
	}
	return false
}
