---
id: no-tradesolution-epd
name: Tradesolution MyBrand EPD
scope: no
category: product-data
operator: Tradesolution AS
access: [api-partner]
auth: oauth2
data: [products, nutrition]
item_level: true
cost: partner
user_base: B2B product master data for the Norwegian grocery, convenience (KBS) and foodservice sectors
tos_risk: low
fit: 4
status: researched
last_verified: 2026-11-22
---

# Tradesolution MyBrand EPD

MyBrand EPD (*Elektronisk Produktdatabase*) is the central product master data database for the Norwegian grocery, convenience and foodservice sectors: suppliers and wholesalers exchange quality-assured product data keyed by standard GS1 barcodes (GTINs). For FoodSavr it is the highest-accuracy Norwegian product registry for nutrition, ingredients, allergens and packaging metadata, but it requires a commercial B2B agreement.

## Access

- **api-partner** — MyBrand EPD API v2 (recommended for new integrations), base URL `https://epdapi.tradesolution.no/v2`, OpenAPI 3.0 spec at `https://epdapi.tradesolution.no/v2/swagger/v2/swagger.json`. Resource groups include `Product`, `Gtin`, `Packaging`, `Unit`, `UnitLevel`, `Variant`, `Brand`, `Classification`, `Content`, `Search`, `Export`, `Listing`, `Supplier`, `Receiver` and `Validation`. The legacy v1 API (`https://epdapi.tradesolution.no`, Swagger UI at `/swagger`) is still live but not recommended.
- **auth** — OAuth 2.0 `client_credentials` grant, documented in the public `Tradesolution/Authentication` GitHub repository. Request system-to-system `client_id` / `client_secret` via `post@tradesolution.no` (API credentials) or `epd@tradesolution.no` (EPD support). Token request is `application/x-www-form-urlencoded` with `grant_type=client_credentials` and `scope=https://trades.no/TradesolutionApi/.default`; access tokens expire after 10 hours (`expires_in: 36000`) and go in an `Authorization: Bearer` header.
- Companion Tradesolution APIs under the same OAuth 2.0 scheme: MyBrand MediaStore (`https://mediastore.tradesolution.no`, product images linked to EPD GTINs), VetDuAt API (product declarations, allergen details, medium product images), and Kjederegisteret API (Norwegian retail chain structures).

## Data

Products follow GS1 and the Norwegian grocery EPD Standard 11. **GTIN** identifies each packaging level (consumer unit *F-pak*, retail carton *D-pak*, pallet *Toppakning*); **EPD number (`EPDnr`)** is Tradesolution's internal product identifier; **GLN** identifies the supplier or brand owner. Attributes cover structured ingredient declarations, nutrition tables, allergens, weights and dimensions, deposit (*pant*) metadata and product classifications.

## FoodSavr mapping

GTIN-keyed lookup enriches catalog entries and `LineItem` product matching with QA-verified Norwegian product facts (name, brand, nutrition, allergens, packaging). No purchase data, so no expiry or price hints.

Comparison with other barcode sources:

| Source | Scope | Data richness | Access model |
| :--- | :--- | :--- | :--- |
| **Open Food Facts** (currently built) | Global (crowdsourced) | Moderate; uneven Norwegian coverage | Free, open API v3 |
| **Kassal.app** | Norway grocery retail | High (names, brands, prices, images, allergens) | Free hobby tier; commercial agreement for production |
| **GS1 Norway (Verified by GS1)** | Global authoritative registry | Basic identity (GTIN, brand owner, GPC category) | Paid / partner API |
| **Tradesolution EPD** | Norway grocery master data | Comprehensive QA-verified nutrition, allergens, packaging | B2B contract required |

Next steps if FoodSavr moves toward commercial launch in Norway: contact Tradesolution about licensing EPD API v2 + MediaStore behind a server-side lookup cache; evaluate Kassal.app or VetDuAt as lighter-weight Norwegian enrichment layers first. Open Food Facts stays the default zero-friction barcode enrichment source.

## Risks and constraints

- The B2B contract is the gate; credentials are system-level secrets, so any EPD call must run through a backend proxy (Cloud Functions or the planned Go/MCP server), never from the Flutter client.
- Cost is per agreement (partner), not public.

## Existing work

- Public `Tradesolution/Authentication` GitHub repository documents the OAuth 2.0 scheme. No official Flutter/Dart client found.

## Sources

- https://epdapi.tradesolution.no/v2 — MyBrand EPD API v2 base URL
- https://epdapi.tradesolution.no/v2/swagger/v2/swagger.json — OpenAPI 3.0 spec (v2)
- https://epdapi.tradesolution.no/swagger — v1 Swagger UI (legacy)
- https://github.com/Tradesolution/Authentication — OAuth 2.0 client_credentials documentation
- https://mediastore.tradesolution.no — MyBrand MediaStore (product images by GTIN)
