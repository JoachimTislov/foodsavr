import 'package:freezed_annotation/freezed_annotation.dart';

import '../utils/collection_types.dart';
import 'shopping_text_item.dart';

part 'collection_model.freezed.dart';
part 'collection_model.g.dart';

@freezed
abstract class Collection with _$Collection {
  const Collection._();

  /// The stored name of [membershipRevision], for repository writes.
  static const revisionField = 'membershipRevision';

  const factory Collection({
    required String id,
    required String name,
    required List<String> productIds,
    required String userId,
    String? description,
    @Default(CollectionType.inventory) CollectionType type,
    @Default({}) Map<String, ShoppingTextItem> textItems,

    /// Counts membership writes. Every write to [productIds] increments it on
    /// the server, so even a no-op re-add changes the document and conflicts
    /// with a concurrent read-repair. A missing value reads as 0. Repositories
    /// never write this client copy back.
    @Default(0) int membershipRevision,
  }) = _Collection;

  /// Products and free-text items together.
  int get itemCount => productIds.toSet().length + textItems.length;

  Map<String, dynamic> toFirestoreRest() {
    return {
      'id': {'stringValue': id},
      'name': {'stringValue': name},
      'productIds': {
        'arrayValue': {
          'values': productIds.map((id) => {'stringValue': id}).toList(),
        },
      },
      'userId': {'stringValue': userId},
      'description': {'stringValue': description ?? ''},
      'type': {'stringValue': type.name},
    };
  }

  factory Collection.fromJson(Map<String, dynamic> json) =>
      _$CollectionFromJson(json);
}
