package server

import (
	"context"
	"encoding/json"
	"log/slog"
	"net"
	"net/http"
	"net/netip"
	"strconv"
	"strings"
	"time"

	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/ratelimit"
)

type statusRecorder struct {
	http.ResponseWriter
	status int
}

func (sr *statusRecorder) WriteHeader(code int) {
	sr.status = code
	sr.ResponseWriter.WriteHeader(code)
}

func (sr *statusRecorder) Write(b []byte) (int, error) {
	if sr.status == 0 {
		sr.status = http.StatusOK
	}
	return sr.ResponseWriter.Write(b)
}

// ClientIP extracts the caller IP address from X-Forwarded-For (rightmost valid
// IP appended by Cloud Run's load balancer) with RemoteAddr fallback.
func ClientIP(r *http.Request) string {
	if xff := r.Header.Get("X-Forwarded-For"); xff != "" {
		parts := strings.Split(xff, ",")
		for i := len(parts) - 1; i >= 0; i-- {
			candidate := strings.TrimSpace(parts[i])
			if addr, err := netip.ParseAddr(candidate); err == nil {
				return addr.String()
			}
		}
	}
	host, _, err := net.SplitHostPort(strings.TrimSpace(r.RemoteAddr))
	if err == nil {
		if addr, parseErr := netip.ParseAddr(host); parseErr == nil {
			return addr.String()
		}
		return host
	}
	if addr, parseErr := netip.ParseAddr(strings.TrimSpace(r.RemoteAddr)); parseErr == nil {
		return addr.String()
	}
	return "unknown"
}

func setSecurityHeaders(w http.ResponseWriter) {
	h := w.Header()
	h.Set("X-Content-Type-Options", "nosniff")
	h.Set("X-Frame-Options", "DENY")
	h.Set("Referrer-Policy", "no-referrer")
	h.Set("Content-Security-Policy", "default-src 'none'")
	h.Set("Vary", "Origin, Authorization")
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	data, err := json.Marshal(v)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal_error", "failed to serialize response")
		return
	}
	writeRawJSON(w, status, data)
}

func writeRawJSON(w http.ResponseWriter, status int, data []byte) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_, _ = w.Write(data)
}

func writeError(w http.ResponseWriter, status int, code, message string) {
	if w.Header().Get("Cache-Control") == "" {
		w.Header().Set("Cache-Control", "no-store")
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(map[string]string{
		"code":  code,
		"error": message,
	})
}

func setRetryAfter(w http.ResponseWriter, d time.Duration) {
	secs := int(d.Seconds())
	if secs < 1 {
		secs = 1
	}
	w.Header().Set("Retry-After", strconv.Itoa(secs))
}

func (s *Server) withMiddleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		start := s.now()
		setSecurityHeaders(w)

		rec := &statusRecorder{ResponseWriter: w, status: http.StatusOK}
		defer func() {
			if err := recover(); err != nil {
				s.logger.Error("http handler panic recovered",
					slog.String("method", r.Method),
					slog.String("path", r.URL.Path),
				)
				if rec.status == 0 || rec.status == http.StatusOK {
					writeError(rec, http.StatusInternalServerError, "internal_error", "internal server error")
				}
			}
			s.logger.Info("http_request",
				slog.String("method", r.Method),
				slog.String("path", r.URL.Path),
				slog.Int("status", rec.status),
				slog.Int64("duration_ms", s.now().Sub(start).Milliseconds()),
			)
		}()

		// Strict CORS validation against explicit allowlist (never '*').
		origin := strings.TrimSpace(r.Header.Get("Origin"))
		if origin != "" {
			if _, ok := s.cfg.AllowedOriginSet[origin]; ok {
				rec.Header().Set("Access-Control-Allow-Origin", origin)
				rec.Header().Set("Access-Control-Allow-Methods", "GET, PUT, DELETE, OPTIONS")
				rec.Header().Set("Access-Control-Allow-Headers", "Authorization, Content-Type, X-Firebase-AppCheck, If-None-Match")
				rec.Header().Set("Access-Control-Max-Age", "600")
			} else if r.Method == http.MethodOptions {
				writeError(rec, http.StatusForbidden, "cors_denied", "origin not allowed")
				return
			}
		}

		if r.Method == http.MethodOptions {
			rec.WriteHeader(http.StatusNoContent)
			return
		}

		// Pre-auth per-IP rate limiting (before any Firebase or Firestore call).
		ip := ClientIP(r)
		if r.URL.Path == "/health" && r.Method == http.MethodGet {
			if allowed, retry := s.ipLimiter.CheckHealth(ip); !allowed {
				setRetryAfter(rec, retry)
				writeError(rec, http.StatusTooManyRequests, "rate_limited", "too many health checks")
				return
			}
			next.ServeHTTP(rec, r)
			return
		}

		hasAuth := hasBearerToken(r.Header.Get("Authorization"))
		if allowed, retry := s.ipLimiter.Check(ip, hasAuth); !allowed {
			setRetryAfter(rec, retry)
			writeError(rec, http.StatusTooManyRequests, "rate_limited", "too many requests")
			return
		}

		next.ServeHTTP(rec, r)

		// Record progressive IP strikes on downstream 401/403/429 responses.
		if rec.status == http.StatusUnauthorized || rec.status == http.StatusForbidden || rec.status == http.StatusTooManyRequests {
			s.ipLimiter.RecordStrike(ip)
		}
	})
}

func hasBearerToken(hdr string) bool {
	if !strings.HasPrefix(hdr, "Bearer ") {
		return false
	}
	return len(strings.TrimSpace(strings.TrimPrefix(hdr, "Bearer "))) > 0
}

func (s *Server) recordUIDViolation(ctx context.Context, limiter ratelimit.UIDLimiter, uid string) {
	if uid == "" || limiter == nil {
		return
	}
	_, _ = limiter.RecordStrike(ctx, uid)
}
