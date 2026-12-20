library;

/// VM stand-in for web_branch_outcomes_web.dart. The entry test file imports
/// this library on the VM, where a `*_web.dart` file cannot load, and every
/// test skips there with a visible reason, so these bodies never run.
Future<void> openedContextReportsTrue() => throw UnimplementedError();

Future<void> blockedOpenReportsFalse() => throw UnimplementedError();

Future<void> domExceptionMapsByName() => throw UnimplementedError();

Future<void> primitiveReasonReportsItsCause() => throw UnimplementedError();

Future<void> namedObjectReportsItsName() => throw UnimplementedError();

Future<void> overconstrainedRetriesAndGrants() => throw UnimplementedError();

Future<void> namelessReasonKeepsUnknownMapping() => throw UnimplementedError();
