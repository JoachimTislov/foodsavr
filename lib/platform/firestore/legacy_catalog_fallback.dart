import 'package:cloud_firestore/cloud_firestore.dart';

/// Runs [op] with the canonical `catalogId` key and retries with the legacy
/// `catalogueId` key when pre-#866 rules reject the write. Calls
/// [onLegacyWrite] after the legacy write succeeds.
Future<T> withLegacyCatalogIdFallback<T>(
  Future<T> Function(String catalogIdKey) op, {
  Future<void> Function()? onLegacyWrite,
}) async {
  try {
    return await op('catalogId');
  } on FirebaseException catch (primaryError) {
    if (primaryError.code != 'permission-denied') rethrow;
    try {
      final result = await op('catalogueId');
      if (onLegacyWrite != null) await onLegacyWrite();
      return result;
    } on FirebaseException catch (legacyError) {
      if (legacyError.code == 'permission-denied') throw primaryError;
      rethrow;
    }
  }
}

/// Renames the canonical `catalogId` entry of [data] to [catalogIdKey] for a
/// legacy retry, keeping every other entry in order.
Map<String, dynamic> withCatalogIdKey(
  Map<String, dynamic> data,
  String catalogIdKey,
) {
  if (catalogIdKey == 'catalogId' || !data.containsKey('catalogId')) {
    return data;
  }
  return <String, dynamic>{
    for (final entry in data.entries)
      if (entry.key == 'catalogId')
        catalogIdKey: entry.value
      else
        entry.key: entry.value,
  };
}
