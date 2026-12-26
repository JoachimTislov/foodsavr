package store

import (
	"context"
	"fmt"
	"time"

	"cloud.google.com/go/firestore"

	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/cache"
	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/config"
	"github.com/JoachimTislov/foodsavr/services/integration-bff/internal/ratelimit"
)

// MaintenanceCollections lists the ephemeral Firestore collections pruned by
// the Cloud Run maintenance job.
var MaintenanceCollections = []string{
	ratelimit.CollectionBlocks,
	ratelimit.CollectionRateLimits,
	cache.CollectionEnrichmentCache,
	cache.CollectionTxCache,
}

// MaintenanceLimits returns bounded batch and per-collection delete caps tuned
// by environment (smaller in test, higher in production).
func MaintenanceLimits(appEnv string) (batchSize, maxPerCollection int) {
	if appEnv == config.EnvProduction {
		return 250, 2000
	}
	return 50, 200
}

// MaintenanceReport summarizes deleted expired document counts per collection.
type MaintenanceReport struct {
	Deleted map[string]int
	Total   int
}

// PruneExpiredDocs deletes expired documents (where `expiresAt < now`) across
// ephemeral BFF collections in bounded batches.
func PruneExpiredDocs(ctx context.Context, client *firestore.Client, appEnv string, now time.Time) (*MaintenanceReport, error) {
	if client == nil {
		return nil, fmt.Errorf("firestore client is required")
	}
	batchSize, maxPerCol := MaintenanceLimits(appEnv)
	cutoff := now.UTC()
	report := &MaintenanceReport{
		Deleted: make(map[string]int, len(MaintenanceCollections)),
	}

	for _, col := range MaintenanceCollections {
		deleted := 0
		for deleted < maxPerCol {
			limit := batchSize
			if remaining := maxPerCol - deleted; remaining < limit {
				limit = remaining
			}
			docs, err := client.Collection(col).
				Where("expiresAt", "<", cutoff).
				OrderBy("expiresAt", firestore.Asc).
				Limit(limit).
				Documents(ctx).
				GetAll()
			if err != nil {
				return report, fmt.Errorf("query expired docs in %s: %w", col, err)
			}
			if len(docs) == 0 {
				break
			}

			bw := client.BulkWriter(ctx)
			jobs := make([]*firestore.BulkWriterJob, 0, len(docs))
			for _, d := range docs {
				job, err := bw.Delete(d.Ref)
				if err != nil {
					bw.End()
					return report, fmt.Errorf("enqueue delete in %s: %w", col, err)
				}
				jobs = append(jobs, job)
			}
			bw.End()
			for _, j := range jobs {
				if _, err := j.Results(); err != nil {
					return report, fmt.Errorf("delete expired doc in %s: %w", col, err)
				}
				deleted++
			}
			if len(docs) < limit {
				break
			}
		}
		report.Deleted[col] = deleted
		report.Total += deleted
	}
	return report, nil
}
