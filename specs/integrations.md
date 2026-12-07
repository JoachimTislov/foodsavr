# Integrations

The authoritative service/integration surface is [registries/services.yaml](registries/services.yaml), anchor-checked in CI by `scripts/ci/check_shape_sync.dart`.

Research catalog of candidate integrations (non-authoritative, one file per service): [doc/integrations/](../../doc/integrations/README.md).

## Source adapters

Purchase sources implement `SourceAdapter` (`lib/features/third_party_integration/interfaces/source_adapter.dart`): id, display name, logo, capabilities (purchase history, product catalogue, offers), the connection state the list shows, whether its sign-in runs in the shared OAuth WebView (`usesWebView`; the list otherwise calls `connect` directly), `connect`, `cancelConnect`, `disconnect`, and `listTransactions(since:)` returning raw transactions with stable external ids. Failures are `SourceException`s of kind `notConnected`, `unauthorized`, `rateLimited`, `schemaChanged` or `unavailable`. `base_client.dart` maps a missing grant to `notConnected` (`unauthorized` when the store rejected it earlier), a 401 that survives the token refresh to `unauthorized`, 429 to `rateLimited`, other non-2xx responses and network errors to `unavailable`, and bodies of the wrong shape to `schemaChanged`. An account switch during a request throws `StoreAccountChanged`, so the whole result is discarded.

`SourceAdapterRegistry` (`services/source_adapter_registry.dart`) holds every adapter registered in DI as a named `SourceAdapter` (`@named @LazySingleton(as: SourceAdapter)`), ordered by display name; `RegisterModule.sourceAdapters` builds it from `getIt.getAll<SourceAdapter>()`. A new source is that one registered class: the registry, the import, the connection list and the `Provider` enum stay unchanged. The connection list, the connection state and the sign-in route (`/settings/web-view?source=<id>`; the older `provider` parameter is still read) key a source by its adapter id. The import reads every source with purchase history, skipping those not connected and importing each transaction once per run. `Provider` remains only inside the OAuth adapters (`OAuthSourceAdapter`), whose stored grants and OAuth configuration are keyed by it.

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
