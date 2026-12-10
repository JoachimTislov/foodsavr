import 'dart:math' as math;

import 'package:meta/meta.dart';

import 'line_item.dart';
import 'normalizer.dart';

/// A privacy-safe fingerprint of one purchase, built for duplicate
/// prevention across rescans (ADR 0014, #768).
///
/// The fingerprint carries no raw receipt text: only a normalized store
/// chain, a UTC calendar-day bucket, a total rounded to the nearest whole
/// major-currency unit, an item count, and a multiset of normalized item
/// tokens. Two camera passes over the same paper never produce the same
/// raw text, so nothing here is derived from hashing that text. Loyalty
/// sources add their stable `(sourceId, externalTransactionId)` pair, the
/// one identifier that is exact by construction.
@immutable
class PurchaseFingerprint {
  /// Builds a fingerprint from already-normalized parts; ingestion code
  /// uses [PurchaseFingerprint.fromLineItems] instead.
  PurchaseFingerprint({
    required this.itemCount,
    this.storeChain = '',
    this.purchasedDay,
    this.totalCents,
    Map<String, double> itemTokens = const {},
    this.sourceId = '',
    this.externalTransactionId = '',
  }) : itemTokens = Map.unmodifiable(itemTokens);

  /// Fingerprints [items], one purchased line each, with [Normalizer].
  ///
  /// [storeChain] is the store chain the source names; [totalCents] the
  /// purchase total in minor units and [purchasedAt] the purchase time,
  /// overriding the first item's `purchasedAt` when given. When
  /// [totalCents] is null it is derived from the item prices, and it stays
  /// unknown when any line has no price. [sourceId] and
  /// [externalTransactionId] name a loyalty source's stable transaction;
  /// both stay empty for camera-OCR receipts.
  factory PurchaseFingerprint.fromLineItems({
    required List<LineItem> items,
    String? storeChain,
    int? totalCents,
    DateTime? purchasedAt,
    String? sourceId,
    String? externalTransactionId,
  }) {
    final normalizer = Normalizer();
    final tokens = <String, double>{};
    var derivedTotal = 0.0;
    var everyLinePriced = items.isNotEmpty;
    for (final item in items) {
      final name = item.normalizedName.isNotEmpty
          ? item.normalizedName
          : normalizer.normalize(item.rawName).name;
      if (name.isNotEmpty) {
        tokens[name] = (tokens[name] ?? 0) + item.quantity;
      }
      if (item.price != null) {
        derivedTotal += item.price! * item.quantity;
      } else {
        everyLinePriced = false;
      }
      purchasedAt ??= item.purchasedAt;
    }
    return PurchaseFingerprint(
      itemCount: items.length,
      storeChain: _normalizeChain(storeChain),
      purchasedDay: _dayBucketOf(purchasedAt),
      totalCents: totalCents != null
          ? _roundToMajorUnit(totalCents)
          : everyLinePriced
          ? _roundToMajorUnit((derivedTotal * 100).round())
          : null,
      itemTokens: tokens,
      sourceId: sourceId?.trim() ?? '',
      externalTransactionId: externalTransactionId?.trim() ?? '',
    );
  }

  /// Rebuilds a fingerprint from [toJson]; round-trips exactly.
  factory PurchaseFingerprint.fromJson(Map<String, dynamic> json) =>
      PurchaseFingerprint(
        itemCount: json['itemCount'] as int,
        storeChain: (json['storeChain'] as String?) ?? '',
        purchasedDay: json['purchasedDay'] as String?,
        totalCents: json['totalCents'] as int?,
        itemTokens: (json['itemTokens'] as Map<String, dynamic>? ?? {}).map(
          (token, count) => MapEntry(token, (count as num).toDouble()),
        ),
        sourceId: (json['sourceId'] as String?) ?? '',
        externalTransactionId: (json['externalTransactionId'] as String?) ?? '',
      );

  /// The store chain, lower-case with collapsed whitespace; empty when the
  /// source names none.
  final String storeChain;

  /// The UTC calendar day of the purchase as `YYYY-MM-DD`; null when the
  /// source reports no date.
  final String? purchasedDay;

  /// The purchase total in minor units, rounded to the nearest whole
  /// major-currency unit (100 cents); null when unknown.
  final int? totalCents;

  /// How many lines the purchase had.
  final int itemCount;

  /// Normalized item token to purchased quantity: the multiset of what was
  /// bought, with zero raw receipt text.
  final Map<String, double> itemTokens;

  /// The loyalty or provider source's id; empty for camera OCR.
  final String sourceId;

  /// The source's own stable id of the transaction; empty for camera OCR.
  final String externalTransactionId;

  /// True when this fingerprint carries a loyalty transaction key.
  bool get hasExternalKey =>
      sourceId.isNotEmpty && externalTransactionId.isNotEmpty;

  /// The minimal, JSON-serializable metadata of this fingerprint: never
  /// any raw receipt text (ADR 0014).
  Map<String, dynamic> toJson() => {
    'storeChain': storeChain,
    'purchasedDay': purchasedDay,
    'totalCents': totalCents,
    'itemCount': itemCount,
    'itemTokens': itemTokens,
    'sourceId': sourceId,
    'externalTransactionId': externalTransactionId,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PurchaseFingerprint &&
          other.storeChain == storeChain &&
          other.purchasedDay == purchasedDay &&
          other.totalCents == totalCents &&
          other.itemCount == itemCount &&
          _mapEquals(other.itemTokens) &&
          other.sourceId == sourceId &&
          other.externalTransactionId == externalTransactionId;

  bool _mapEquals(Map<String, double> other) {
    if (other.length != itemTokens.length) return false;
    for (final entry in itemTokens.entries) {
      if (other[entry.key] != entry.value) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    storeChain,
    purchasedDay,
    totalCents,
    itemCount,
    Object.hashAll(itemTokens.keys.toList()..sort()),
    sourceId,
    externalTransactionId,
  );

  @override
  String toString() =>
      'PurchaseFingerprint($storeChain, $purchasedDay, '
      '${totalCents ?? '?'} cents, $itemCount items)';

  /// Lower-case, whitespace-collapsed [chain]; empty for null input.
  static String _normalizeChain(String? chain) {
    if (chain == null) return '';
    return chain.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  }

  /// The UTC `YYYY-MM-DD` day of [at], or null.
  static String? _dayBucketOf(DateTime? at) {
    if (at == null) return null;
    final utc = at.toUtc();
    final month = utc.month.toString().padLeft(2, '0');
    final day = utc.day.toString().padLeft(2, '0');
    return '${utc.year.toString().padLeft(4, '0')}-$month-$day';
  }

  /// [cents] rounded to the nearest whole major-currency unit.
  static int _roundToMajorUnit(int cents) => ((cents / 100).round()) * 100;
}

/// What a duplicate check concluded: `unique`, a soft
/// `possibleDuplicate` worth a confirmation prompt, or a hard
/// `confirmedDuplicate` from a stable loyalty transaction key.
enum DuplicateMatchKind { unique, possibleDuplicate, confirmedDuplicate }

/// One fingerprint compared to one prior fingerprint.
@immutable
class DuplicateMatch {
  const DuplicateMatch({
    required this.kind,
    required this.similarity,
    required this.reason,
  });

  const DuplicateMatch.unique(this.reason)
    : kind = DuplicateMatchKind.unique,
      similarity = 0;

  final DuplicateMatchKind kind;

  /// 0..1 overlap of the two purchases' item content.
  final double similarity;

  /// Why the check concluded what it did; names no user data.
  final String reason;

  bool get isDuplicate => kind != DuplicateMatchKind.unique;

  @override
  String toString() => 'DuplicateMatch($kind, $similarity, $reason)';
}

/// One candidate assessed against the recent purchases of its owner: the
/// strongest [DuplicateMatch] found, and the prior that produced it.
@immutable
class DuplicateAssessment {
  const DuplicateAssessment({required this.match, this.matchedPrior});

  final DuplicateMatch match;

  /// The prior fingerprint the [match] was against; null when unique.
  final PurchaseFingerprint? matchedPrior;

  bool get isDuplicate => match.isDuplicate;

  @override
  String toString() =>
      'DuplicateAssessment(${match.kind}, ${match.similarity})';
}

/// Assesses a candidate [PurchaseFingerprint] against prior ones, pure and
/// stateless (ADR 0014): hard loyalty-key deduplication plus a tolerant
/// soft match for noisy camera-OCR rescans.
///
/// The two tiers behave differently on purpose. A shared
/// `(sourceId, externalTransactionId)` is a confirmed duplicate: the
/// provider's id is stable, so a re-pull of the same transaction is the
/// same purchase, whatever the day or the items look like. A soft match is
/// only a warning-level `possibleDuplicate`, because camera OCR never
/// rereads a receipt identically: it needs the same (or ±1) calendar day,
/// a compatible store and total, and an item multiset overlap of at least
/// [itemSimilarityThreshold], so one or two misread characters and a
/// dropped line still match, while the same basket bought another week
/// stays unique.
class DuplicateMatcher {
  DuplicateMatcher({
    this.itemSimilarityThreshold = 0.65,
    this.strongItemSimilarity = 0.85,
    this.tokenFuzzyThreshold = 0.7,
    this.totalToleranceCents = 200,
    this.totalToleranceFraction = 0.05,
  });

  /// Item overlap at or above which a same-day soft match counts.
  final double itemSimilarityThreshold;

  /// Item overlap that, with a matching store and total, tolerates a ±1
  /// day difference: an OCR-misread date on an otherwise identical rescan.
  final double strongItemSimilarity;

  /// Per-token similarity (1 - Levenshtein ratio) at or above which two
  /// item tokens count as the same item; below it they do not.
  final double tokenFuzzyThreshold;

  /// The smaller share of [totalToleranceCents] and
  /// [totalToleranceFraction] of the larger total is the OCR tolerance two
  /// totals may differ by.
  final int totalToleranceCents;

  /// See [totalToleranceCents].
  final double totalToleranceFraction;

  /// The strongest duplicate [candidate] is against any of [recent], or a
  /// unique verdict; a confirmed match beats a possible one, and a higher
  /// similarity wins within a tier.
  DuplicateAssessment assess(
    PurchaseFingerprint candidate,
    Iterable<PurchaseFingerprint> recent,
  ) {
    DuplicateMatch best = DuplicateMatch.unique('no recent purchase matched');
    PurchaseFingerprint? prior;
    for (final other in recent) {
      final match = this.match(candidate, other);
      if (!match.isDuplicate) continue;
      if (prior == null || _stronger(match, best)) {
        best = match;
        prior = other;
      }
    }
    return DuplicateAssessment(match: best, matchedPrior: prior);
  }

  /// Whether [match] is a stronger duplicate verdict than [best].
  bool _stronger(DuplicateMatch match, DuplicateMatch best) {
    final rank = {
      DuplicateMatchKind.unique: 0,
      DuplicateMatchKind.possibleDuplicate: 1,
      DuplicateMatchKind.confirmedDuplicate: 2,
    };
    final byKind = rank[match.kind]!.compareTo(rank[best.kind]!);
    return byKind > 0 || (byKind == 0 && match.similarity > best.similarity);
  }

  /// Compares [candidate] to one [prior].
  DuplicateMatch match(
    PurchaseFingerprint candidate,
    PurchaseFingerprint prior,
  ) {
    // Tier 1: loyalty sources re-pull the same transaction under the same
    // stable key, so a shared key is confirmed whatever else differs.
    if (candidate.hasExternalKey && prior.hasExternalKey) {
      if (candidate.sourceId == prior.sourceId &&
          candidate.externalTransactionId == prior.externalTransactionId) {
        return const DuplicateMatch(
          kind: DuplicateMatchKind.confirmedDuplicate,
          similarity: 1,
          reason: 'same source transaction key',
        );
      }
      return const DuplicateMatch(
        kind: DuplicateMatchKind.unique,
        similarity: 0,
        reason: 'different source transaction keys',
      );
    }

    // Tier 2: a soft, warning-level match for camera-OCR receipts.
    if (candidate.storeChain.isNotEmpty &&
        prior.storeChain.isNotEmpty &&
        candidate.storeChain != prior.storeChain) {
      return const DuplicateMatch.unique('different store chains');
    }
    if (!_totalCompatible(candidate, prior)) {
      return const DuplicateMatch.unique('totals differ beyond tolerance');
    }
    final similarity = itemSimilarity(candidate, prior);
    if (!_dayCompatible(candidate, prior, similarity)) {
      return const DuplicateMatch.unique('purchase days differ');
    }
    if (similarity < itemSimilarityThreshold) {
      return DuplicateMatch.unique(
        'item overlap ${similarity.toStringAsFixed(2)} '
        'below ${itemSimilarityThreshold.toStringAsFixed(2)}',
      );
    }
    return DuplicateMatch(
      kind: DuplicateMatchKind.possibleDuplicate,
      similarity: similarity,
      reason: 'same-day purchase with similar items',
    );
  }

  /// Whether the two totals are both known and within the OCR tolerance;
  /// an unknown total on either side never rules a match out.
  bool _totalCompatible(
    PurchaseFingerprint candidate,
    PurchaseFingerprint prior,
  ) {
    final a = candidate.totalCents;
    final b = prior.totalCents;
    if (a == null || b == null) return true;
    final tolerance = math.max(
      totalToleranceCents,
      (math.max(a, b) * totalToleranceFraction).round(),
    );
    return (a - b).abs() <= tolerance;
  }

  /// Whether the two calendar-day buckets can be the same purchase:
  /// equal, or one day apart behind a strong store+total+item match (an
  /// OCR-misread date). An unknown day on either side stays permissive:
  /// the total and the items carry the decision.
  bool _dayCompatible(
    PurchaseFingerprint candidate,
    PurchaseFingerprint prior,
    double similarity,
  ) {
    final a = candidate.purchasedDay;
    final b = prior.purchasedDay;
    if (a == null || b == null || a == b) return true;
    final distance = _dayDistance(a, b);
    if (distance != 1) return false;
    return candidate.storeChain.isNotEmpty &&
        candidate.storeChain == prior.storeChain &&
        _totalCompatible(candidate, prior) &&
        similarity >= strongItemSimilarity;
  }

  /// Whole days between two `YYYY-MM-DD` buckets, or -1 when either is
  /// malformed. Parsed as UTC midnights so local DST transitions (23-hour
  /// spring-forward days) never truncate a one-day gap to zero.
  int _dayDistance(String a, String b) {
    final start = DateTime.tryParse('${a}T00:00:00Z');
    final end = DateTime.tryParse('${b}T00:00:00Z');
    if (start == null || end == null) return -1;
    return end.difference(start).inDays.abs();
  }

  /// Overlap of the two item multisets in 0..1: an exact token counts its
  /// shared quantity, a near token (one or two misread characters) counts
  /// its shared quantity times its per-token similarity, and the sum is
  /// divided by the larger total quantity. Empty item content never
  /// soft-matches: without items there is no evidence of a rescan.
  double itemSimilarity(
    PurchaseFingerprint candidate,
    PurchaseFingerprint prior,
  ) {
    final from = candidate.itemTokens;
    final into = prior.itemTokens;
    if (from.isEmpty || into.isEmpty) return 0;

    final remainingFrom = Map<String, double>.of(from);
    final remainingInto = Map<String, double>.of(into);
    var matched = 0.0;

    // Pass 1: reserve exact token matches across all keys so a noisy token
    // appearing earlier in receipt order never steals quantity from a later
    // exact token.
    for (final token in from.keys) {
      final priorQty = remainingInto[token];
      if (priorQty == null || priorQty <= 0) continue;
      final candidateQty = remainingFrom[token]!;
      final shared = math.min(candidateQty, priorQty);
      matched += shared;
      final leftFrom = candidateQty - shared;
      if (leftFrom <= 0) {
        remainingFrom.remove(token);
      } else {
        remainingFrom[token] = leftFrom;
      }
      final leftInto = priorQty - shared;
      if (leftInto <= 0) {
        remainingInto.remove(token);
      } else {
        remainingInto[token] = leftInto;
      }
    }

    // Pass 2: greedily match remaining quantities across all compatible fuzzy
    // pairs in descending similarity order so split OCR noise stays symmetric
    // and unused candidate quantity can match multiple compatible prior tokens.
    if (remainingFrom.isNotEmpty && remainingInto.isNotEmpty) {
      final pairs = <(String, String, double)>[];
      for (final fromToken in remainingFrom.keys) {
        for (final intoToken in remainingInto.keys) {
          final sim = _tokenSimilarity(fromToken, intoToken);
          if (sim > 0) pairs.add((fromToken, intoToken, sim));
        }
      }
      pairs.sort((a, b) {
        final bySim = b.$3.compareTo(a.$3);
        if (bySim != 0) return bySim;
        final byFrom = a.$1.compareTo(b.$1);
        if (byFrom != 0) return byFrom;
        return a.$2.compareTo(b.$2);
      });
      for (final (fromToken, intoToken, sim) in pairs) {
        final fromQty = remainingFrom[fromToken] ?? 0;
        final intoQty = remainingInto[intoToken] ?? 0;
        if (fromQty <= 0 || intoQty <= 0) continue;
        final shared = math.min(fromQty, intoQty);
        matched += sim * shared;
        remainingFrom[fromToken] = fromQty - shared;
        remainingInto[intoToken] = intoQty - shared;
      }
    }

    final totalCandidate = from.values.fold(0.0, (sum, qty) => sum + qty);
    final totalPrior = into.values.fold(0.0, (sum, qty) => sum + qty);
    final denom = math.max(totalCandidate, totalPrior);
    if (denom <= 0) return 0;
    return matched / denom;
  }

  /// 1 for equal tokens, else the 1 - Levenshtein ratio when it clears
  /// [tokenFuzzyThreshold], else 0: two item names that differ by more than
  /// OCR noise are different items.
  double _tokenSimilarity(String a, String b) {
    if (a == b) return 1;
    final longer = a.length >= b.length ? a : b;
    if (longer.isEmpty) return 0;
    final ratio = 1 - _levenshtein(a, b) / longer.length;
    return ratio >= tokenFuzzyThreshold ? ratio : 0;
  }

  /// Classic two-row Levenshtein distance.
  int _levenshtein(String a, String b) {
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;
    var prev = List<int>.generate(b.length + 1, (i) => i);
    final curr = List<int>.filled(b.length + 1, 0);
    for (var i = 0; i < a.length; i++) {
      curr[0] = i + 1;
      for (var j = 0; j < b.length; j++) {
        final cost = a.codeUnitAt(i) == b.codeUnitAt(j) ? 0 : 1;
        curr[j + 1] = [
          curr[j] + 1,
          prev[j + 1] + 1,
          prev[j] + cost,
        ].reduce((x, y) => x < y ? x : y);
      }
      prev = List.of(curr);
    }
    return prev[b.length];
  }
}
