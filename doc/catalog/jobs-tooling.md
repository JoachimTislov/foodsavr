# Jobs tooling research (#863)

Applicable tooling for `JobIds.products` and `JobIds.discounts`.

Jobs default to **legal free/open data**. Paid aggregators (SerpAPI-class) stay optional and off. Not legal advice.

## Products job — fill `shared_catalog_facts` (NO groceries)

| Tool | Role | GTIN? | Fit now | Notes |
|---|---|---|---|---|
| **Open Food Facts** | Primary bulk GTIN seed | Yes (`code`) | **Required** | Public API + **daily dumps** for near-complete coverage. Filter Norway. ODbL. Prefer dump when the live search API rate-limits. |
| **Open Prices dump** | GTIN + NOK observations | Yes | **Primary free bulk** | HuggingFace `openfoodfacts/open-prices` parquet (ODbL). Extract NOK+NO → `.data/openprices_no_*.json`. |
| **Open Prices API** | Live NOK observations | Yes | Free live (flaky) | `prices.openfoodfacts.org` — free, no key. Use dump when API times out. |
| **SerpAPI** (optional) | Paid shopping lookup | Weak | Off by default | Not free. Keep only as optional ToS-licensed aggregator. |
| **Matvaretabellen** | Nutrition/category reference | **No EAN** | Reference only | Never invent barcodes or prices. |
| **Fixture** | Offline CI seed | Synthetic | CI | Not live catalog truth. |

**Practical products stack:** Open Prices (live NO/NOK) + OFF live/dump → fixture for CI. No paid key required.

## Discounts job — seed from product SQL rows, period, on behalf of user

| Tool | Role | Fit now | Notes |
|---|---|---|---|
| **Open Prices dump** | Discounted NOK/NO by EAN | **Primary free bulk** | From parquet extract; seed-match into `discount_facts`. |
| **Open Prices API** | Live prices / discounts by EAN | Free live (flaky) | Same schema; prefer dump when API is down. |
| **SerpAPI** (optional) | Paid shopping offers | Off by default | Not free. |
| **Fixture** | Offline period/seed validation | CI | Not live market truth. |

**Practical discounts stack:** seed GTINs from `shared_catalog_facts` → Open Prices per seed (period-gated, `--owner=`) → fixture offline.

## What not to do

- Reverse-engineered Rema Æ, Coop, or Trumf loyalty APIs.
- A scrapeable live national price matrix (Konkurransetilsynet).
- Invented GTINs or prices.
- DuckDuckGo `/html` scraping (robots.txt Disallow) or other robots-disallowed crawls.
- Treating paid SerpAPI-class vendors as required for the prototype.

## Recommended wiring order

1. Products: Open Prices NOK/NO live + OFF live/dump.
2. Discounts: Open Prices by seed GTIN (already the default live source).
3. Optional later: paid aggregators behind the same interfaces when a key exists.
