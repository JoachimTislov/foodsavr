import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/list_query_state.dart';
import 'package:foodsavr/controllers/preferences_controller.dart';
import 'package:foodsavr/models/custom_mode.dart';
import 'package:foodsavr/models/mode_switcher_preferences.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/mode_switcher_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/feature_modules.dart';
import '../helpers/in_memory_preferences_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late InMemoryPreferencesRepository repository;
  late PreferencesController preferences;
  late ModeSwitcherService switcher;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    repository = InMemoryPreferencesRepository();
    preferences = signedInPreferences(repository);
    switcher = ModeSwitcherService(preferences);
  });

  tearDown(() {
    switcher.dispose();
    preferences.dispose();
  });

  test('persists enable, order, and Show mode button', () async {
    await switcher.setEnabled(ShellModeIds.shopping, false);
    await switcher.move(ShellModeIds.inventory, -1);
    await switcher.setShowModeButton(false);

    expect(switcher.preferences.isEnabled(ShellModeIds.shopping), isFalse);
    expect(switcher.showModeButton, isFalse);
    expect(switcher.navigationModes(), [
      ShellModeIds.dashboard,
      ShellModeIds.inventory,
    ]);
  });

  test('navigation modes follow current shell destinations', () {
    expect(switcher.navigationModes(), [
      ShellModeIds.dashboard,
      ShellModeIds.shopping,
      ShellModeIds.inventory,
    ]);
  });

  test('a module that is off drops out of visible modes', () {
    expect(
      switcher.visibleModes(
        offersUi: (module) => module != FeatureModuleIds.shoppingLists,
      ),
      [
        ShellModeIds.dashboard,
        ShellModeIds.expiry,
        ShellModeIds.inventory,
        ShellModeIds.products,
      ],
    );
  });

  test('adding a custom mode activates it and caps at 3', () async {
    final first = await switcher.addCustomMode(
      name: 'Freezer stock',
      baseView: CustomModeBaseView.inventory,
      collectionId: 'inv-freezer',
      sort: 'expiry',
      icon: 'ac_unit',
    );
    expect(switcher.currentModeId, first.id);
    expect(switcher.currentCustomModeName, 'Freezer stock');

    await switcher.addCustomMode(
      name: 'Two',
      baseView: CustomModeBaseView.shopping,
    );
    await switcher.addCustomMode(
      name: 'Three',
      baseView: CustomModeBaseView.expiry,
    );
    expect(switcher.customModes, hasLength(3));
    expect(switcher.canAddCustomMode, isFalse);
    expect(
      () => switcher.addCustomMode(
        name: 'Four',
        baseView: CustomModeBaseView.inventory,
      ),
      throwsStateError,
    );
  });

  test('delete returns the mode and undo restores it', () async {
    final created = await switcher.addCustomMode(
      name: 'Freezer stock',
      baseView: CustomModeBaseView.inventory,
    );
    final removed = await switcher.deleteCustomMode(created.id);
    expect(removed, isNotNull);
    expect(switcher.customModes, isEmpty);
    expect(switcher.currentModeId, ShellModeIds.dashboard);

    await switcher.restoreCustomMode(removed!.$1, removed.$2);
    expect(switcher.customModes.single.name, 'Freezer stock');
    expect(switcher.currentModeId, created.id);
  });

  test('custom modes round-trip through preferences JSON', () async {
    await switcher.addCustomMode(
      name: 'Freezer stock',
      baseView: CustomModeBaseView.inventory,
      collectionId: 'inv-freezer',
      status: 'expiringSoon',
      sort: 'expiry',
      icon: 'ac_unit',
    );
    final stored = repository.saved.last.$2;
    final parsed = stored.toJson();
    expect(parsed['customModes'], isA<List>());
    expect(parsed['currentModeId'], switcher.currentModeId);
  });

  test('applyProjection writes the saved inventory filters', () async {
    await switcher.addCustomMode(
      name: 'Freezer stock',
      baseView: CustomModeBaseView.inventory,
      collectionId: 'inv-freezer',
      status: 'expired',
      sort: 'expiry',
    );
    final query = ListQueryState('test');
    switcher.applyProjection(query, CustomModeBaseView.inventory);
    expect(query.collectionId, 'inv-freezer');
    expect(query.status?.name, 'expired');
    expect(query.sort.name, 'expiry');
  });
}
