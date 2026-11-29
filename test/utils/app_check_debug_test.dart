import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/utils/app_check_debug.dart';

void main() {
  group('appCheckDebugTokenFor', () {
    test('is off by default when no token is defined', () {
      expect(
        appCheckDebugTokenFor(deployEnvironment: 'test', token: ''),
        isNull,
      );
    });

    test('is used for the test and development deploy environments', () {
      for (final env in ['test', 'development']) {
        expect(
          appCheckDebugTokenFor(deployEnvironment: env, token: 'tok'),
          'tok',
          reason: env,
        );
      }
    });

    test('is never used in production, even when a token is defined', () {
      expect(
        appCheckDebugTokenFor(deployEnvironment: 'production', token: 'tok'),
        isNull,
      );
    });

    test('is never used for an unknown deploy environment', () {
      expect(
        appCheckDebugTokenFor(deployEnvironment: 'staging', token: 'tok'),
        isNull,
      );
    });
  });
}
