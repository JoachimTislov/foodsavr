# Integrations

The authoritative service/integration surface is [registries/services.yaml](registries/services.yaml), anchor-checked in CI by `scripts/ci/check_shape_sync.dart`.

Research catalog of candidate integrations (non-authoritative, one file per service): [doc/integrations/](../../doc/integrations/README.md).

## Source adapters

Purchase sources implement `SourceAdapter` (`lib/features/third_party_integration/interfaces/source_adapter.dart`): id, display name, logo, capabilities (purchase history, product catalog, offers, loyalty code, product enrichment), the connection state the list shows, whether its sign-in runs in the shared OAuth WebView (`usesWebView`; the list otherwise calls `connect` directly), `connect`, `cancelConnect`, `disconnect`, and `listTransactions(since:)` returning raw transactions with stable external ids. Failures are `SourceException`s of kind `notConnected`, `unauthorized`, `rateLimited`, `schemaChanged` or `unavailable`. `IIntegrationBffClient` (`integration_bff_client.dart`) maps an unconfigured BFF or HTTP 404 to `notConnected`, 401 to `unauthorized`, 429 to `rateLimited`, timeouts, network errors and other non-2xx responses to `unavailable`, and bodies of the wrong shape to `schemaChanged`. An account switch during a request throws `StoreAccountChanged`, so the whole result is discarded.

`SourceAdapterRegistry` (`services/source_adapter_registry.dart`) holds every adapter registered in DI as a named `SourceAdapter` (`@named @LazySingleton(as: SourceAdapter)`), ordered by display name; `RegisterModule.sourceAdapters` builds it from `getIt.getAll<SourceAdapter>()`. A new source is that one registered class: the registry, the import, the connection list and the `Provider` enum stay unchanged. The connection list, the connection state and the sign-in route (`/settings/web-view?source=<id>`; the older `provider` parameter is still read) key a source by its adapter id. The import reads every source with purchase history, skipping those not connected and importing each transaction once per run. `Provider` remains only inside the OAuth adapters (`OAuthSourceAdapter`), whose stored grants and OAuth configuration are keyed by it.

## Chain-agnostic BFF client boundary

`IntegrationBffClient` (`lib/features/third_party_integration/clients/integration_bff_client.dart`, behind `IIntegrationBffClient`) is the optional client boundary to a store-integration BFF configured via `INTEGRATION_BFF_URL` (`Config.integrationBffUrl` or `.env`). When unconfigured, `isConfigured` is `false` and BFF-backed actions degrade cleanly without affecting local-only features. Authenticated requests attach a Firebase ID token (`Authorization: Bearer <token>`) lazily at request time without touching `FirebaseAuth.instance` during DI construction.

Pure-Dart contracts in `lib/contracts/` (`LoyaltyCodeProvider` / `LoyaltyCodePayload` in `loyalty_code.dart`, `ProductEnrichmentProvider` / `ProductEnrichmentHint` in `product_enrichment.dart`, `CapabilitiesSnapshot` / `StoreCapabilities` / `CapabilityState` in `integration_capabilities.dart`, and `CapabilityCircuitBreaker` in `capability_circuit_breaker.dart`) decouple loyalty code rendering, GTIN enrichment, and runtime store/capability availability from any store protocol. `BffLoyaltyCodeProvider` (`services/bff_loyalty_code_provider.dart`) adapts `IIntegrationBffClient.fetchLoyaltyCode` per `sourceId`, while `IntegrationBffClient` implements `ProductEnrichmentProvider` directly and degrades enrichment failures silently to `null`.

### Capabilities, auto-quarantine, and Remote Config precedence

`IIntegrationBffClient.fetchCapabilities()` calls `GET /v1/integrations/capabilities` and returns a sanitized `CapabilitiesSnapshot` keyed by `sourceId` (and returns an empty snapshot when unconfigured). Each store holds a store-level `CapabilityState` and per-capability states for `receipts`, `loyaltyStatic`, `loyaltyRotatingQr`, and `productEnrichment`.

`CapabilityCircuitBreaker` defines the thresholded auto-quarantine rules:

- **Single probe failure tolerance:** One `transientFailure` degrades the capability (`probeFailure`) without quarantining; `failureThreshold` (default `3`, at least `2`) consecutive failures transition to `quarantined` (`transientOutage`) with `retryAfter`.
- **Canary auth isolation:** A `canaryUnauthorized` (`401`) sets `operatorAlertActive: true` (`canaryAuthExpired`) for operator alerting without quarantining user-facing access.
- **Per-capability granularity:** Quarantining one capability (such as `loyaltyRotatingQr`) leaves sibling capabilities (such as `loyaltyStatic` and `receipts`) `enabled`.
- **Breaking drift vs. transient recovery:** `schemaChanged` quarantines immediately and sustained `403` `authDrift` quarantines at `authDriftThreshold` (default `2`), both setting `operatorAlertActive: true` and remaining quarantined across passing probes until cleared by an operator. `transientOutage` auto-recovers after `recoveryThreshold` (default `2`) consecutive `success` probes.
- **Manual override precedence:** `manualOverride` takes precedence over automated probes and store-wide `manualOverride` (`disabled` or `quarantined`) overrides per-capability states.

`IntegrationAvailabilityEvaluator` (`lib/features/third_party_integration/services/integration_availability_evaluator.dart`, wired into `OAuthController`) evaluates the effective client decision using strict precedence:

1. Client Remote Config module kill switch (`module_loyalty_cards` on `loyaltyCards` in `specs/registries/feature-modules.yaml`, or `module_store_purchase_sync` on `storePurchaseSync`) overrides everything to `disabled`.
2. BFF manual admin override (`manualOverride`) overrides automated probe state.
3. Automated per-capability / per-store circuit-breaker state (`quarantined` or `degraded`).
4. Enabled default when no restriction applies.

When a capability is `quarantined` or `disabled` while the top-level Remote Config module remains enabled, unconnected users cannot start new connections (`canStartNewConnection: false`, `showTemporarilyUnavailable: true`), and already-connected users see **Temporarily unavailable**, pause automatic retries (`pauseAutoRetries: true`), keep **Disconnect** enabled (`canDisconnect: true`), and keep cached offline static EAN-13 loyalty barcodes usable (`canUseCachedStaticBarcode: true`).

**Public/private boundary:** Because this repository is public, client code, specs, config, and tests MUST remain strictly chain-agnostic. Reverse-engineered store endpoints, private store headers, and store OAuth client IDs are never committed here and stay behind private server-side BFF configuration or environment injection.

## Credential storage modes, proxy consent, and mobile handoff

`CredentialStoragePreferences` (`lib/features/third_party_integration/services/credential_storage_preferences.dart`) persists each signed-in account's `CredentialStorageMode` (`deviceOnly` by default, or `serverBff`) and `ProxyConsentRecord` (`version`, `acceptedAt`, `bffHost`) in `LocalKeyValueStore` under `owner:{uid}:integration_credentials` so preferences are isolated per account and erased by `AccountErasureRunner`.

- **Device-only mode (default on mobile):** Store OAuth tokens stay strictly in the device's `SecureStorage` (Keychain/Keystore) and are never sent to the BFF.
- **Server-synced mode (opt-in on mobile when BFF is configured):** Switching to `serverBff` or connecting in `serverBff` mode requires explicit acceptance of `ProxyConsentSheet` (`currentProxyConsentVersion` matching the configured `bffHost`). On connect or upgrade, `OAuthController` hands tokens off to `IIntegrationBffClient.handoffTokens` over TLS and clears the local device grant via `StoreCredentials.clearLocalGrant` without calling the store's revocation URL (so the handed-off refresh token remains valid).
- **Switching back & disconnect:** Switching `serverBff` -> `deviceOnly` immediately purges server-side tokens via `IIntegrationBffClient.disconnect`. Disconnecting a server-backed connection from mobile or Web/PWA purges server tokens and notifies `onSourceDisconnected`.
- **Web/PWA and desktop web:** Never opens native WebViews (`/settings/web-view` refuses WebView creation on web) and never stores store refresh tokens in browser storage. Connect, reconnect, status, loyalty codes, and purchase history go through the BFF. When the BFF is configured, the connection list renders live BFF lifecycle states (`connectedServer`, `needsReconnect`, `disconnected`, `unavailable`) and allows server disconnect.
- **Android and iOS:** Tokens stay in the device secret store unless the user opts into cross-platform sync through the BFF.
- **Intake Import and Functionality:** Dashboard Import opens the Intake Import view (`/import`). That view lists receipt scan, barcode, shopping-list paste, catalog pick, and every available grocery store with connect or status. When at least one connected store can deliver purchase history, Import also offers **Sync purchases**, which writes accepted lines through `ProductService` and queues withheld lines on the loyalty review. Settings Functionality edits the same per-store connection. There is no separate hide flag and no Integrations settings section. `/settings/integrations` redirects to Functionality.
- **Unified Checkout Loyalty Cards (`/cards`):** `LoyaltyCardsView` (`lib/views/loyalty_cards_view.dart`) and `LoyaltyCardsController` (`lib/features/loyalty_cards/loyalty_cards_controller.dart`) present connected-store codes: cached BFF static barcodes and rotating QR codes (`IIntegrationBffClient.fetchLoyaltyCode`). Manual loyalty barcodes are unsupported. Loading cards for an owner erases leftover `manualStatic` records from that owner's device storage. The dashboard Loyalty Cards link appears only on compact layouts and only when at least one store is connected. Import also opens `/cards`. Pure-Dart ISO/IEC 15420 EAN-13 (`ean13_encoder.dart`) and ISO/IEC 18004 Version 1–10 Level M QR (`qr_encoder.dart`) render pure black on pure white regardless of app theme while `ScreenWakeLock` (`lib/services/screen_wake_lock.dart`, Android `com.foodsavr.app/checkout_screen`, Web `navigator.wakeLock`) keeps the screen awake. Expiring codes track live TTL, auto-refresh ahead of expiry, respect `IntegrationAvailabilityEvaluator` quarantine/disabled states (pausing auto-retries while preserving cached offline static barcodes), surface optional wallet pass links, and expose a PWA manifest shortcut (`./cards`).
- **Native Mobile Home-Screen Widgets (`HomeWidgetSyncService`):** On Android and iOS only (`HomeWidgetPlatformBridge` via one-way conditional export in `lib/features/loyalty_cards/services/home_widget_bridge.dart`, leaving Web/PWA and Desktop unaffected), `HomeWidgetSyncService` (`lib/features/loyalty_cards/services/home_widget_sync_service.dart`) syncs sanitized `HomeWidgetPayload` metadata and validated offline static EAN-13 digits (never OAuth tokens or rotating QR values) over `com.foodsavr.app/loyalty_widget`, updates immediately on card switch/edit/disconnect, and clears widget storage on sign-out or account erasure. Android provides an offline `LoyaltyCardWidgetProvider` (`AppWidgetProvider`) with `Ean13BitmapRenderer` and `foodsavr://cards` deep-link routing (`resolveLoyaltyCardsDeepLink`); iOS follows the shared App Group (`group.com.foodsavr.app`) contract in [ios-widgetkit-bridge.md](ios-widgetkit-bridge.md).

## Built (absorbed from code @ 103a70f)

- **Rema** — `RemaAdapter` over the chain-agnostic `IIntegrationBffClient` (`/v1/integrations/rema/...`) with `purchaseHistory` and `loyaltyCode` capabilities, cursor pagination, capability gating, and session-change guarding. Chain-specific endpoints and subscription keys stay in the private BFF.
- **Trumf** — `TrumfAdapter` over the chain-agnostic `IIntegrationBffClient` (`/v1/integrations/trumf/...`) with cursor pagination, idempotent deduplication across Trumf banner chains, capability gating, session-change guarding, and optional `ProductEnrichmentFallbackService` shelf-life/storage-temperature fallback queried strictly after open food databases and local hints.
- **Coop** — `CoopAdapter` over the chain-agnostic `IIntegrationBffClient` (`/v1/integrations/coop/...`) with the same purchase-history and loyalty-code capabilities as Trumf. Chain-specific hosts stay in the private BFF (#194).
- **Import pipeline & enrichment** — `ImportService` (`lib/features/third_party_integration/services/import_service.dart`) pipeline and enrichment integration (`(sourceId, chain, externalId)` multi-banner deduplication and `ProductEnrichmentFallbackService` hints) is built, registered in the production container, and called from **Sync purchases** on the Intake Import view. Start, resume, and background orchestration stay on `#332`.
- **Receipts** — `receipt_recognition` ingestion service (#184). Native apps scan the live camera with ML Kit. Browsers read a photo on the device with a pinned tesseract.js loaded from jsDelivr (`web/receipt_ocr.js`), feed the same parser, and have the user check the items before adding them.
- **Barcodes** — ML Kit scanning with Open Food Facts enrichment.
- **Expiry** — OCR scanning service.

## Stubbed / researched (code status)

- **Storebox** — researched only, no adapter.
- **Tradesolution EPD** — researched only, no adapter ([catalog entry](../../doc/integrations/no/product-data/tradesolution-epd.md)).

## Spec-ahead

- Background/scheduled automatic receipt sync orchestration (start, resume, throttled background) tracked on `#332`.
- All clients normalized through `core` into LineItem (#192).
- Order systems (e.g. Pizzabakeren) as an input class per the project vision.
- Recipes and free text as input classes.
