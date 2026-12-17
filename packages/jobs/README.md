# jobs

One module owns **job configurations**. Domains reference [`JobId`](lib/src/job_id.dart)s.

| Job | Purpose |
|---|---|
| `JobIds.products` | Norway groceries → `shared_catalog_facts` (OFF / SerpAPI / fixture) |
| `JobIds.discounts` | Period-gated offers for those products, system-on-behalf-of-user |

## Quick start

```bash
cd packages/jobs
dart pub get
dart run bin/run_job.dart --list
dart run bin/run_job.dart --job=products --db=.data/jobs.db
dart run bin/run_job.dart --job=discounts --owner=demo-user --db=.data/jobs.db --force
```

Live network (SerpAPI optional, under its terms of service):

```bash
export SERPAPI_API_KEY=…
dart run bin/run_job.dart --job=products --live --limit=100 --db=.data/jobs.db
dart run bin/run_job.dart --job=discounts --owner="$UID" --live --force --db=.data/jobs.db
```

Tooling research: [doc/catalog/jobs-tooling.md](../../doc/catalog/jobs-tooling.md).
See [doc/catalog/enrichment-jobs.md](../../doc/catalog/enrichment-jobs.md).
