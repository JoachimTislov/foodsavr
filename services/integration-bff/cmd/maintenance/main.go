package main

import (
	"context"
	"log/slog"
	"os"
	"os/signal"
	"syscall"
	"time"

	"cloud.google.com/go/firestore"

	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/config"
	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/store"
)

func main() {
	logger := slog.New(slog.NewJSONHandler(os.Stdout, &slog.HandlerOptions{
		Level: slog.LevelInfo,
	}))

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	cfg, err := config.LoadMaintenanceFromEnv()
	if err != nil {
		logger.Error("invalid maintenance configuration", slog.String("error", err.Error()))
		os.Exit(1)
	}

	fsClient, err := firestore.NewClient(ctx, cfg.GCPProjectID)
	if err != nil {
		logger.Error("failed to initialize firestore client", slog.String("error", err.Error()))
		os.Exit(1)
	}
	defer fsClient.Close()

	report, err := store.PruneExpiredDocs(ctx, fsClient, cfg.AppEnv, time.Now().UTC())
	if err != nil {
		logger.Error("maintenance prune failed", slog.String("error", err.Error()))
		os.Exit(1)
	}

	logger.Info("maintenance prune completed",
		slog.String("env", cfg.AppEnv),
		slog.Int("total_deleted", report.Total),
		slog.Any("deleted_by_collection", report.Deleted),
	)
}
