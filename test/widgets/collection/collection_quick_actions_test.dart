import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/utils/collection_types.dart';
import 'package:foodsavr/utils/product_add_helper.dart';
import 'package:foodsavr/widgets/collection/collection_card.dart';
import 'package:foodsavr/widgets/collection/collection_quick_actions.dart';
import 'package:foodsavr/widgets/collection/quick_import_shopping_dialog.dart';
import 'package:mocktail/mocktail.dart';

import '../../support/localized_app.dart';

class _MockAdd extends Mock implements ProductAddHelper {}

class _MockImport extends Mock implements QuickImportShopping {}

class _FakeContext extends Fake implements BuildContext {}

void main() {
  setUpAll(() async {
    registerFallbackValue(_FakeContext());
    await setUpLocalizedApp();
  });

  testWidgets('a shopping-list widget opens on tap and imports from its menu', (
    tester,
  ) async {
    const list = Collection(
      id: 's-1',
      name: 'Weekly',
      userId: 'u',
      type: CollectionType.shoppingList,
      productIds: [],
    );
    final quickImport = _MockImport();
    when(
      () => quickImport.show(any(), collectionId: 's-1'),
    ).thenAnswer((_) async => true);
    var opened = 0;
    var changes = 0;
    await pumpLocalized(
      tester,
      Scaffold(
        body: CollectionQuickActions(
          collection: list,
          productAdd: _MockAdd(),
          quickImport: quickImport,
          onOpen: () => opened++,
          onChanged: () async => changes++,
          child: CollectionCard(
            collection: list,
            productCount: 0,
            onTap: () => opened++,
          ),
        ),
      ),
    );

    await tester.tap(find.text('Weekly'));
    await tester.pumpAndSettle();
    expect(opened, 1);

    await tester.longPress(find.text('Weekly'));
    await tester.pumpAndSettle();
    expect(find.text('Open'), findsOneWidget);
    await tester.tap(find.text('Import shopping list'));
    await tester.pumpAndSettle();

    expect(changes, 1);
    expect(opened, 1);
  });
}
