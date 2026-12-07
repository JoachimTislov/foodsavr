# Ingestion Pipeline

## Built (absorbed from code @ 103a70f)

- Receipt ingestion: `lib/services/receipt_ingestion_service.dart` using Google `receipt_recognition` (#184).
- Barcode scanning: `lib/services/barcode_scanner_service.dart` (ML Kit).
- Expiry scanning: `lib/services/expiry_scanner_service.dart` (OCR).
- Open Food Facts enrichment: `lib/services/product_service.dart`.
- Unified app ingestion pipeline: `lib/services/ingestion_pipeline.dart` (`IngestionPipeline`) routes receipt ingestion (`receipt_ingestion_service.dart`) and Rema/loyalty transaction import (`import_service.dart`) through `packages/foodsavr_core` (normalization → fuzzy matching → shelf-life inference → confidence gate, #192). `barcode_scanner_service.dart` exposes `evaluateBarcode`/`ingestBarcode` through the same pipeline, but the barcode scan route (`lib/views/barcode_scan_view.dart`, `MultiScanController`, `BatchExpiryController`) still looks products up with `ProductService.lookupByBarcode` and does not call it yet.
- Inventory count per line: an explicit source count (loyalty API pieces, OCR unit quantity, scan count) wins, then a count printed before the name (`2 STK TINE HELMELK 1L` → 2); a trailing size (`500g`, `1L`, `12 PK`) describes the item, not the number bought. A label count of 0 is invalid input.

## Spec-ahead (target pipeline)

All input sources route through `foodsavr_core`'s pipeline into LineItem (#191 → #192 → #193):

1. **Normalize** any food input (receipt, loyalty API, order, recipe, barcode, free text) into LineItem.
2. **Fuzzy match** against existing products and Open Food Facts.
3. **Infer shelf-life** where unknown.
4. **Confidence gate** — low-confidence items surface to a confirmation UI (#193); high-confidence items land with zero-to-one user interactions.

## Remaining work

Return contract per source (#192); `pendingItems` and `rejectedItems` hold only items kept out of inventory, and every evaluation stays in `evaluations`:

- Receipt: `ReceiptIngestionService.ingestReceiptDetailed` returns `ReceiptIngestionResult` with `savedProducts`, `failedItems`, `evaluations`, `pendingItems`, and `rejectedItems`. With a catalog only accepted lines are written; without one (today's `receipt_scan_view.dart`) every valid line is written and `pendingItems` is empty.
- Rema/loyalty: `ImportService.importTransactions` returns `ImportIngestionResult` with `products` (written via `saveProduct` when supplied), `evaluations`, `pendingItems`, `rejectedItems`, `failedItems`, and `skippedTransactions`. Replay keys in `seenTransactions` are recorded per saved line, so a retry after a partial failure writes only the unsaved lines; previews without `saveProduct` record nothing.
- Barcode: `BarcodeScannerService.ingestBarcode` returns `BarcodeIngestionResult` with one `evaluated` item plus `product`, `savedProduct`, `alreadyAdded`, `writeFailed`, and `confirmedExpiry`; `evaluateBarcode` returns the `IngestedItem` alone.
- List-only wrappers (`ReceiptIngestionService.ingestReceipt`, `ImportService.getProducts`) return products only, not review results; a confirmation UI uses the detailed entry points.

Remaining: wire the barcode scan route through `BarcodeScannerService.ingestBarcode`, and the confirmation UI that surfaces `pendingItems` and supplies the catalog (#193).
