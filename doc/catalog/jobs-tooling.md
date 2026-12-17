# Jobs tooling research (#863)

Applicable tooling for `JobIds.products` and `JobIds.discounts`.

Jobs use **legal free/open data** or a **ToS-licensed aggregator**. The working set is Open Food Facts dumps, SerpAPI-class shopping results, and local fixtures. Research snapshot uses public Open Food Facts and SerpAPI docs (2026-12). Not legal advice.

## Products job — fill `shared_catalog_facts` (NO groceries)

| Tool | Role | GTIN? | Fit now | Notes |
|---|---|---|---|---|
| **Open Food Facts** | Primary bulk GTIN seed | Yes (`code`) | **Required** | Public API + **daily dumps** (CSV/JSONL/Parquet) for near-complete coverage. Filter `countries=norway`. Rate limits ~10 search/min — prefer the dump for “virtually every”. ODbL. Already in FoodSavr (`openfoodfacts` Dart). |
| **OFF Search-a-licious** | Structured search | Yes | Follow-up | Replacing legacy `/cgi/search.pl`. Same ODbL corpus. |
| **SerpAPI** `google_shopping` `gl=no` | Lookup when a GTIN is already present | **Weak** | **Useful** | ToS-licensed aggregator. Norway supported. Returns title, merchant, price, `product_id`. **EAN extraction from Google Product is not planned** (SerpAPI roadmap closed). Query by a known EAN, or skip rows that do not already carry a barcode. Do not invent GTINs. |
| **DataForSEO** Merchant Google Products | SerpAPI-class alternative | Weak | Optional, not required | Async tasks; Norway locations list. Same Shopping SERP limits on barcodes. Use only under that vendor’s terms. |
| **Bright Data SERP** | SerpAPI-class alternative | Weak | Optional, not required | `udm=28` shopping + `gl=no`. Same barcode limits. Not a required source. |
| **Matvaretabellen** | Nutrition/category reference | **No EAN** | Reference only | Never invent barcodes or prices. |
| **Fixture** | Offline CI seed | Synthetic | CI | Not live catalog truth. |

**Practical products stack:** OFF dump (live OFF search for increments) → SerpAPI only when the payload already carries a GTIN → fixture for CI.

## Discounts job — seed from product SQL rows, period, on behalf of user

| Tool | Role | Fit now | Notes |
|---|---|---|---|
| **SerpAPI** `google_shopping` | Offer/price observations for a seed name, brand, or EAN | **Primary live source** | Query `q=<name> <brand> tilbud` or `q=<EAN>` with `gl=no`, `on_sale` when useful. Store as user-scoped `discount_facts` with provenance and period. Not a public SKU portal. |
| **SerpAPI** `google_product` | Store list for a `product_id` | Follow-up | After a shopping hit. Still no reliable EAN scrape. |
| **DataForSEO / Bright Data** | Same Shopping SERP class | Optional, not required | Drop-in behind `DiscountSource` only with a ToS-licensed key. |
| **Fixture** | Offline period/seed validation | CI | Not live market truth. |

**Practical discounts stack:** seed GTINs from `shared_catalog_facts` → SerpAPI shopping per seed (period-gated, `--owner=`) → fixture for offline checks.

## What not to do

- Reverse-engineered Rema Æ, Coop, or Trumf loyalty APIs.
- A scrapeable live national price matrix (Konkurransetilsynet — see Norway pricing notes).
- Invented GTINs or prices: Matvaretabellen names, SerpAPI titles without barcodes, or fixture rows presented as live market data.
- Chain-site scrapes, logged-in browser bots, and partner-only flyer APIs as job sources.
- Paid commercial barcode databases or grocery price APIs as required sources. Optional SerpAPI-class vendors stay optional.
- Treating a missing barcode as permission to mint one.

## Recommended wiring order

1. Products: OFF **dump** ingest into `shared_catalog_facts` (bulk), live OFF for deltas.
2. Products: SerpAPI adapter for EAN-keyed lookup only (already scaffolded).
3. Discounts: SerpAPI shopping seeded from SQL (already scaffolded); require `SERPAPI_API_KEY` for live.
4. Optional: DataForSEO or Bright Data as drop-in ToS-licensed alternatives behind the same interfaces. They are not required to run the jobs.
