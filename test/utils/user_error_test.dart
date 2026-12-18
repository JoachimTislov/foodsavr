import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/interfaces/i_error_reporter.dart';
import 'package:foodsavr/utils/user_error.dart';
import 'package:foodsavr/validation/validation_error.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

class _Logger extends Mock implements Logger {}

class _RecordingErrorReporter implements IErrorReporter {
  final recorded = <(Object, StackTrace?, String?)>[];

  @override
  String get name => 'recording';

  @override
  bool get isEnabled => true;

  @override
  Future<void> recordError(
    Object error,
    StackTrace? stack, {
    String? reason,
    bool fatal = false,
    Map<String, Object?> context = const {},
  }) async {
    recorded.add((error, stack, reason));
  }

  @override
  Future<void> recordFlutterError(
    FlutterErrorDetails details, {
    bool fatal = false,
  }) async {}
}

void main() {
  late _Logger logger;
  late _RecordingErrorReporter reporter;
  late UserErrors errors;

  setUp(() {
    logger = _Logger();
    reporter = _RecordingErrorReporter();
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
