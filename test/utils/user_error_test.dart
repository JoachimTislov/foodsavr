import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/utils/user_error.dart';
import 'package:foodsavr/validation/validation_error.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

class _Logger extends Mock implements Logger {}

void main() {
  late _Logger logger;
  late UserErrors errors;

  setUp(() {
    logger = _Logger();
    errors = UserErrors(logger);
  });

  test('an unknown error shows the fallback and logs it', () {
    final error = StateError('offline');
    final stack = StackTrace.current;

    expect(errors.message(error, 'Could not save.', stack), 'Could not save.');
    verify(
      () => logger.w('Could not save.', error: error, stackTrace: stack),
    ).called(1);
  });

  test('a validation error names its rule instead of the fallback', () {
    final error = ValidationException(
      const ValidationError(
        field: 'name',
        message: 'empty',
        code: ValidationCode.productNameEmpty,
      ),
    );

    expect(
      errors.message(error, 'Could not save.'),
      'validation.productNameEmpty',
    );
    verify(() => logger.w('Could not save.', error: error)).called(1);
  });

  test('a validation error without a rule shows the fallback', () {
    final error = ValidationException(
      const ValidationError(field: 'name', message: 'empty'),
    );

    expect(errors.message(error, 'Could not save.'), 'Could not save.');
  });
}
