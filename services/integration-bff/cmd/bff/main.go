package main

import (
	"context"
	"errors"
	"flag"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"cloud.google.com/go/firestore"
	secretmanager "cloud.google.com/go/secretmanager/apiv1"

	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/auth"
	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/cache"
	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/config"
	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/crypto"
	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/providers"
	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/ratelimit"
	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/server"
	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/store"
)

func main() {
	mode := flag.String("mode", "serve", "execution mode: serve or maintenance")
	flag.Parse()

	logger := slog.New(slog.NewJSONHandler(os.Stdout, &slog.HandlerOptions{
		Level: slog.LevelInfo,
	}))

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	if *mode == "maintenance" {
		if err := runMaintenance(ctx, logger); err != nil {
			logger.Error("maintenance job failed", slog.String("error", err.Error()))
			os.Exit(1)
		}
		return
	}

	if err := runServer(ctx, logger); err != nil {
		logger.Error("bff server failed", slog.String("error", err.Error()))
		os.Exit(1)
	}
}

func runServer(ctx context.Context, logger *slog.Logger) error {
	cfg, err := config.LoadFromEnv()
	if err != nil {
		return err
	}

	cipher, err := crypto.NewTokenCipher(cfg.TokenEncryptionKey)
	if err != nil {
		return err
	}

	var fsClient *firestore.Client
	if cfg.GCPProjectID != "" {
		fsClient, err = firestore.NewClient(ctx, cfg.GCPProjectID)
		if err != nil {
			return err
		}
		defer fsClient.Close()
	}

	var secretLoader providers.SecretLoader
	if cfg.IntegrationProvidersSecret != "" {
		smClient, smErr := secretmanager.NewClient(ctx)
		if smErr != nil {
			return smErr
		}
		defer smClient.Close()
		secretLoader = providers.NewGCPSecretLoader(smClient)
	}

	registry, err := providers.NewRegistry(cfg, secretLoader)
	if err != nil {
		return err
	}

	var (
		tokenStore  store.TokenStore
		uidLimiter  ratelimit.UIDLimiter
		enrichStore cache.EnrichmentStore
		txStore     cache.TxCacheStore
		entLookup   auth.EntitlementLookup
		authVer     auth.IDTokenVerifier
	)

	if fsClient != nil {
		tokenStore = store.NewFirestoreTokenStore(fsClient, cipher)
		uidLimiter = ratelimit.NewFirestoreUIDLimiter(fsClient)
		enrichStore = cache.NewFirestoreEnrichmentStore(fsClient)
		txStore = cache.NewFirestoreTxCacheStore(fsClient)
		entLookup = auth.NewFirestoreEntitlementLookup(fsClient)
	} else {
		tokenStore = store.NewMemoryTokenStore(cipher)
		uidLimiter = ratelimit.NewMemoryUIDLimiter()
	}

	if cfg.GCPProjectID != "" {
		authVer, err = auth.NewFirebaseAuthVerifier(ctx, cfg.GCPProjectID)
		if err != nil {
			return err
		}
	}

	appCheck := auth.NewAppCheckVerifier(cfg.GCPProjectID, cfg.GCPProjectNumber, nil)
	entChecker := auth.NewEntitlementChecker(cfg.AppEnv == config.EnvTest, cfg.QAEntitlementUIDs, entLookup)
	ssrfClient := providers.NewSSRFClient(cfg.AppEnv == config.EnvProduction, false)
	provClient := providers.NewClient(ssrfClient)

	srv := server.New(cfg, server.Dependencies{
		AuthVerifier:    authVer,
		AppCheck:        appCheck,
		Entitlement:     entChecker,
		IPLimiter:       ratelimit.NewIPLimiter(),
		UIDLimiter:      uidLimiter,
		TokenStore:      tokenStore,
		Registry:        registry,
		ProviderClient:  provClient,
		EnrichmentCache: cache.NewMultiTierEnrichmentCache(4096, enrichStore),
		TxCache:         cache.NewTransactionCache(2048, txStore),
		Logger:          logger,
	})

	httpServer := &http.Server{
		Addr:              ":" + cfg.Port,
		Handler:           srv,
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       10 * time.Second,
		WriteTimeout:      25 * time.Second,
		IdleTimeout:       60 * time.Second,
	}

	errCh := make(chan error, 1)
	go func() {
		logger.Info("integration bff starting",
			slog.String("env", cfg.AppEnv),
			slog.String("port", cfg.Port),
			slog.Bool("app_check_enforce", cfg.AppCheckEnforce),
			slog.Bool("allow_mock_providers", cfg.AllowMockProviders),
		)
		if serveErr := httpServer.ListenAndServe(); serveErr != nil && !errors.Is(serveErr, http.ErrServerClosed) {
			errCh <- serveErr
		}
		close(errCh)
	}()

	select {
	case serveErr := <-errCh:
		return serveErr
	case <-ctx.Done():
		logger.Info("integration bff shutting down gracefully")
		shutdownCtx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
		defer cancel()
		return httpServer.Shutdown(shutdownCtx)
	}
}

func runMaintenance(ctx context.Context, logger *slog.Logger) error {
	cfg, err := config.LoadMaintenanceFromEnv()
	if err != nil {
		return err
	}
	fsClient, err := firestore.NewClient(ctx, cfg.GCPProjectID)
	if err != nil {
		return err
	}
	defer fsClient.Close()

	report, err := store.PruneExpiredDocs(ctx, fsClient, cfg.AppEnv, time.Now().UTC())
	if err != nil {
		return err
	}
	logger.Info("maintenance prune completed",
		slog.String("env", cfg.AppEnv),
		slog.Int("total_deleted", report.Total),
		slog.Any("deleted_by_collection", report.Deleted),
	)
	return nil
}
