# Integrations

The authoritative service/integration surface is [registries/services.yaml](registries/services.yaml), anchor-checked in CI by `scripts/ci/check_shape_sync.dart`.

Research catalog of candidate integrations (non-authoritative, one file per service): [doc/integrations/](../../doc/integrations/README.md).

## Source adapters

Purchase sources implement `SourceAdapter` (`lib/features/third_party_integration/interfaces/source_adapter.dart`): id, display name, logo, capabilities (purchase history, product catalogue, offers), `connect`, `disconnect`, and `listTransactions(since:)` returning raw transactions with stable external ids. Failures are `SourceException`s of kind `notConnected`, `unauthorized`, `rateLimited`, `schemaChanged` or `unavailable`. `base_client.dart` maps a missing grant to `notConnected` (`unauthorized` when the store rejected it earlier), a 401 that survives the token refresh to `unauthorized`, 429 to `rateLimited`, other non-2xx responses and network errors to `unavailable`, and bodies of the wrong shape to `schemaChanged`. An account switch during a request throws `StoreAccountChanged`, so the whole result is discarded.

`SourceAdapterRegistry` (`services/source_adapter_registry.dart`) holds the adapters, which are injectable singletons; a new source is one adapter class and one parameter of `SourceAdapterRegistry.registered`. The connection list shows the registered sources in registry order, and the import reads every source with purchase history, skipping those not connected and importing each transaction once per run. Each adapter still owns one `Provider` value, because stored grants and the sign-in route are keyed by it.

## Built (absorbed from code @ 103a70f)

- **Rema** — `RemaAdapter` over the implemented client `lib/features/third_party_integration/clients/rema_client.dart` and `base_client.dart`.
- **Receipts** — `receipt_recognition` ingestion service (#184). Native apps scan the live camera with ML Kit. Browsers read a photo on the device with a pinned tesseract.js loaded from jsDelivr (`web/receipt_ocr.js`), feed the same parser, and have the user check the items before adding them.
- **Barcodes** — ML Kit scanning with Open Food Facts enrichment.
- **Expiry** — OCR scanning service.

## Stubbed / researched (code status)

- **Coop** — stub adapter: connectable, but listing purchases reports `unavailable`; the client (`coop_client.dart`) is tracked in #194.
- **Trumf** — stub adapter like Coop; researched only, no client.
- **Storebox** — researched only, no adapter.

## Spec-ahead

- All clients normalized through `foodsavr_core` into LineItem (#192).
- Order systems (e.g. Pizzabakeren) as an input class per the project vision.
- Recipes and free text as input classes.
