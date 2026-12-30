/// The [SuggestionsApi] adapter that derives its caches from history,
/// inventory, and the catalog (ADR 0013, #766).
library;

import 'package:domain/suggestions.dart' as domain;
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';

import '../api.dart';

/// Derives and caches smart shopping suggestions and learned shelf life.
@LazySingleton(as: SuggestionsApi)
class DerivedSuggestionsApi extends domain.DerivedSuggestionsApi {
  DerivedSuggestionsApi(
    super.history,
    super.inventory,
    super.catalog,
    super.store, {
    super.clock,
    Logger? logger,
  }) : super(onWarning: logger?.w);
}
