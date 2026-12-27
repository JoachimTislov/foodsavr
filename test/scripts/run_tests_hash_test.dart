import 'package:flutter_test/flutter_test.dart';

import '../../scripts/ci/run_tests.dart';

void main() {
  test('Widgetbook tests hash translation JSON fixtures', () {
    expect(
      fixtureHashInputs('test/widgetbook/widgetbook_smoke_test.dart'),
      containsAll([
        'assets/translations/en.json',
        'assets/translations/nb.json',
      ]),
    );
  });

  test('catalog coverage hashes design/WIDGETS.md', () {
    expect(
      fixtureHashInputs('test/widgetbook/catalog_coverage_test.dart'),
      contains('design/WIDGETS.md'),
    );
  });

  test('unrelated tests hash no Widgetbook fixtures', () {
    expect(fixtureHashInputs('test/services/auth_service_test.dart'), isEmpty);
  });
}
