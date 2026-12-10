import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/domain_lifecycle.dart';

void main() {
  group('DomainMode', () {
    test('names the three modes', () {
      expect(DomainMode.values.map((m) => m.name), [
        'active',
        'paused',
        'disabled',
      ]);
    });

    test('parses a mode by name and rejects anything else', () {
      expect(DomainMode.tryByName('active'), DomainMode.active);
      expect(DomainMode.tryByName('paused'), DomainMode.paused);
      expect(DomainMode.tryByName('disabled'), DomainMode.disabled);
      expect(DomainMode.tryByName(''), isNull);
      expect(DomainMode.tryByName('paused '), isNull);
      expect(DomainMode.tryByName('retired'), isNull);
    });
  });

  test('DomainPausedException reports the domain and mode, no user data', () {
    const paused = DomainPausedException(
      domainId: 'inventory',
      mode: DomainMode.paused,
    );
    const disabled = DomainPausedException(
      domainId: 'inventory',
      mode: DomainMode.disabled,
      message: 'module off',
    );

    expect(paused.domainId, 'inventory');
    expect(paused.mode, DomainMode.paused);
    expect(paused.message, isNull);
    expect(paused.toString(), 'DomainPausedException(inventory, paused)');
    expect(
      disabled.toString(),
      'DomainPausedException(inventory, disabled, module off)',
    );
    expect(paused, isA<Exception>());
  });

  test('DomainLifecycle is the contract callers depend on', () {
    // Compiles only while the interface keeps its members.
    final DomainLifecycle lifecycle = _FakeLifecycle();
    expect(lifecycle.modeOf('inventory'), DomainMode.active);
    expect(lifecycle.isActive('inventory'), isTrue);
    expect(lifecycle.isPaused('inventory'), isFalse);
    expect(lifecycle.isDisabled('inventory'), isFalse);
    expect(() => lifecycle.requireActive('inventory'), returnsNormally);
    expect(lifecycle.load(), completes);
  });
}

final class _FakeLifecycle implements DomainLifecycle {
  @override
  DomainMode modeOf(String domainId) => DomainMode.active;

  @override
  bool isActive(String domainId) => true;

  @override
  bool isPaused(String domainId) => false;

  @override
  bool isDisabled(String domainId) => false;

  @override
  Future<void> setMode(String domainId, DomainMode mode) async {}

  @override
  Future<void> load() async {}

  @override
  void requireActive(String domainId) {}
}
