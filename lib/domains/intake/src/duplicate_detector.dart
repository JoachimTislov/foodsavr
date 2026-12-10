import 'package:core/core.dart';
import 'package:injectable/injectable.dart';

import '../../../contracts/ids.dart';

/// What checking one incoming purchase against the recent ones concluded
/// (ADR 0014, #768).
enum IntakeDuplicateVerdict {
  /// Nothing like it was registered recently.
  unique,

  /// A camera-OCR rescan probably repeated an earlier registration: worth
  /// a confirmation prompt, never a silent block.
  possibleDuplicate,

  /// A loyalty source re-pulled a transaction already registered under the
  /// same stable key.
  confirmedDuplicate,
}

/// The duplicate verdict for one candidate purchase, with how strong the
/// evidence is and why. Carries no purchase data: a verdict can be shown
/// or logged without the items, the total, or the store that produced it.
final class IntakeDuplicateCheck {
  const IntakeDuplicateCheck({
    required this.verdict,
    required this.similarity,
    required this.reason,
  });

  /// Wraps a core [DuplicateAssessment] into the intake-facing verdict.
  IntakeDuplicateCheck.of(DuplicateAssessment assessment)
    : this(
        verdict: switch (assessment.match.kind) {
          DuplicateMatchKind.unique => IntakeDuplicateVerdict.unique,
          DuplicateMatchKind.possibleDuplicate =>
            IntakeDuplicateVerdict.possibleDuplicate,
          DuplicateMatchKind.confirmedDuplicate =>
            IntakeDuplicateVerdict.confirmedDuplicate,
        },
        similarity: assessment.match.similarity,
        reason: assessment.match.reason,
      );

  final IntakeDuplicateVerdict verdict;

  /// 0..1 overlap of the candidate with the prior it matched.
  final double similarity;

  /// Why the check concluded what it did; names no user data.
  final String reason;

  bool get isUnique => verdict == IntakeDuplicateVerdict.unique;

  /// True when the caller should ask the user before registering again.
  bool get needsConfirmation =>
      verdict == IntakeDuplicateVerdict.possibleDuplicate;

  bool get isConfirmedDuplicate =>
      verdict == IntakeDuplicateVerdict.confirmedDuplicate;

  @override
  String toString() => 'IntakeDuplicateCheck($verdict, $similarity, $reason)';
}

/// Pure, stateless duplicate assessment of one candidate fingerprint
/// against whatever recent fingerprints the caller holds (#768). The
/// detector keeps no state and sees no storage: the caller decides which
/// priors are recent.
abstract interface class IntakeDuplicateDetector {
  /// The strongest duplicate verdict for [candidate] among [recent].
  IntakeDuplicateCheck checkAgainst(
    PurchaseFingerprint candidate,
    Iterable<PurchaseFingerprint> recent,
  );
}

/// The [IntakeDuplicateDetector] over the pure-Dart [DuplicateMatcher]:
/// hard deduplication on a shared `(sourceId, externalTransactionId)`,
/// soft confirmation-level matching for noisy camera-OCR rescans.
@LazySingleton(as: IntakeDuplicateDetector)
class CoreIntakeDuplicateDetector implements IntakeDuplicateDetector {
  const CoreIntakeDuplicateDetector();

  @override
  IntakeDuplicateCheck checkAgainst(
    PurchaseFingerprint candidate,
    Iterable<PurchaseFingerprint> recent,
  ) => IntakeDuplicateCheck.of(DuplicateMatcher().assess(candidate, recent));
}

/// Tracks what this session already registered, per owner, so a rescan or
/// a re-pull can be recognized before it registers twice (ADR 0014, #768).
///
/// The state is session-only and in-memory on purpose (ADR 0013 D5): the
/// guard holds bounded, privacy-safe [PurchaseFingerprint]s and loyalty
/// transaction keys, never raw receipt text, and persists nothing to disk
/// or Firestore. A new session starts empty, and the loyalty channel stays
/// duplicate-safe across sessions regardless, because its operation ids
/// derive deterministically from the external id.
@LazySingleton()
class SessionDuplicateGuard {
  SessionDuplicateGuard(this._detector);

  final IntakeDuplicateDetector _detector;

  /// How many recent fingerprints one owner keeps; the oldest drop off.
  static const int capacityPerOwner = 20;

  final Map<String, List<PurchaseFingerprint>> _recent = {};
  final Map<String, Set<(String, String)>> _externalKeys = {};

  /// Whether registering [candidate] for [ownerId] would duplicate
  /// something this session already registered.
  ///
  /// A loyalty transaction whose `(sourceId, externalTransactionId)` was
  /// already registered is a [IntakeDuplicateVerdict.confirmedDuplicate];
  /// a camera-OCR fingerprint that matches a recent one is at most a
  /// [IntakeDuplicateVerdict.possibleDuplicate] worth a prompt.
  IntakeDuplicateCheck check(OwnerId ownerId, PurchaseFingerprint candidate) {
    final key = (candidate.sourceId, candidate.externalTransactionId);
    if (candidate.hasExternalKey &&
        (_externalKeys[ownerId.value]?.contains(key) ?? false)) {
      return const IntakeDuplicateCheck(
        verdict: IntakeDuplicateVerdict.confirmedDuplicate,
        similarity: 1,
        reason: 'source transaction already registered this session',
      );
    }
    return _detector.checkAgainst(
      candidate,
      _recent[ownerId.value] ?? const [],
    );
  }

  /// Records [fingerprint] as registered for [ownerId] in this session, so
  /// later checks can see it. Stores no raw purchase content and writes
  /// nothing to storage.
  void record(OwnerId ownerId, PurchaseFingerprint fingerprint) {
    if (fingerprint.hasExternalKey) {
      (_externalKeys[ownerId.value] ??= {}).add((
        fingerprint.sourceId,
        fingerprint.externalTransactionId,
      ));
    }
    final recent = _recent[ownerId.value] ??= <PurchaseFingerprint>[];
    recent.add(fingerprint);
    while (recent.length > capacityPerOwner) {
      recent.removeAt(0);
    }
  }

  /// Removes a previously recorded [fingerprint] for [ownerId], for example
  /// when an applied pass is reverted so re-submitting the same transaction is
  /// no longer flagged as a confirmed duplicate.
  void unrecord(OwnerId ownerId, PurchaseFingerprint fingerprint) {
    final recent = _recent[ownerId.value];
    if (recent != null) {
      final index = recent.lastIndexOf(fingerprint);
      if (index >= 0) recent.removeAt(index);
      if (recent.isEmpty) _recent.remove(ownerId.value);
    }
    if (fingerprint.hasExternalKey) {
      final stillHasKey =
          _recent[ownerId.value]?.any(
            (entry) =>
                entry.sourceId == fingerprint.sourceId &&
                entry.externalTransactionId ==
                    fingerprint.externalTransactionId,
          ) ??
          false;
      if (!stillHasKey) {
        final keys = _externalKeys[ownerId.value];
        keys?.remove((fingerprint.sourceId, fingerprint.externalTransactionId));
        if (keys != null && keys.isEmpty) {
          _externalKeys.remove(ownerId.value);
        }
      }
    }
  }

  /// Drops everything tracked for [ownerId], for example on sign-out.
  void clearOwner(OwnerId ownerId) {
    _recent.remove(ownerId.value);
    _externalKeys.remove(ownerId.value);
  }
}
