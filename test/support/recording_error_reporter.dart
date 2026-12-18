import 'package:flutter/foundation.dart';
import 'package:foodsavr/interfaces/i_error_reporter.dart';

class RecordingErrorReporter implements IErrorReporter {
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
