# Ingestion Pipeline

## Built (absorbed from code @ 103a70f)

- Receipt ingestion: `lib/services/receipt_ingestion_service.dart` using Google `receipt_recognition` (#184).
- Barcode scanning: `lib/services/barcode_scanner_service.dart` (ML Kit).
- Expiry scanning: `lib/services/expiry_scanner_service.dart` (OCR).
- Open Food Facts enrichment: `lib/services/product_service.dart`.
- Unified app ingestion pipeline: `lib/services/ingestion_pipeline.dart` (`IngestionPipeline`) routes receipt ingestion (`receipt_ingestion_service.dart`), Rema/loyalty transaction import (`import_service.dart`), and barcode scanning (`barcode_scanner_service.dart`) through `packages/foodsavr_core` (normalization → fuzzy matching → shelf-life inference → confidence gate, #192).

## Spec-ahead (target pipeline)

All input sources route through `foodsavr_core`'s pipeline into LineItem (#191 → #192 → #193):

1. **Normalize** any food input (receipt, loyalty API, order, recipe, barcode, free text) into LineItem.
2. **Fuzzy match** against existing products and Open Food Facts.
3. **Infer shelf-life** where unknown.
4. **Confidence gate** — low-confidence items surface to a confirmation UI (#193); high-confidence items land with zero-to-one user interactions.

## Remaining work

Receipt, Rema/loyalty import, and barcode ingestion now route through `IngestionPipeline` (#192) and return `accepted`, `pendingItems`, and `rejectedItems` when a catalog is supplied; the confirmation UI that surfaces `pendingItems` to users and supplies the catalog is tracked in #193.
