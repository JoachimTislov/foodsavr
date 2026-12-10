# ADR 0014: Duplicate-registration prevention across rescans

## Status

Accepted (explicit owner intent on #768, the deferred design task of Epic #766, which satisfies ADR 0002 for this ADR). Answers the three questions of #768 under the constraints of [ADR 0013](0013-bounded-domains-and-contract-isolation.md) D5: `intake` stays stateless, and no raw external payload is persisted anywhere.

## Context

A receipt scanned twice, or a loyalty listing pulled twice, registers the same purchase twice (#768). The two channels fail differently:

- **Camera OCR has no stable identifier.** Two passes over the same paper never produce the same text: one misread character, a dropped line, or a different crop changes everything. A hash of the raw OCR text is exact when the text is exact and useless otherwise — precisely the case duplicate prevention exists for.
- **Loyalty and provider APIs have a stable transaction id.** A re-pull of the same listing returns the same `(sourceId, externalTransactionId)`. Deterministic external operation ids (ADR 0013 D5, #771) already make an *apply* idempotent; the gap is warning the user before a second registration is even reviewed.
- **`intake` stores zero raw external payloads (D5).** Whatever the mechanism, it cannot keep the receipt text to compare against, in `intake` or anywhere else. `intake` also does not depend on `history`, so it cannot read back what was observed.

## Options considered

### (a) Hash of the raw OCR text — rejected

Store a digest of the raw receipt text and compare digests across rescans. Exact and cheap, but a single OCR misread changes the digest completely, so the very case it must catch (a noisy rescan of the same paper) is the case it misses. Keeping a raw-text store to fuzzy-compare instead would violate D5.

### (b) Persisted raw receipt store — rejected

Keep the raw text (or image) of recent registrations in `intake`, or reuse `owners/{ownerId}/history` observed purchases to diff full payloads. This would give near-perfect matching, but it violates D5 twice over: `intake` would persist external content, and matching would depend on data `intake` does not own (`history`, which `intake` must not even import). It also re-creates the exact privacy surface ADR 0013 removed from `rawEvents`.

### (c) Two-tier hybrid over a structured, privacy-safe fingerprint — chosen

Keep the good properties of both stable identifiers and fuzzy content comparison, without keeping any raw text:

1. **Hard deduplication** for loyalty sources on the stable pair `(sourceId, externalTransactionId)`. When candidate and prior share a non-empty pair, the verdict is `confirmedDuplicate` — whatever the day, total, or items look like, it is the same provider transaction. This is exact by construction, so it can act without asking.
2. **Soft confirmation warning** for camera-OCR receipts. Each registration builds a structured `PurchaseFingerprint` that stores no raw text: a normalized store chain, a UTC calendar-day bucket (`YYYY-MM-DD`), a total bucketed to the nearest whole major-currency unit, an item count, and a sorted multiset of normalized item tokens with quantities (produced by the existing `Normalizer`, the same one that feeds matching). A candidate that matches a recent prior on day, store, and total, with an item-multiset overlap of at least `0.65` (a Jaccard-style overlap made tolerant by per-token Levenshtein similarity), is a `possibleDuplicate`: a prompt ("this looks like the receipt you just registered — add anyway?"), never a silent block and never a silent duplicate.

## Chosen design

- **`packages/core` owns the pure algorithm** (`duplicate_fingerprint.dart`): `PurchaseFingerprint`, `PurchaseFingerprint.fromLineItems` over `LineItem`s and `Normalizer`, `DuplicateMatch`/`DuplicateAssessment`, and `DuplicateMatcher.assess(candidate, recent)`. No Flutter, no Firebase, no storage; the fingerprint is JSON-serializable so a future slice may persist this minimal metadata if an owner decision ever asks for cross-session coverage (that would be a new ADR; today nothing is persisted).
- **`intake` stays stateless.** `lib/domains/intake/` adds `IntakeDuplicateCheck`/`IntakeDuplicateDetector` (`checkAgainst(candidate, recent)`, a pure function of its inputs) and an injectable session-only `SessionDuplicateGuard`: per `OwnerId`, the most recent 20 fingerprints and the set of loyalty transaction keys, in memory for the session, cleared per owner on sign-out, persisted nowhere. `check` runs the hard key test, then the soft match through the detector; `record` remembers what was registered; `clearOwner` drops it. The domain boundary stays clean: no `history` import, no storage types in the contract, zero raw receipt text.
- **The loyalty channel is duplicate-safe across sessions regardless** of the guard, because its operation ids derive deterministically from the external id (#771); the guard closes the *within-session* warning gap and the OCR channel, which has no such id.

## False-positive guardrails

A `possibleDuplicate` must not fire on legitimately repeated shopping. The guardrails:

- **A different day is not a duplicate.** Identical items, store, and total bought a week later are `unique`: the calendar-day bucket is a hard gate. Only a ±1-day difference is tolerated, and only behind a *strong* match (a known, equal store chain, a total within tolerance, and item overlap ≥ `0.85`) — the shape of a misread date on a rescan of the same paper, not of a next-day repeat trip.
- **A different total is not a duplicate.** Totals must be within `max(200 cents, 5%)`; an unknown total on either side is permissive, never penalized twice.
- **A different store is not a duplicate.** Two known, different store chains never soft-match; a missing chain on either side only relaxes the check.
- **The same basket with different content is not a duplicate.** Item overlap below `0.65` is `unique`, so a genuinely different purchase on the same day passes; a fingerprint with no item tokens never soft-matches at all.
- **Soft is never a block.** The worst outcome of a soft mismatch is an unnecessary prompt the user dismisses; the worst outcome of a hard tier is reserved for the one key that is exact by construction.

## Implementation criteria

- `PurchaseFingerprint` is immutable, equality is value-based, `toJson`/`fromJson` round-trip, and `fromLineItems` derives the total from line prices only when every line is priced.
- `DuplicateMatcher.match` returns `confirmedDuplicate` only for a shared non-empty `(sourceId, externalTransactionId)`; `assess` returns the strongest verdict over the priors, with the matched prior attached.
- Item similarity is a multiset overlap: exact tokens count their shared quantity, near tokens (per-token Levenshtein ratio ≥ `0.7`) count it weighted, and the sum divides by the larger total quantity.
- `SessionDuplicateGuard` stores only fingerprints and loyalty keys per owner, bounds the recent window at 20, and writes nothing to disk or Firestore. All names stay neutral (`owner`, `source`, `intake`); logs, when added, carry verdicts and reasons, never purchase content.

## Test cases

In `packages/core/test/duplicate_fingerprint_test.dart` and `test/domains/intake/duplicate_detector_test.dart`:

1. **Noisy OCR rescan** (1–2 misread characters and a dropped or extra line): `possibleDuplicate` with similarity ≥ `0.65`, warning only.
2. **Identical items bought on a different day** (a week apart): `unique` — the legitimate repeat trip is not flagged.
3. **Loyalty API re-pull** with the same `(sourceId, externalTransactionId)`: `confirmedDuplicate`, even with a different day or a partial re-listing; a different transaction id on the same day stays `unique`.
4. **Different total or store on the same day**: `unique`.
5. **±1 day behind a strong match** (misread date): `possibleDuplicate`; without a store chain, or two days apart: `unique`.
6. **Empty and missing optional fields** (no store, no prices, no date, no items): the soft tier stays permissive on unknowns but never matches on empty item content.
7. **Owner isolation and bounds** (`SessionDuplicateGuard`): owners see only their own registrations, `clearOwner` resets an owner, and the recent window keeps only the last 20 fingerprints.

## Consequences

- A rescan of the same receipt within a session is recognized without keeping any receipt text, and a loyalty re-pull is recognized exactly.
- Legitimate repeat shopping (another day, another store, another total, another basket) stays `unique` by construction.
- Cross-session duplicate prevention for camera OCR remains open by design: D5 keeps `intake` stateless, so a fingerprint beyond the session would be a persisted-minimal-metadata decision for a future ADR; the loyalty channel needs none of it.
- `packages/core` grows the only new algorithm surface; `intake` wraps it without leaking storage types, and no other domain changes.
