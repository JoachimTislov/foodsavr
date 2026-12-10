import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:receipt_recognition/receipt_recognition.dart';

/// Idempotency record of one ingested receipt, keyed
/// `receipt:<store>:<hash>`.
///
/// Records live in the session only (ADR 0013 D5, S4): the repository keeps
/// them in memory, and the legacy `rawEvents` documents with this shape stay
/// readable. A receipt whose valid lines were not all saved (pending, low
/// confidence, or a failed write) is recorded as a part keyed
/// `receipt:<store>:<hash>-<lines>`, naming its parent in [receiptId] and the
/// saved receipt lines in [lines]. Only the attempt that leaves nothing
/// outstanding writes the parent key, which then blocks a repeat ingest.
class ReceiptRecord {
  const ReceiptRecord({
    required this.id,
    required this.provider,
    required this.externalId,
    required this.occurredAt,
    required this.itemCount,
    required this.productIds,
    this.store,
    this.purchaseDate,
    this.collectionId,
    this.receiptId,
    this.lines = const [],
  });

  /// Raw-event idempotency key: `receipt:<provider>:<externalId>`.
  final String id;

  /// Slug of the recognized store; null when none was recognized (written as
  /// `app` in [id]).
  final String? provider;

  /// Hash of the receipt fingerprint.
  final String externalId;

  /// Purchase date when recognized, else the time of ingestion.
  final DateTime occurredAt;
  final String? store;
  final DateTime? purchaseDate;
  final String? collectionId;
  final int itemCount;
  final List<String> productIds;

  /// Id of the whole receipt when this record is one part of it; null for
  /// the record of a fully ingested receipt.
  final String? receiptId;

  /// Indexes into the receipt's positions of the lines saved by this record.
  final List<int> lines;

  /// Whether this record holds only part of a receipt.
  bool get isPart => receiptId != null;

  /// Builds the record for [receipt] after its items were saved. With
  /// [part], the record holds only the saved [lines] and leaves the receipt
  /// open for the rest.
  factory ReceiptRecord.from(
    RecognizedReceipt receipt, {
    required List<String> productIds,
    String? collectionId,
    DateTime? now,
    List<int> lines = const [],
    bool part = false,
  }) {
    final provider = _slug(receipt.store?.value);
    final receiptHash = _hash(receipt.fingerprint);
    final receiptId = 'receipt:${provider ?? 'app'}:$receiptHash';
    final externalId = part ? '$receiptHash-${_linesKey(lines)}' : receiptHash;
    final purchaseDate = receipt.purchaseDate?.value;
    return ReceiptRecord(
      id: 'receipt:${provider ?? 'app'}:$externalId',
      provider: provider,
      externalId: externalId,
      occurredAt: purchaseDate ?? now ?? DateTime.now(),
      store: receipt.store?.value,
      purchaseDate: purchaseDate,
      collectionId: collectionId,
      itemCount: productIds.length,
      productIds: productIds,
      receiptId: part ? receiptId : null,
      lines: lines,
    );
  }

  /// Parses a raw-event document written by the repository.
  factory ReceiptRecord.fromFirestore(Map<String, dynamic> data) {
    final payload = (data['payload'] as Map?)?.cast<String, dynamic>() ?? {};
    final productIds = (payload['productIds'] as List?)?.cast<String>() ?? [];
    return ReceiptRecord(
      id: data['id'] as String,
      provider: data['provider'] as String?,
      externalId: data['externalId'] as String? ?? '',
      occurredAt: (data['occurredAt'] as Timestamp).toDate(),
      store: payload['store'] as String?,
      purchaseDate: DateTime.tryParse(payload['purchaseDate'] as String? ?? ''),
      collectionId: payload['collectionId'] as String?,
      itemCount: (payload['itemCount'] as num?)?.toInt() ?? productIds.length,
      productIds: productIds,
      receiptId: payload['receiptId'] as String?,
      lines: [
        for (final line in payload['lines'] as List? ?? const [])
          if (line is num) line.toInt(),
      ],
    );
  }

  /// The idempotency key of [receipt] without building a full record.
  static String idFor(RecognizedReceipt receipt) =>
      ReceiptRecord.from(receipt, productIds: const []).id;

  /// Collapses raw receipt documents into one entry per receipt, newest first.
  ///
  /// Partial records whose completed receipt exists are folded into the
  /// completed record, and multiple partial attempts for an incomplete receipt
  /// are merged into one entry containing all saved products and lines.
  static List<ReceiptRecord> consolidate(Iterable<ReceiptRecord> records) {
    final completed = <String, ReceiptRecord>{};
    final partsByReceipt = <String, List<ReceiptRecord>>{};
    for (final record in records) {
      final parentId = record.receiptId;
      if (parentId == null) {
        completed[record.id] = record;
      } else {
        partsByReceipt.putIfAbsent(parentId, () => []).add(record);
      }
    }
    final merged = <ReceiptRecord>[];
    for (final entry in completed.entries) {
      final record = entry.value;
      final parts = partsByReceipt.remove(entry.key);
      if (parts == null) {
        merged.add(record);
        continue;
      }
      final productIds = [
        ...{for (final part in parts) ...part.productIds, ...record.productIds},
      ];
      final lines = [
        ...{for (final part in parts) ...part.lines, ...record.lines},
      ]..sort();
      merged.add(
        ReceiptRecord(
          id: record.id,
          provider: record.provider,
          externalId: record.externalId,
          occurredAt: record.occurredAt,
          store: record.store,
          purchaseDate: record.purchaseDate,
          collectionId: record.collectionId,
          itemCount: productIds.length,
          productIds: productIds,
          lines: lines,
        ),
      );
    }
    for (final entry in partsByReceipt.entries) {
      final parts = entry.value
        ..sort((a, b) => a.occurredAt.compareTo(b.occurredAt));
      final latest = parts.last;
      final productIds = [
        ...{for (final part in parts) ...part.productIds},
      ];
      final lines = [
        ...{for (final part in parts) ...part.lines},
      ]..sort();
      final hashSeparator = entry.key.lastIndexOf(':');
      final externalId = hashSeparator >= 0
          ? entry.key.substring(hashSeparator + 1)
          : latest.externalId;
      merged.add(
        ReceiptRecord(
          id: entry.key,
          provider: latest.provider,
          externalId: externalId,
          occurredAt: latest.occurredAt,
          store: latest.store,
          purchaseDate: latest.purchaseDate,
          collectionId: latest.collectionId,
          itemCount: productIds.length,
          productIds: productIds,
          receiptId: entry.key,
          lines: lines,
        ),
      );
    }
    return merged..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
  }

  /// Source-specific payload of the raw event.
  Map<String, Object?> get payload => {
    'store': store,
    'purchaseDate': purchaseDate?.toIso8601String(),
    'itemCount': itemCount,
    'collectionId': collectionId,
    'productIds': productIds,
    'lines': lines,
    if (receiptId != null) 'receiptId': receiptId,
  };

  static String _linesKey(List<int> lines) =>
      sha256.convert(utf8.encode(lines.join(','))).toString().substring(0, 8);

  static String _hash(String fingerprint) =>
      sha256.convert(utf8.encode(fingerprint)).toString().substring(0, 32);

  static String? _slug(String? store) {
    final slug = store
        ?.toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    return slug == null || slug.isEmpty ? null : slug;
  }
}
