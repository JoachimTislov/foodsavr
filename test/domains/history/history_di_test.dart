import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/domains/history/api.dart';
import 'package:foodsavr/domains/history/src/firestore_history_api.dart';
import 'package:foodsavr/domains/history/src/history_event_subscriber.dart';
import 'package:foodsavr/injection.dart';
import 'package:foodsavr/platform/events/domain_event_bus.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    await getIt.reset();
    await configureDependencies();
  });

  tearDown(() => getIt.reset());

  test('configureDependencies resolves the history domain cleanly', () async {
    expect(getIt<HistoryApi>(), isA<FirestoreHistoryApi>());
    expect(
      getIt<DomainEventSubscriber>(instanceName: 'history'),
      isA<HistoryEventSubscriber>(),
    );
  });

  test(
    'the bus is built with the history subscriber and stays fail-soft',
    () async {
      // No Firebase app exists here: building the bus must not need one, and
      // a publish whose history write cannot reach Firestore must still return.
      final bus = getIt<DomainEventBus>();
      final received = <int>[];
      final unsubscribe = bus.subscribe(
        (event) => received.add(1),
        name: 'counting',
      );

      await bus.publish(stockAdded('evt-1', DateTime.utc(2026, 12, 10, 8)));

      expect(received, [1]);
      unsubscribe();
    },
  );
}
