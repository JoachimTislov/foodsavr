# jobs

One module owns **job configurations**. Domains reference [`JobId`](lib/src/job_id.dart)s.

| Job | Purpose |
|---|---|
| `JobIds.products` | Norway groceries → `shared_catalog_facts` (OFF / Open Prices / fixture) |
| `JobIds.discounts` | Period-gated offers (Open Prices ODbL; SerpAPI optional/off) |

## Quick start

```bash
cd packages/jobs
dart pub get
dart run bin/run_job.dart --list
dart run bin/run_job.dart --job=products --db=.data/jobs.db
dart run bin/run_job.dart --job=discounts --owner=demo-user --db=.data/jobs.db --force
```

Live / free path (no API key):

```bash
# Open Food Facts live search
dart run bin/run_job.dart --job=products --live --limit=120 --sources=openfoodfacts --db=.data/jobs.db

# Open Prices ODbL dump (download prices.parquet → extract to .data/openprices_no_*.json)
dart run bin/run_job.dart --job=products --sources=openprices_dump --limit=500 --db=.data/jobs.db
dart run bin/run_job.dart --job=discounts --owner=demo-user --force --limit=500 \
  --sources=openprices_dump --db=.data/jobs.db
```

SerpAPI is optional/paid and `enabledByDefault: false`. Live Open Prices API is free but often times out from this host — prefer the dump.

Tooling research: [doc/catalog/jobs-tooling.md](../../doc/catalog/jobs-tooling.md).
See [doc/catalog/enrichment-jobs.md](../../doc/catalog/enrichment-jobs.md).
