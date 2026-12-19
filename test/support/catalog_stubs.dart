import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/interfaces/i_validator.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/validation/validation_result.dart';

class EmptyCatalogLookup implements CatalogLookupProvider {
  @override
  String get id => 'empty';

  @override
  Future<CatalogLookupOutcome> lookupBarcode(String barcode) async =>
      const CatalogLookupNotFound();

  @override
  Future<CatalogSearchOutcome> search(String query) async =>
      const CatalogSearchEmpty();
}

class PassThroughCollectionValidator implements IValidator<Collection> {
  @override
  ValidationResult validate(Collection instance) => const ValidationResult([]);
}
