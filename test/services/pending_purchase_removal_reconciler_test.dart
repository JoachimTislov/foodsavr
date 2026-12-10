import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/shopping_text_item.dart';
import 'package:foodsavr/platform/lifecycle/app_tasks.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/pending_purchase_removal_reconciler.dart';
import 'package:foodsavr/services/purchase_history_service.dart';
import 'package:foodsavr/utils/collection_types.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Collections extends Mock implements CollectionService {}

void main() {
  const userId = 'user-1';
  const milk = Product(
    id: 'milk',
    name: 'Milk',
    description: '',
    userId: userId,
    nonExpiringQuantity: 1,
  );
  const list = Collection(
    id: 'shop-1',
    name: 'Weekly',
    userId: userId,
    type: CollectionType.shoppingList,
    productIds: ['milk'],
  );

  late PurchaseHistoryService history;
  late _Collections collections;
  late PendingPurchaseRemovalReconciler reconciler;

  PendingPurchaseRemoval pendingOf(Map<String, dynamic> entry) =>
      PendingPurchaseRemoval(
        userId: userId,
        collectionId: 'shop-1',
        productId: entry['productId'] as String,
        entry: entry,
      );

  Future<Map<String, dynamic>> recordAndTrack(Product product) async {
    final entries = await history.record(userId, [
      product,
    ], PurchaseSource.manual);
    await history.trackPendingRemoval(pendingOf(entries.first));
    return entries.first;
  }

  /// A new history service and reconciler over the same SharedPreferences,
  /// as after an app restart.
  void restart() {
    history = PurchaseHistoryService(Logger(level: Level.off));
    reconciler = PendingPurchaseRemovalReconciler(
      history,
      collections,
      Logger(level: Level.off),
    );
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    history = PurchaseHistoryService(Logger(level: Level.off));
    collections = _Collections();
    reconciler = PendingPurchaseRemovalReconciler(
      history,
      collections,
      Logger(level: Level.off),
    );
  });

  test('a rejection discovered after restart withdraws the purchase', () async {
    await recordAndTrack(milk);
    restart();
    when(
      () => collections.getSettledCollection('shop-1'),
    ).thenAnswer((_) async => (collection: list, settled: true));

    await reconciler.reconcile();

    expect(await history.load(userId), isEmpty);
    expect(await history.loadAllPendingRemovals(), isEmpty);
  });

  test('a confirmed removal after restart, including one made offline, keeps '
      'its purchase', () async {
    await recordAndTrack(milk);
    restart();
    when(() => collections.getSettledCollection('shop-1')).thenAnswer(
      (_) async =>
          (collection: list.copyWith(productIds: const []), settled: true),
    );

    await reconciler.reconcile();

    expect(await history.load(userId), hasLength(1));
    expect(
      await history.load(userId).then((e) => e.single['productId']),
      'milk',
    );
    expect(await history.loadAllPendingRemovals(), isEmpty);
  });

  test(
    'an offline restart does not withdraw while membership is unsettled',
    () async {
      await recordAndTrack(milk);
      restart();
      when(() => collections.getSettledCollection('shop-1')).thenAnswer(
        (_) async =>
            (collection: list.copyWith(productIds: const []), settled: false),
      );

      await reconciler.reconcile();

      expect(await history.load(userId), hasLength(1));
      expect(await history.loadAllPendingRemovals(), hasLength(1));
    },
  );

  test('in-session rejection withdraws once and a later reconcile does not '
      'drop a newer purchase', () async {
    final first = await recordAndTrack(milk);
    await history.withdraw(userId, first);
    expect(await history.loadAllPendingRemovals(), isEmpty);

    final second = await history.record(userId, [milk], PurchaseSource.manual);
    when(
      () => collections.getSettledCollection('shop-1'),
    ).thenAnswer((_) async => (collection: list, settled: true));

    await reconciler.reconcile();

    final remaining = await history.load(userId);
    expect(remaining, hasLength(1));
    expect(remaining.single['purchasedAt'], second.first['purchasedAt']);
  });

  test('a rejected free-text item is withdrawn after restart', () async {
    const text = Product(
      id: 'text_1',
      name: 'Candles',
      description: '',
      userId: userId,
    );
    await recordAndTrack(text);
    restart();
    when(() => collections.getSettledCollection('shop-1')).thenAnswer(
      (_) async => (
        collection: list.copyWith(
          productIds: const [],
          textItems: const {'text_1': ShoppingTextItem(name: 'Candles')},
        ),
        settled: true,
      ),
    );

    await reconciler.reconcile();

    expect(await history.load(userId), isEmpty);
    expect(await history.loadAllPendingRemovals(), isEmpty);
  });

  test('a missing settled collection confirms the removal', () async {
    await recordAndTrack(milk);
    when(
      () => collections.getSettledCollection('shop-1'),
    ).thenAnswer((_) async => (collection: null, settled: true));

    await reconciler.reconcile();

    expect(await history.load(userId), hasLength(1));
    expect(await history.loadAllPendingRemovals(), isEmpty);
  });

  test('a failed settled read leaves the pending marker', () async {
    await recordAndTrack(milk);
    when(
      () => collections.getSettledCollection('shop-1'),
    ).thenThrow(StateError('unavailable'));

    await reconciler.reconcile();

    expect(await history.load(userId), hasLength(1));
    expect(await history.loadAllPendingRemovals(), hasLength(1));
  });

  test('the startup task reconciles before the app is usable', () async {
    await recordAndTrack(milk);
    when(
      () => collections.getSettledCollection('shop-1'),
    ).thenAnswer((_) async => (collection: list, settled: true));
    final task = PendingPurchaseRemovalStartupTask(reconciler);

    expect(task.id, 'pending_purchase_removals');
    expect(task.priority, 20);
    await task.run();

    expect(await history.load(userId), isEmpty);
    expect(
      StartupTaskRunner([task], Logger(level: Level.off)).ordered.single,
      same(task as StartupTask),
    );
  });

  test('the offline sync task retries while pending remain', () async {
    await recordAndTrack(milk);
    when(() => collections.getSettledCollection('shop-1')).thenAnswer(
      (_) async =>
          (collection: list.copyWith(productIds: const []), settled: false),
    );
    final task = PendingPurchaseRemovalSyncTask(reconciler);
    await history.loadAllPendingRemovals();

    expect(task.id, 'pending_purchase_removals');
    expect(task.hasPendingWork, isTrue);
    await task.sync();
    expect(task.hasPendingWork, isTrue);

    when(() => collections.getSettledCollection('shop-1')).thenAnswer(
      (_) async =>
          (collection: list.copyWith(productIds: const []), settled: true),
    );
    await task.sync();
    expect(task.hasPendingWork, isFalse);
  });
}
