/// Local pure-Dart portability helpers for domains backed by [LocalKeyValueStore].
library;

import 'dart:convert';

import 'package:contracts/ids.dart';
import 'package:contracts/portability.dart';

import '../../storage.dart';
import '../../suggestions.dart';

/// Exports and erases derived suggestion caches stored in [LocalKeyValueStore].
class LocalSuggestionsPortability implements ExportContributor, ErasureHandler {
  const LocalSuggestionsPortability(this._store, {this.onChanged});

  final LocalKeyValueStore _store;
  final Future<void> Function()? onChanged;

  @override
  Future<ExportSection> export(OwnerId ownerId) async {
    final scope = _store.scopeForOwner(suggestionsScope, ownerId);
    return ExportSection(
      domain: suggestionsScope,
      data: {
        'shoppingSuggestions': _decodeJson(
          await scope.getString(shoppingSuggestionsCacheKey),
        ),
        'shelfLives': _decodeJson(await scope.getString(shelfLivesCacheKey)),
      },
    );
  }

  @override
  Future<void> erase(OwnerId ownerId) async {
    final scope = _store.scopeForOwner(suggestionsScope, ownerId);
    await scope.remove(shoppingSuggestionsCacheKey);
    await scope.remove(shelfLivesCacheKey);
    await onChanged?.call();
  }

  Object? _decodeJson(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      return jsonDecode(raw);
    } on FormatException {
      return null;
    }
  }
}
