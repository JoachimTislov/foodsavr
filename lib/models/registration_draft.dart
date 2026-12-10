import 'package:core/core.dart' show IngestionSource;

/// One dated stock batch a draft already captured, kept until the
/// registration form saves it as an inventory entry.
class DraftBatch {
  const DraftBatch({
    required this.quantity,
    required this.expiryDate,
    this.estimated = false,
    this.estimatedFromHistory = false,
    this.registeredAt,
  });

  final int quantity;

  /// When this batch expires.
  final DateTime expiryDate;

  /// True when [expiryDate] was estimated rather than read from the pack.
  final bool estimated;

  /// True when the estimate came from the owner's confirmed shelf life.
  final bool estimatedFromHistory;

  /// When the batch was scanned or entered.
  final DateTime? registeredAt;

  DraftBatch copyWith({DateTime? expiryDate, bool? estimated}) => DraftBatch(
    quantity: quantity,
    expiryDate: expiryDate ?? this.expiryDate,
    estimated: estimated ?? this.estimated,
    estimatedFromHistory: estimatedFromHistory,
    registeredAt: registeredAt,
  );
}

/// An unsaved registration with the stock its scan captured, prefilled by a
/// flow and completed in the product form: saving it writes one
/// [CatalogueEntry] through the catalogue domain and one inventory entry per
/// batch through the inventory domain (#797).
class RegistrationDraft {
  const RegistrationDraft({
    this.name,
    this.barcode,
    this.imageUrl,
    this.tags = const [],
    this.category,
    this.source,
    this.globalProductId,
    this.undatedQuantity = 0,
    this.batches = const [],
  });

  /// The name a lookup or the user suggested; blank when nothing did.
  final String? name;

  /// The scanned code, normalized.
  final String? barcode;

  final String? imageUrl;
  final List<String> tags;
  final String? category;

  /// How the registration arrived, for the entry's provenance.
  final IngestionSource? source;

  /// The global-registry entry this draft was seeded from, when it was.
  final String? globalProductId;

  /// Units the flow captured without a date.
  final int undatedQuantity;

  /// Units the flow captured with a date, one batch per date.
  final List<DraftBatch> batches;

  RegistrationDraft copyWith({String? name, int? undatedQuantity}) =>
      RegistrationDraft(
        name: name ?? this.name,
        barcode: barcode,
        imageUrl: imageUrl,
        tags: tags,
        category: category,
        source: source,
        globalProductId: globalProductId,
        undatedQuantity: undatedQuantity ?? this.undatedQuantity,
        batches: batches,
      );
}
