import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/contracts.dart';

void main() {
  final intents = <RouteIntent>[
    const InventoryIntent(),
    const ExpiringSoonIntent(),
    const ExpiredItemsIntent(),
    InventoryEntryIntent(InventoryEntryId('entry-1')),
    const AddProductIntent(),
    const ShoppingListsIntent(),
    ShoppingListIntent('list-1'),
    const ScanIntent(),
    const ReviewIntakeIntent(),
    const ActivityIntent(),
    const InsightsIntent(),
    const SettingsIntent(),
  ];

  test('every intent has a distinct type', () {
    expect(
      intents.map((intent) => intent.runtimeType).toSet(),
      hasLength(intents.length),
    );
  });

  test('an intent carrying an ID equals one with the same ID', () {
    expect(
      InventoryEntryIntent(InventoryEntryId('entry-1')),
      InventoryEntryIntent(InventoryEntryId('entry-1')),
    );
    expect(
      InventoryEntryIntent(InventoryEntryId('entry-1')),
      isNot(InventoryEntryIntent(InventoryEntryId('entry-2'))),
    );
    expect(ShoppingListIntent('list-1'), ShoppingListIntent('list-1'));
  });

  test('a switch over intents is exhaustive without a default', () {
    String name(RouteIntent intent) => switch (intent) {
      InventoryIntent() => 'inventory',
      ExpiringSoonIntent() => 'expiring-soon',
      ExpiredItemsIntent() => 'expired-items',
      InventoryEntryIntent() => 'inventory-entry',
      AddProductIntent() => 'add-product',
      ShoppingListsIntent() => 'shopping-lists',
      ShoppingListIntent() => 'shopping-list',
      ScanIntent() => 'scan',
      ReviewIntakeIntent() => 'review-intake',
      ActivityIntent() => 'activity',
      InsightsIntent() => 'insights',
      SettingsIntent() => 'settings',
    };

    expect(name(const ScanIntent()), 'scan');
  });
}
