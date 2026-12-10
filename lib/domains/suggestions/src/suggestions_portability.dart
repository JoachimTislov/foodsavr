/// The suggestions domain's part of export and erasure (D7 / B1, #766).
///
/// The domain owns no source data, only its derived caches in the local
/// key-value store: the export ships the cached snapshot verbatim, and the
/// erasure clears the owner's `suggestions` scope. Both are safe to repeat:
/// an erased cache rebuilds on the next read, and an export of nothing is
/// an empty snapshot.
library;

import 'dart:convert';

import 'package:injectable/injectable.dart';

import '../../../contracts/ids.dart';
import '../../../contracts/portability.dart';
import '../../../platform/storage/local_key_value_store.dart';
import 'suggestions_cache.dart';

/// Exports the owner's derived cache snapshot: the cached shopping
/// suggestions and learned shelf lives, decoded to JSON-safe maps.
@Named(suggestionsScope)
@LazySingleton(as: ExportContributor)
class SuggestionsExportContributor implements ExportContributor {
  SuggestionsExportContributor(this._store);

  final LocalKeyValueStore _store;

  @override
  Future<ExportSection> export(OwnerId ownerId) async {
    final scope = _store.scopeForOwner(suggestionsScope, ownerId);
    return ExportSection(
      domain: suggestionsScope,
      data: {
        'shoppingSuggestions': await _decode(
          scope.getString(shoppingSuggestionsCacheKey),
        ),
        'shelfLives': await _decode(scope.getString(shelfLivesCacheKey)),
      },
    );
  }

  /// The decoded cache document, or null when it is unset or unreadable: a
  /// derived cache is replaceable, so a corrupt entry exports as absent
  /// rather than failing the owner's whole export.
  Future<Map<String, dynamic>?> _decode(Future<String?> raw) async {
    final value = await raw;
    if (value == null) return null;
    try {
      return jsonDecode(value) as Map<String, dynamic>;
    } on Object {
      return null;
    }
  }
}

/// Clears the owner's `suggestions` cache scope, and nothing else.
@Named(suggestionsScope)
@LazySingleton(as: ErasureHandler)
class SuggestionsErasureHandler implements ErasureHandler {
  SuggestionsErasureHandler(this._store);

  final LocalKeyValueStore _store;

  @override
  Future<void> erase(OwnerId ownerId) async {
    await _store.scopeForOwner(suggestionsScope, ownerId).clear();
  }
}
