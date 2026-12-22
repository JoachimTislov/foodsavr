# iOS WidgetKit Loyalty Card Bridge Specification

Status: **Contract implemented in Flutter; native Xcode `WidgetKit` extension pending `ios/` scaffold** (see `#1044`).

## Purpose

Defines the cross-process contract between the Flutter application (`HomeWidgetSyncService` / `MethodChannelHomeWidgetBridge`) and the iOS `WidgetKit` extension so saved static EAN-13 loyalty cards render offline on the iOS Home Screen and Lock Screen while connected rotating QR cards deep-link directly to `/cards?source=<id>`.

## App Group & Shared Storage Contract

- **App Group Identifier:** `group.com.foodsavr.app` (must be enabled as an Entitlement on both the main `Runner` target and the `WidgetKit` extension target).
- **Shared Suite:** `UserDefaults(suiteName: "group.com.foodsavr.app")`
- **Storage Key:** `loyalty_widget_payload_v1`
- **MethodChannel Name:** `com.foodsavr.app/loyalty_widget`

## MethodChannel Contract (`Runner` AppDelegate)

The Flutter host invokes the following methods on `com.foodsavr.app/loyalty_widget` when running on iOS:

1. `updateWidgetPayload`
   - Arguments (`[String: Any]`):
     - `payloadJson` (`String`): UTF-8 JSON string matching the schema below.
     - `appGroupId` (`String`): `"group.com.foodsavr.app"`.
     - `storageKey` (`String`): `"loyalty_widget_payload_v1"`.
   - Native Behavior:
     - Write `payloadJson` into `UserDefaults(suiteName: appGroupId)?.set(payloadJson, forKey: storageKey)`.
     - Call `WidgetCenter.shared.reloadAllTimelines()`.
2. `clearWidgetPayload`
   - Arguments (`[String: Any]`):
     - `appGroupId` (`String`): `"group.com.foodsavr.app"`.
     - `storageKey` (`String`): `"loyalty_widget_payload_v1"`.
   - Native Behavior:
     - Remove `storageKey` from `UserDefaults(suiteName: appGroupId)` via `removeObject(forKey: storageKey)`.
     - Call `WidgetCenter.shared.reloadAllTimelines()`.

## Payload JSON Schema (`loyalty_widget_payload_v1`)

Matches [`HomeWidgetPayload`](../lib/features/loyalty_cards/models/home_widget_payload.dart) (`schemaVersion == 1`):

```json
{
  "schemaVersion": 1,
  "activeCardId": "manual_1734860000_0",
  "cards": [
    {
      "cardId": "manual_1734860000_0",
      "sourceId": "rema",
      "chainName": "Rema 1000",
      "staticEan13": "4006381333931",
      "isRotatingQr": false,
      "deepLinkUri": "foodsavr://cards?card=manual_1734860000_0",
      "updatedAt": "2026-12-22T10:00:00.000Z"
    },
    {
      "cardId": "bff:coop",
      "sourceId": "coop",
      "chainName": "Coop",
      "isRotatingQr": true,
      "deepLinkUri": "foodsavr://cards?source=coop",
      "updatedAt": "2026-12-22T10:00:00.000Z"
    }
  ],
  "updatedAt": "2026-12-22T10:00:00.000Z"
}
```

### Field Guarantees & Security Rules

- **Never persist secrets or rotating tokens:** `UserDefaults` in the shared App Group MUST NEVER store OAuth access/refresh tokens, Firebase ID tokens, or short-TTL rotating QR payloads.
- **`staticEan13`:** Optional `String`. Present **only** when the card holds a static EAN-13 payload whose 13 ASCII digits pass Modulo-10 checksum validation (`isValidEan13`). Rotating QR cards omit `staticEan13` unless a cached static fallback barcode exists.
- **`deepLinkUri`:** `foodsavr://cards?source=<sourceId>` for BFF-backed chain cards, or `foodsavr://cards?card=<cardId>` for manual cards.

## `WidgetKit` Extension Behavior

1. **TimelineProvider:**
   - Reads `loyalty_widget_payload_v1` from `UserDefaults(suiteName: "group.com.foodsavr.app")` and decodes `HomeWidgetPayload` via `Codable`.
   - Returns a single `.never` reload policy timeline entry (updates are pushed deterministically via `WidgetCenter.shared.reloadAllTimelines()`).
2. **Card Selection (`AppIntent` / `WidgetConfigurationIntent`):**
   - Configurable `AppEntity` / `EntityQuery` populated from `cards` in the shared payload, or an interactive `AppIntent` next-card button (iOS 17+) updating `activeCardId` in `UserDefaults` and returning `.result()` to refresh the timeline immediately.
3. **Offline EAN-13 Rendering:**
   - When `staticEan13` is present and passes Modulo-10 validation, render pure-Swift ISO/IEC 15420 L/G/R bar modules (`11` left quiet modules + `95` bar modules + `7` right quiet modules = `113` modules) using CoreGraphics / SwiftUI `Canvas` with pure black (`#000000`) bars on a pure white (`#FFFFFF`) background regardless of iOS Dark Mode, plus the formatted 13 digits underneath.
4. **Rotating QR Deep-Link & Empty State:**
   - When `staticEan13` is absent (`isRotatingQr == true`), display the chain name and a "Tap to open live QR code" prompt with `widgetURL(URL(string: card.deepLinkUri))`.
   - When no payload exists (signed out, erased, all cards removed, or disconnected with no remaining cards), render an empty prompt ("Add or connect a loyalty card in LettMat") with `widgetURL(URL(string: "foodsavr://cards"))`.
5. **URL Scheme Handling (`Runner` Info.plist):**
   - Register `CFBundleURLSchemes` = `["foodsavr"]` so tapping any widget opens `foodsavr://cards?...`, which `GoRouter` normalizes via `resolveLoyaltyCardsDeepLink` (`lib/routes/loyalty_deep_link.dart`) to `/cards?source=<id>` or `/cards?card=<id>`.

## Clearing Rules

Flutter invokes `clearWidgetPayload` (or `updateWidgetPayload` with remaining cards) immediately on:

- User sign-out (`SignOutFlow.run`)
- Account deletion / erasure (`AccountDataRepository.deleteForUser`)
- Store disconnect (`OAuthController.disconnect` / `HomeWidgetSyncService.onSourceDisconnected`)
- Adding, editing, deleting, or switching cards in `LoyaltyCardsController`
