import 'package:foodsavr/interfaces/i_validator.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/validation/validation_error.dart';
import 'package:foodsavr/validation/validation_result.dart';

class ProductModelValidator implements IValidator<Product> {
  static final _currencyCode = RegExp(r'^[A-Z]{3}$');

  @override
  ValidationResult validate(Product instance) {
    final errors = <ValidationError>[];

    if (instance.name.trim().isEmpty) {
      errors.add(
        const ValidationError(
          field: 'name',
          message: 'Product name cannot be empty',
          code: ValidationCode.productNameEmpty,
        ),
      );
    }

    if (instance.nonExpiringQuantity < 0) {
      errors.add(
        const ValidationError(
          field: 'nonExpiringQuantity',
          message: 'Non-expiring quantity cannot be negative',
          code: ValidationCode.nonExpiringQuantityNegative,
        ),
      );
    }

    for (var i = 0; i < instance.expiries.length; i++) {
      final expiryEntry = instance.expiries[i];
      if (expiryEntry.quantity <= 0) {
        errors.add(
          ValidationError(
            field: 'expiries[$i].quantity',
            message: 'Expiry quantity must be positive',
            code: ValidationCode.expiryQuantityNotPositive,
          ),
        );
      }
      // expirationDate is a required DateTime, so it won't be null.
      // Further date validation (e.g., not in the past for new entries)
      // could be added here if business logic dictates.
    }

    // Purchase metadata comes from receipts and imports, not from a form
    // field, so these errors have no localized code.
    final price = instance.price;
    if (price != null && (!price.isFinite || price < 0)) {
      errors.add(
        const ValidationError(
          field: 'price',
          message: 'Price must be a finite, non-negative unit price',
        ),
      );
    }
    final currency = instance.currency;
    if (price != null && currency == null) {
      errors.add(
        const ValidationError(
          field: 'currency',
          message: 'A price needs a currency',
        ),
      );
    } else if (currency != null && !_currencyCode.hasMatch(currency)) {
      errors.add(
        const ValidationError(
          field: 'currency',
          message: 'Currency must be an ISO 4217 code such as NOK',
        ),
      );
    }
    if (instance.store case final store? when store.name.trim().isEmpty) {
      errors.add(
        const ValidationError(
          field: 'store.name',
          message: 'Store name cannot be empty',
        ),
      );
    }

    // Additional validation for other fields like registryType could be added here
    // if there's a predefined set of allowed values.

    return ValidationResult(errors);
  }
}
