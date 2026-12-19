import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/views/transfer_management_view.dart';
import 'package:foodsavr/widgets/transfer/location_card.dart';
import 'package:go_router/go_router.dart';

import '../support/localized_app.dart';

void main() {
  setUpAll(setUpLocalizedApp);
  tearDown(() => getIt.reset());

  Future<void> pump(
    WidgetTester tester, {
    FeatureModuleRegistry? modules,
  }) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) {
            final view = const TransferManagementView();
            return modules != null
                ? FeatureModuleScope(modules: modules, child: view)
                : view;
          },
        ),
        GoRoute(
          path: '/select-products',
          builder: (context, state) {
            final extra = state.extra as Map<String, String>? ?? {};
            return Scaffold(
              body: Column(
                children: [
                  Text('from: ${extra['fromLocationId']}'),
                  Text('to: ${extra['toLocationId']}'),
                  Text('fromName: ${extra['fromLocationName']}'),
                  Text('toName: ${extra['toLocationName']}'),
                ],
              ),
            );
          },
        ),
      ],
    );
    addTearDown(router.dispose);
    await pumpLocalized(tester, null, routerConfig: router);
  }

  testWidgets('renders from and to location sections', (tester) async {
    await pump(tester);

    expect(find.text('Transfer Inventory'), findsOneWidget);
    expect(find.text('From Location'), findsOneWidget);
    expect(find.text('To Location'), findsOneWidget);
  });

  testWidgets('renders all from location options', (tester) async {
    await pump(tester);

    expect(find.text('Main Fridge'), findsOneWidget);
    expect(find.text('Pantry'), findsOneWidget);
    expect(find.text('Deep Freezer'), findsOneWidget);
  });

  testWidgets('renders all to location options', (tester) async {
    await pump(tester);

    expect(find.text('Garage'), findsOneWidget);
    expect(find.text('Loading Dock'), findsOneWidget);
    expect(find.text('Retail Shelf'), findsOneWidget);
  });

  testWidgets('main fridge is selected by default as from location', (
    tester,
  ) async {
    await pump(tester);

    final cards = tester.widgetList<LocationCard>(find.byType(LocationCard));
    final fromCards = cards.take(3).toList();
    expect(fromCards[0].isSelected, isTrue);
    expect(fromCards[0].title, 'Main Fridge');
    expect(fromCards[1].isSelected, isFalse);
    expect(fromCards[2].isSelected, isFalse);
  });

  testWidgets('loading dock is selected by default as to location', (
    tester,
  ) async {
    await pump(tester);

    final cards = tester
        .widgetList<LocationCard>(find.byType(LocationCard))
        .toList();
    final toCards = cards.skip(3).toList();
    expect(toCards[0].isSelected, isFalse);
    expect(toCards[1].isSelected, isTrue);
    expect(toCards[1].title, 'Loading Dock');
    expect(toCards[2].isSelected, isFalse);
  });

  testWidgets('tapping a from location selects it', (tester) async {
    await pump(tester);

    await tester.tap(find.text('Pantry'));
    await tester.pumpAndSettle();

    final cards = tester
        .widgetList<LocationCard>(find.byType(LocationCard))
        .toList();
    expect(cards[0].isSelected, isFalse);
    expect(cards[1].isSelected, isTrue);
    expect(cards[1].title, 'Pantry');
  });

  testWidgets('tapping a to location selects it', (tester) async {
    await pump(tester);

    await tester.tap(find.text('Garage'));
    await tester.pumpAndSettle();

    final cards = tester
        .widgetList<LocationCard>(find.byType(LocationCard))
        .toList();
    final toCards = cards.skip(3).toList();
    expect(toCards[0].isSelected, isTrue);
    expect(toCards[0].title, 'Garage');
    expect(toCards[1].isSelected, isFalse);
  });

  testWidgets('select products button navigates with default locations', (
    tester,
  ) async {
    await pump(tester);

    await tester.tap(find.text('Select products'));
    await tester.pumpAndSettle();

    expect(find.text('from: main_fridge'), findsOneWidget);
    expect(find.text('to: loading_dock'), findsOneWidget);
    expect(find.text('fromName: Main Fridge'), findsOneWidget);
    expect(find.text('toName: Loading Dock'), findsOneWidget);
  });

  testWidgets('select products button navigates with changed locations', (
    tester,
  ) async {
    await pump(tester);

    await tester.tap(find.text('Deep Freezer'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Retail Shelf'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retail Shelf'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Select products'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select products'));
    await tester.pumpAndSettle();

    expect(find.text('from: deep_freezer'), findsOneWidget);
    expect(find.text('to: retail_shelf'), findsOneWidget);
    expect(find.text('fromName: Deep Freezer'), findsOneWidget);
    expect(find.text('toName: Retail Shelf'), findsOneWidget);
  });

  testWidgets('close button pops the route', (tester) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => context.push('/transfer'),
                child: const Text('open'),
              ),
            ),
          ),
        ),
        GoRoute(
          path: '/transfer',
          builder: (context, state) => const TransferManagementView(),
        ),
      ],
    );
    addTearDown(router.dispose);
    await pumpLocalized(tester, null, routerConfig: router);

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byType(TransferManagementView), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();

    expect(find.byType(TransferManagementView), findsNothing);
    expect(find.text('open'), findsOneWidget);
  });
}
