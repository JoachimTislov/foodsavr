import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';

import '../interfaces/i_error_reporter.dart';
import '../validation/validation_error.dart';

/// Turns errors into localized, non-technical text and logs the technical
/// details.
@lazySingleton
class UserErrors {
  const UserErrors(this._logger, this._errorReporter);

  final Logger _logger;
  final IErrorReporter _errorReporter;

  /// A [ValidationException] names the failed rule; any other error shows
  /// [fallback], an already translated message.
  String message(Object error, String fallback, [StackTrace? stack]) {
    _logger.w(fallback, error: error, stackTrace: stack);
    if (error is ValidationException) {
      return validationMessage(error.error.code) ?? fallback;
    }
    unawaited(_errorReporter.recordError(error, stack, reason: fallback));
    return fallback;
  }
}

/// Localized text for a validation [code], or null when it has none.
String? validationMessage(ValidationCode? code) => switch (code) {
  ValidationCode.productNameEmpty => 'validation.productNameEmpty'.tr(),
  ValidationCode.nonExpiringQuantityNegative =>
    'validation.nonExpiringQuantityNegative'.tr(),
  ValidationCode.expiryQuantityNotPositive =>
    'validation.expiryQuantityNotPositive'.tr(),
  ValidationCode.collectionNameEmpty => 'validation.collectionNameEmpty'.tr(),
  null => null,
};
