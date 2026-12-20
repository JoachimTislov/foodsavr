library;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'web_branch_outcomes_stub.dart'
    if (dart.library.js_interop) 'web_branch_outcomes_web.dart'
    as harness;

/// Outcome tests for the two web branches of #971. A `*_web.dart` file cannot
/// load under the VM test runner, so the bodies live in the conditionally
/// imported harness: these tests run with `flutter test --platform chrome`,
/// and on the VM each one skips with that reason instead of passing silently.
void main() {
  const skipOnVm = kIsWeb
      ? false
      : 'web branch: run with flutter test --platform chrome';

  group('openExternalUrl (lib/utils/open_external_url_web.dart)', () {
    test(
      'returns true when the browser opens a browsing context',
      harness.openedContextReportsTrue,
      skip: skipOnVm,
    );
    test(
      'returns false when the browser opens no browsing context',
      harness.blockedOpenReportsFalse,
      skip: skipOnVm,
    );
  });

  group(
    'camera permission (lib/services/camera_permission_service_web.dart)',
    () {
      test(
        'a DOMException reason still maps by its name',
        harness.domExceptionMapsByName,
        skip: skipOnVm,
      );
      test(
        'a primitive reason reports the cause it carries, not inUse',
        harness.primitiveReasonReportsItsCause,
        skip: skipOnVm,
      );
      test(
        'a named plain error object reports its own name',
        harness.namedObjectReportsItsName,
        skip: skipOnVm,
      );
      test(
        'an overconstrained first attempt retries and can grant',
        harness.overconstrainedRetriesAndGrants,
        skip: skipOnVm,
      );
      test(
        'a reason that carries no name keeps the unknown-code mapping',
        harness.namelessReasonKeepsUnknownMapping,
        skip: skipOnVm,
      );
    },
  );
}
