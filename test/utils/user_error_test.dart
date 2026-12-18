import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/utils/user_error.dart';
import 'package:foodsavr/validation/validation_error.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import '../support/recording_error_reporter.dart';

class _Logger extends Mock implements Logger {}

void main() {
  late _Logger logger;
  late RecordingErrorReporter reporter;
  late UserErrors errors;

  setUp(() {
    logger = _Logger();
    reporter = RecordingErrorReporter();
    errors = UserErrors(logger, reporter);
  });

  test('an unknown error shows the fallback, logs it, and reports it', () {
    final error = StateError('offline');
    final stack = StackTrace.current;

    expect(errors.message(error, 'Could not save.', stack), 'Could not save.');
    verify(
      () => logger.w('Could not save.', error: error, stackTrace: stack),
    ).called(1);
    expect(reporter.recorded, [(error, stack, 'Could not save.')]);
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
    expect(reporter.recorded, isEmpty);
  });

  test('a validation error without a rule shows the fallback', () {
    final error = ValidationException(
      const ValidationError(field: 'name', message: 'empty'),
    );

    expect(errors.message(error, 'Could not save.'), 'Could not save.');
    expect(reporter.recorded, isEmpty);
  });
}
