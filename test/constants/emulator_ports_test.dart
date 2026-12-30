import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/utils/config.dart';

/// The app, the `./foodsavr run emulators` module that writes `firebase.json`, and
/// the CI action must name the same emulator ports. They drifted silently before,
/// which is why the app once connected to 8080 while a server already held it.
void main() {
  String read(String path) => File(path).readAsStringSync();

  test('the ports stay off the Firebase defaults', () {
    for (final port in [
      Config.emulatorAuthPort,
      Config.emulatorFirestorePort,
      Config.emulatorUiPort,
    ]) {
      expect(
        port,
        isNot(isIn([8080, 9099, 9199, 4000])),
        reason: 'a default port can be taken by an unrelated server',
      );
    }
  });

  test('foodsavr run emulators start writes the app ports', () {
    final cli = read('scripts/cli/emulators.py');
    expect(cli, contains('"auth": { "port": ${Config.emulatorAuthPort} }'));
    expect(
      cli,
      contains('"firestore": { "port": ${Config.emulatorFirestorePort} }'),
    );
    expect(
      cli,
      contains('"ui": { "enabled": true, "port": ${Config.emulatorUiPort} }'),
    );
  });

  test('the CI emulator action writes the app ports', () {
    final action = read('.github/actions/start-firebase-emulators/action.yml');
    expect(action, contains('"auth": { "port": ${Config.emulatorAuthPort} }'));
    expect(
      action,
      contains('"firestore": { "port": ${Config.emulatorFirestorePort} }'),
    );
  });

  test('the web e2e helpers point at the app ports', () {
    final helpers = read('test/e2e/tests/helpers.ts');
    expect(helpers, contains('localhost:${Config.emulatorFirestorePort}'));
    expect(helpers, contains('localhost:${Config.emulatorAuthPort}'));
  });

  test('the rules suite defaults to the app Firestore port', () {
    final rules = read('firestore-rules/tests/firestore.rules.test.js');
    expect(
      rules,
      contains("'localhost:${Config.emulatorFirestorePort}'"),
      reason:
          'the suite reads FIRESTORE_EMULATOR_HOST but falls back to this '
          'literal when the variable is unset, which is how CI runs it',
    );
  });
}
