import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/interfaces/i_activity_repository.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/inbox_event.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/validation/validators/product_model_validator.dart';
import 'package:foodsavr/views/activity_view.dart';
import 'package:foodsavr/widgets/activity/activity_tile.dart';
import 'package:foodsavr/widgets/common/feature_module_resolver_scope.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/feature_modules.dart';
import '../support/fake_product_repository.dart';
import '../support/localized_app.dart';

class _Auth extends Mock implements IAuthService {}

class _Activity implements IActivityRepository {
  _Activity(this.pages);

  final List<List<InboxEvent>> pages;

  @override
  Future<InboxPage> page(
    String userId, {
    Object? cursor,
    int limit = 30,
  }) async {
    final index = cursor as int? ?? 0;
    return (
      events: pages[index],
      next: index + 1 < pages.length ? index + 1 : null,
    );
  }
}

final _at = DateTime(2026, 3, 2, 12);

InboxEvent _receipt({List<String> ids = const ['p1', 'p2']}) => InboxEvent(
  id: 'receipt:rema:abc',
  source: 'receipt',
  receivedAt: _at,
  occurredAt: _at,
  payload: {'store': 'Rema', 'itemCount': 2, 'productIds': ids},
);

InboxEvent _command(
  String externalId,
  String type, {
  int quantity = 1,
  String? dismisses,
}) => InboxEvent(
  id: 'userCommand:app:$externalId',
  source: 'userCommand',
  receivedAt: _at,
  occurredAt: _at,
  payload: {
    'type': type,
    'productId': 'p3',
    'quantity': quantity,
    'productName': 'Milk',
    'dismissesEventId': ?dismisses,
  },
);

Product _product(String id) =>
    Product(id: id, name: id, description: '', userId: 'user');

void main() {
  late FakeProductRepository products;

  setUpAll(() async {
    await setUpLocalizedApp();
    await initializeDateFormatting('en', null);
  });

  setUp(() async {
    await getIt.reset();
    final auth = _Auth();
    when(() => auth.getUserId()).thenReturn('user');
    products = FakeProductRepository([
      _product('p1'),
      _product('p2'),
      _product('p3'),
      _product('other'),
    ]);
    getIt.registerSingleton<IAuthService>(auth);
    final inventory = FakeInventoryApi();
    getIt.registerSingleton<ProductService>(
      ProductService(
        products,
        ProductModelValidator(),
        Logger(level: Level.off),
        inventory: inventory,
        entries: inventory,
      ),
    );
  });

  tearDown(() => getIt.reset());

  Future<void> pump(WidgetTester tester, List<List<InboxEvent>> pages) async {
    getIt.registerSingleton<IActivityRepository>(_Activity(pages));
    await pumpLocalized(tester, const ActivityView());
  }

  testWidgets('shows the empty state', (tester) async {
    await pump(tester, [[]]);

    expect(find.text('No activity yet'), findsOneWidget);
  });

  testWidgets('shows one entry per import and per action', (tester) async {
    await pump(tester, [
      [_command('a', 'discarded'), _command('b', 'discarded'), _receipt()],
    ]);

    expect(find.byType(ActivityTile), findsNWidgets(2));
    expect(find.text('Rema: 2 items'), findsOneWidget);
    expect(find.text('Threw away 2 × Milk'), findsOneWidget);
  });

  testWidgets('shows a dismissed entry as reverted', (tester) async {
    await pump(tester, [
      [
        _command('c', 'dismissed', dismisses: 'userCommand:app:a'),
        _command('a', 'consumed'),
      ],
    ]);

    expect(find.byType(ActivityTile), findsOneWidget);
    expect(find.text('Reverted'), findsOneWidget);
    expect(find.text('Revert'), findsNothing);
  });

  testWidgets('reverting an import removes exactly its items', (tester) async {
    await pump(tester, [
      [_receipt()],
    ]);

    await tester.tap(find.text('Revert'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Revert'));
    await tester.pumpAndSettle();

    expect(products.products.map((p) => p.id), ['p3', 'other']);
    expect(products.revertedImports, ['receipt:rema:abc']);
    expect(find.text('Reverted'), findsOneWidget);
  });

  testWidgets('reverting a command puts the units back', (tester) async {
    await pump(tester, [
      [_command('a', 'consumed', quantity: 2)],
    ]);

    await tester.tap(find.text('Revert'));
    await tester.pumpAndSettle();

    expect(
      (await products.get('p3'))!.toJson().containsKey('nonExpiringQuantity'),
      isFalse,
    );
    expect(products.commands.single.id, 'userCommand:app:undo-a');
    expect(products.commands.single.dismissesEventId, 'userCommand:app:a');
    expect(find.text('Reverted'), findsOneWidget);
  });

  testWidgets(
    'revert writes nothing when activity turns off while the feed is open',
    (tester) async {
      getIt.registerSingleton<IActivityRepository>(
        _Activity([
          [_command('a', 'consumed', quantity: 2)],
        ]),
      );
      final resolver = liveResolver();
      await pumpLocalized(
        tester,
        FeatureModuleResolverScope(
          resolver: resolver,
          child: const ActivityView(),
        ),
      );
      await tester.pumpAndSettle();

      await resolver.setHidden(FeatureModuleIds.activity, true);
      await tester.pump();

      expect(find.text('Revert'), findsOneWidget);
      await tester.tap(find.text('Revert'));
      await tester.pump();

      expect(products.commands, isEmpty);
    },
  );

  testWidgets('offers no revert for actions on a reverted import', (
    tester,
  ) async {
    await pump(tester, [
      [
        _command('a', 'consumed'),
        _receipt(ids: ['p3']),
      ],
    ]);
    expect(find.text('Revert'), findsNWidgets(2));

    await tester.tap(find.text('Revert').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Revert'));
    await tester.pumpAndSettle();

    expect(find.text('Reverted'), findsOneWidget);
    expect(find.text('Revert'), findsNothing);
  });

  testWidgets('offers no revert for a receipt without products', (
    tester,
  ) async {
    await pump(tester, [
      [
        InboxEvent(
          id: 'receipt:rema:old',
          source: 'receipt',
          receivedAt: _at,
          occurredAt: _at,
          payload: const {'store': 'Rema', 'itemCount': 2},
        ),
      ],
    ]);

    expect(find.byType(ActivityTile), findsOneWidget);
    expect(find.text('Revert'), findsNothing);
  });

  testWidgets('loads older entries on request', (tester) async {
    await pump(tester, [
      [_receipt()],
      [_command('a', 'consumed')],
    ]);
    expect(find.byType(ActivityTile), findsOneWidget);

    await tester.tap(find.text('Show more'));
    await tester.pumpAndSettle();

    expect(find.byType(ActivityTile), findsNWidgets(2));
    expect(find.text('Show more'), findsNothing);
  });

  testWidgets('uses 64px row rhythm and 48px revert target', (tester) async {
    await pump(tester, [
      [_receipt()],
    ]);

    expect(
      tester.getSize(find.byType(ActivityTile)).height,
      greaterThanOrEqualTo(64),
    );
    final revertSize = tester.getSize(
      find.widgetWithText(TextButton, 'Revert'),
    );
    expect(revertSize.width, greaterThanOrEqualTo(kMinInteractiveDimension));
    expect(revertSize.height, greaterThanOrEqualTo(kMinInteractiveDimension));
  });
}
