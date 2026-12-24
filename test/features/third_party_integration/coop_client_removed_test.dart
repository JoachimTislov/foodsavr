import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the unused public CoopClient stub is gone', () {
    expect(
      File(
        'lib/features/third_party_integration/clients/coop_client.dart',
      ).existsSync(),
      isFalse,
    );
  });
}
