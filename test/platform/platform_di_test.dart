import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/domain_event.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/contracts/stock_line.dart';
import 'package:foodsavr/injection.dart';
import 'package:foodsavr/platform/events/domain_event_bus.dart';
import 'package:foodsavr/platform/lifecycle/app_tasks.dart';
import 'package:foodsavr/platform/portability/account_erasure_runner.dart';
import 'package:foodsavr/platform/portability/data_export_runner.dart';
import 'package:foodsavr/platform/storage/local_key_value_store.dart';
import 'package:foodsavr/services/offline_sync.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

class _RecordingStartupTask implements StartupTask {
  var ran = false;

  @override
  String get id => 'recording-startup';

  @override
  int get priority => 0;

  @override
  Future<void> run() async {
    ran = true;
  }
}

class _RecordingSubscriber implements DomainEventSubscriber {
  final received = <DomainEvent>[];

  @override
  String get name => 'recording-subscriber';

  @override
  void onEvent(DomainEvent event) {
    received.add(event);
  }
}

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

  test(
    'resolves platform runners cleanly when zero plugins are registered',
    () async {
      // The graph ships StartupTasks whose construction can reach Firestore;
      // a graph without them still resolves, like the offline runner below.
      await getIt.unregister<StartupTask>(
        instanceName: 'domain_lifecycle_load',
      );
      await getIt.unregister<StartupTask>(
        instanceName: 'pending_purchase_removals',
      );
      final startup = getIt<StartupTaskRunner>();
      expect(startup.ordered, isEmpty);
      await startup.runAll();

      final bus = getIt<DomainEventBus>();
      await bus.publish(
        StockAdded(
          eventId: 'evt-1',
          ownerId: const OwnerId('u1'),
          occurredAt: DateTime.utc(2026, 12, 10),
          operationId: const OperationId('op-1'),
          lines: const [
            StockLine(
              product: ProductSnapshot(
                productId: ProductId('p1'),
                name: 'Milk',
              ),
              quantity: 1,
            ),
          ],
        ),
      );

      final store = getIt<LocalKeyValueStore>();
      await store.setString('k', 'v');
      expect(await store.getString('k'), 'v');
    },
  );

  test(
    'resolves the portability runners without a Firebase app (D7 / B1)',
    () async {
      // The runners resolve handlers and Firestore lazily, so neither the
      // domain plugins nor FirebaseFirestore.instance are touched here;
      // this test runs with no Firebase.initializeApp() at all.
      final erasure = getIt<AccountErasureRunner>();
      final export = getIt<DataExportRunner>();

      expect(erasure, isA<AccountErasureRunner>());
      expect(export, isA<DataExportRunner>());
    },
  );

  test(
    'discovers named StartupTask, DomainEventSubscriber, and OfflineSyncTask plugins',
    () async {
      final task = _RecordingStartupTask();
      final subscriber = _RecordingSubscriber();
      getIt
        ..registerLazySingleton<StartupTask>(
          () => task,
          instanceName: 'test-startup',
        )
        ..registerLazySingleton<DomainEventSubscriber>(
          () => subscriber,
          instanceName: 'test-subscriber',
        );

      // Construction of the purchase-removal startup task reaches Firestore.
      expect(
        getIt.isRegistered<StartupTask>(
          instanceName: 'pending_purchase_removals',
        ),
        isTrue,
      );
      await getIt.unregister<StartupTask>(
        instanceName: 'pending_purchase_removals',
      );

      await getIt<StartupTaskRunner>().runAll();
      expect(task.ran, isTrue);

      final event = StockAdded(
        eventId: 'evt-2',
        ownerId: const OwnerId('u1'),
        occurredAt: DateTime.utc(2026, 12, 10),
        operationId: const OperationId('op-2'),
        lines: const [
          StockLine(
            product: ProductSnapshot(productId: ProductId('p2'), name: 'Bread'),
            quantity: 1,
          ),
        ],
      );
      await getIt<DomainEventBus>().publish(event);
      expect(subscriber.received, [event]);

      // BarcodeLookupOfflineSyncTask, PendingOutboxSyncTask and
      // PendingPurchaseRemovalSyncTask are registered by injectable
      // auto-discovery.
      expect(
        getIt.isRegistered<OfflineSyncTask>(instanceName: 'barcodeLookup'),
        isTrue,
      );
      expect(
        getIt.isRegistered<OfflineSyncTask>(
          instanceName: 'shopping_lists_pending',
        ),
        isTrue,
      );
      expect(
        getIt.isRegistered<OfflineSyncTask>(
          instanceName: 'pending_purchase_removals',
        ),
        isTrue,
      );
      // The domain-lifecycle load task is registered as a StartupTask.
      expect(
        getIt.isRegistered<StartupTask>(instanceName: 'domain_lifecycle_load'),
        isTrue,
      );
      // Removing the shipped tasks still leaves OfflineSyncRunner resolvable:
      // their construction reaches Firestore, which this Firebase-free graph
      // never initializes.
      await getIt.unregister<OfflineSyncTask>(instanceName: 'barcodeLookup');
      await getIt.unregister<OfflineSyncTask>(
        instanceName: 'shopping_lists_pending',
      );
      await getIt.unregister<OfflineSyncTask>(
        instanceName: 'pending_purchase_removals',
      );
      await getIt<OfflineSyncRunner>().replayAll();
      expect(OfflineSync.retryInterval, const Duration(seconds: 30));
    },
  );
}
