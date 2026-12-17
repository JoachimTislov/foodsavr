# Jobs module — Norway groceries + period discounts (#863)

One module owns job configs; domains reference them by **JobId**.

## Jobs

| JobId | Scope | Run mode | Seed |
|---|---|---|---|
| `products` | Norway (`no`), categories start at `grocery` (extensible) | System bulk | OFF / SerpAPI / fixture |
| `discounts` | Same market/categories | `system_on_behalf_of_user` + period | `shared_catalog_facts` rows |

### Products — “virtually every” Norway grocery SKU

1. **Open Food Facts** (`--live`) — primary ODbL GTIN bulk for `countries=norway`.
2. **SerpAPI** (`SERPAPI_API_KEY`, `--live`) — Google Shopping `gl=no` discovery; **only upserts when a GTIN/EAN is present** (never invent barcodes).
3. **Fixture** — offline CI seed.

Extend coverage by adding entries under `scope.categories` in
[`packages/jobs/config/products.yaml`](../../packages/jobs/config/products.yaml)
(e.g. `household`, `pharmacy`) without changing domain code.

### Discounts — per product, period-gated, on behalf of user

1. Seed from existing `shared_catalog_facts` (or `--seed-gtin=`).
2. Require `--owner=<uid>` (system runs for that user).
3. Period default `weekly` (`--period=daily|weekly|biweekly|monthly`); skip until elapsed unless `--force`.
4. Sources: SerpAPI shopping (terms of service) and fixture. Never invent prices. See [jobs-tooling.md](jobs-tooling.md).

Not a public bulk price portal — observations stay user/period scoped (#861).

## CLI

```bash
cd packages/jobs
dart pub get

# list configs
dart run bin/run_job.dart --list

# products: offline fixture, then optional live OFF (+ SerpAPI if key set)
dart run bin/run_job.dart --job=products --db=.data/jobs.db
dart run bin/run_job.dart --job=products --live --limit=100 --db=.data/jobs.db

# discounts: seed from product rows for a user
dart run bin/run_job.dart --job=discounts --owner=demo-user --db=.data/jobs.db --force
dart run bin/run_job.dart --job=discounts --owner=demo-user --live \
  --seed-gtin=7038010009457 --db=.data/jobs.db --force
```

Env for live: `SERPAPI_API_KEY`. Tooling research: [jobs-tooling.md](jobs-tooling.md).

## Domain reference

```dart
import 'package:jobs/jobs.dart';

await trigger.run(
  JobIds.discounts,
  context: JobTriggerContext(kind: JobTriggerKind.system, actorId: ownerId),
  options: JobRunOptions(ownerId: ownerId, period: JobPeriod.weekly, live: true),
);
```

## Legal

Prefer OFF dumps (ODbL) and SerpAPI (terms of service). Honor robots.txt and TDM.
No loyalty reverse-engineering, no invented GTINs or prices, and no auto-publish
into the personal catalog. Sources are legal free/open data or ToS-licensed aggregators.
