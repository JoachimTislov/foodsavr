# Integrations

The authoritative service/integration surface is [registries/services.yaml](registries/services.yaml), anchor-checked in CI by `scripts/ci/check_shape_sync.dart`.

Research catalog of candidate integrations (non-authoritative, one file per service): [doc/integrations/](../../doc/integrations/README.md).

## Built (absorbed from code @ 103a70f)

- **Rema** — implemented client: `lib/features/third_party_integration/clients/rema_client.dart` over `base_client.dart`.
- **Receipts** — `receipt_recognition` ingestion service (#184). Native apps scan the live camera with ML Kit. Browsers read a photo on the device with a pinned tesseract.js loaded from jsDelivr (`web/receipt_ocr.js`), feed the same parser, and have the user check the items before adding them.
- **Barcodes** — ML Kit scanning with Open Food Facts enrichment.
- **Expiry** — OCR scanning service.

## Stubbed / researched (code status)

- **Coop** — stubbed client returning empty lists (`coop_client.dart`); replacement tracked in #194.
- **Trumf / Storebox** — researched only, no clients.

## Spec-ahead

- All clients normalized through `foodsavr_core` into LineItem (#192).
- Order systems (e.g. Pizzabakeren) as an input class per the project vision.
- Recipes and free text as input classes.
