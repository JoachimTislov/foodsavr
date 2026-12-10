import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/domain_lifecycle.dart';
import 'package:foodsavr/widgets/settings/domain_lifecycle_section.dart';

import 'support.dart';

/// An in-memory [DomainLifecycle] that records every mode change.
class _Lifecycle implements DomainLifecycle {
  final Map<String, DomainMode> modes = {};

  /// Every [setMode] call, as `(domainId, mode)`.
  final List<(String, DomainMode)> changes = [];

  @override
  DomainMode modeOf(String domainId) => modes[domainId] ?? DomainMode.active;

  @override
  bool isActive(String domainId) => modeOf(domainId) == DomainMode.active;

  @override
  bool isPaused(String domainId) => modeOf(domainId) == DomainMode.paused;

  @override
  bool isDisabled(String domainId) => modeOf(domainId) == DomainMode.disabled;

  @override
  Future<void> setMode(String domainId, DomainMode mode) async {
    changes.add((domainId, mode));
    modes[domainId] = mode;
  }

  @override
  Future<void> load() async {}

  @override
  void requireActive(String domainId) {
    final mode = modeOf(domainId);
    if (mode != DomainMode.active) {
      throw DomainPausedException(domainId: domainId, mode: mode);
    }
  }
}

void main() {
  late _Lifecycle lifecycle;

  setUp(() async {
    await setUpSettingsWidgetTest();
    lifecycle = _Lifecycle();
  });

  Future<void> pump(WidgetTester tester) =>
      pumpSettingsWidget(tester, DomainLifecycleSection(lifecycle: lifecycle));

  testWidgets('lists every user-configurable domain as active', (tester) async {
    await pump(tester);

    for (final id in ['inventory', 'history', 'suggestions', 'insights']) {
      expect(find.byKey(ValueKey('domain-$id')), findsOneWidget);
    }
    expect(find.text('Active'), findsNWidgets(4));
    expect(find.text('Paused'), findsNothing);
  });

  testWidgets('toggling pauses the domain and shows it', (tester) async {
    await pump(tester);

    await tester.tap(find.byKey(const ValueKey('domain-inventory')));
    await tester.pumpAndSettle();

    expect(lifecycle.changes, [('inventory', DomainMode.paused)]);
    expect(lifecycle.isPaused('inventory'), isTrue);
    expect(find.text('Paused'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('domain-inventory')));
    await tester.pumpAndSettle();

    expect(lifecycle.changes, [
      ('inventory', DomainMode.paused),
      ('inventory', DomainMode.active),
    ]);
    expect(find.text('Paused'), findsNothing);
  });

  testWidgets('the inventory row explains the paused outbox', (tester) async {
    await pump(tester);

    expect(find.textContaining('queue safely'), findsOneWidget);
  });

  testWidgets('a persisted paused domain shows as paused', (tester) async {
    lifecycle.setMode('insights', DomainMode.paused);
    await pump(tester);

    expect(find.text('Paused'), findsOneWidget);
    expect(find.text('Active'), findsNWidgets(3));
  });

  testWidgets(
    'a disabled domain shows Disabled with switch off and hides the paused-outbox note',
    (tester) async {
      lifecycle.modes['inventory'] = DomainMode.disabled;
      await pump(tester);

      final tile = tester.widget<SwitchListTile>(
        find.byKey(const ValueKey('domain-inventory')),
      );
      expect(tile.value, isFalse);
      expect(tile.onChanged, isNull);
      expect(find.text('Disabled'), findsOneWidget);
      expect(find.text('Active'), findsNWidgets(3));
      expect(find.textContaining('queue safely'), findsNothing);
    },
  );
}
