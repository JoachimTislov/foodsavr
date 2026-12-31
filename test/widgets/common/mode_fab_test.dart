import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/widgets/common/mode_fab.dart';

void main() {
  const items = [
    ModeFabItem(
      id: 'dashboard',
      icon: Icons.home_outlined,
      selectedIcon: Icons.home,
      label: 'Dashboard',
    ),
    ModeFabItem(
      id: 'shopping',
      icon: Icons.shopping_cart_outlined,
      selectedIcon: Icons.shopping_cart,
      label: 'Shopping',
    ),
  ];

  Future<void> pump(
    WidgetTester tester, {
    bool peek = false,
    bool open = false,
    VoidCallback? onPeekTap,
    ValueChanged<bool>? onOpenChanged,
    ValueChanged<String>? onSelected,
    VoidCallback? onHide,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ModeFab(
            items: items,
            selectedId: 'shopping',
            peek: peek,
            open: open,
            onPeekTap: onPeekTap,
            onOpenChanged: onOpenChanged,
            onSelected: onSelected ?? (_) {},
            onHide: onHide,
          ),
        ),
      ),
    );
  }

  testWidgets('collapsed pill shows the active mode', (tester) async {
    await pump(tester);
    expect(find.text('Shopping'), findsOneWidget);
    expect(find.byIcon(Icons.shopping_cart), findsOneWidget);
  });

  testWidgets('peek hides the label and keeps a 48px target', (tester) async {
    var restored = false;
    await pump(tester, peek: true, onPeekTap: () => restored = true);

    expect(find.text('Shopping'), findsNothing);
    expect(tester.getSize(find.byKey(ModeFab.fabKey)), const Size(48, 56));

    await tester.tap(find.byKey(ModeFab.fabKey));
    expect(restored, isTrue);
  });

  testWidgets('opening the switcher lists the modes', (tester) async {
    String? selected;
    await pump(tester, open: true, onSelected: (id) => selected = id);

    expect(find.text('Dashboard'), findsOneWidget);
    await tester.tap(find.text('Dashboard'));
    expect(selected, 'dashboard');
  });

  testWidgets('open menu hide action closes the menu and hides', (
    tester,
  ) async {
    var hidden = false;
    final opens = <bool>[];
    await pump(
      tester,
      open: true,
      onHide: () => hidden = true,
      onOpenChanged: opens.add,
    );

    expect(find.byKey(ModeFab.hideKey), findsOneWidget);
    await tester.tap(find.byKey(ModeFab.hideKey));
    expect(hidden, isTrue);
    expect(opens, [false]);
  });

  testWidgets('without onHide the open menu has no hide action', (
    tester,
  ) async {
    await pump(tester, open: true);
    expect(find.byKey(ModeFab.hideKey), findsNothing);
  });

  testWidgets('one mode renders nothing', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ModeFab(
            items: const [
              ModeFabItem(
                id: 'dashboard',
                icon: Icons.home_outlined,
                selectedIcon: Icons.home,
                label: 'Dashboard',
              ),
            ],
            selectedId: 'dashboard',
            onSelected: (_) {},
          ),
        ),
      ),
    );
    expect(find.byKey(ModeFab.fabKey), findsNothing);
  });

  testWidgets('one-click (tap) opens the mode menu', (tester) async {
    bool? opened;
    await pump(tester, onOpenChanged: (open) => opened = open);

    await tester.tap(find.byKey(ModeFab.fabKey));
    expect(opened, isTrue);
  });

  testWidgets('hold (long-press) opens the mode menu', (tester) async {
    bool? opened;
    await pump(tester, onOpenChanged: (open) => opened = open);

    await tester.longPress(find.byKey(ModeFab.fabKey));
    expect(opened, isTrue);
  });

  testWidgets('long-press from a scroll peek restores the pill and opens', (
    tester,
  ) async {
    var restored = false;
    bool? opened;
    await pump(
      tester,
      peek: true,
      onPeekTap: () => restored = true,
      onOpenChanged: (open) => opened = open,
    );

    await tester.longPress(find.byKey(ModeFab.fabKey));
    expect(restored, isTrue);
    expect(opened, isTrue);
  });
}
