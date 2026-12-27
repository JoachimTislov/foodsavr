import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/action_edge.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/models/custom_mode.dart';
import 'package:foodsavr/models/user_preferences_model.dart';

Collection _inventory(String id) =>
    Collection(id: id, name: id, productIds: const [], userId: 'u');

void main() {
  group('UserPreferences', () {
    test('defaults match the pre-preferences behavior', () {
      const prefs = UserPreferences();
      expect(prefs.expiringSoonDays, 6);
      expect(prefs.defaultInventoryId, isNull);
      expect(prefs.actionEdge, ActionEdge.trailing);
      expect(prefs.shownDashboardActions, isNull);
      expect(prefs.showModeButton, isTrue);
      expect(prefs.customModes, isEmpty);
      expect(prefs.currentModeId, 'dashboard');
    });

    test('JSON round trip preserves every field', () {
      const prefs = UserPreferences(
        expiringSoonDays: 3,
        defaultInventoryId: 'inv-2',
        moveBoughtImmediately: true,
        hiddenModules: {'barcodeScan'},
        actionEdge: ActionEdge.leading,
        shownDashboardActions: {'addProduct', 'activity'},
        showModeButton: false,
        customModes: [
          CustomMode(
            id: 'custom-1',
            name: 'Freezer stock',
            baseView: CustomModeBaseView.inventory,
            collectionId: 'inv-freezer',
            sort: 'expiry',
            icon: 'ac_unit',
          ),
        ],
        currentModeId: 'custom-1',
      );
      expect(UserPreferences.fromJson(prefs.toJson()), prefs);
    });

    test('shown dashboard actions are a list, and null means the defaults', () {
      const prefs = UserPreferences(shownDashboardActions: {'activity'});
      expect(prefs.toJson()['shownDashboardActions'], ['activity']);
      expect(const UserPreferences().shownDashboardActions, isNull);
      expect(UserPreferences.fromJson({}).shownDashboardActions, isNull);
      expect(
        UserPreferences.fromJson({
          'shownDashboardActions': <String>[],
        }).shownDashboardActions,
        isEmpty,
      );
    });

    test('hidden modules are stored as a Firestore-compatible list', () {
      const prefs = UserPreferences(hiddenModules: {'barcodeScan'});
      expect(prefs.toJson()['hiddenModules'], ['barcodeScan']);
      expect(const UserPreferences().hiddenModules, isEmpty);
    });

    test('empty and unknown-field JSON parse to defaults', () {
      expect(UserPreferences.fromJson({}), const UserPreferences());
      expect(
        UserPreferences.fromJson({'futureField': true, 'expiringSoonDays': 2}),
        const UserPreferences(expiringSoonDays: 2),
      );
      expect(
        UserPreferences.fromJson({'actionEdge': 'sideways'}),
        const UserPreferences(),
      );
    });

    test('effectiveExpiringSoonDays clamps out-of-range values', () {
      expect(
        const UserPreferences(expiringSoonDays: 0).effectiveExpiringSoonDays,
        1,
      );
      expect(
        const UserPreferences(expiringSoonDays: 999).effectiveExpiringSoonDays,
        30,
      );
      expect(
        const UserPreferences(expiringSoonDays: 4).effectiveExpiringSoonDays,
        4,
      );
    });

    group('resolveDefaultInventoryId', () {
      final inventories = [_inventory('a'), _inventory('b')];

      test('returns the configured inventory when it exists', () {
        const prefs = UserPreferences(defaultInventoryId: 'b');
        expect(prefs.resolveDefaultInventoryId(inventories), 'b');
      });

      test('falls back to the first inventory when unset', () {
        expect(
          const UserPreferences().resolveDefaultInventoryId(inventories),
          'a',
        );
      });

      test(
        'falls back to the first inventory when the configured one is gone',
        () {
          const prefs = UserPreferences(defaultInventoryId: 'deleted');
          expect(prefs.resolveDefaultInventoryId(inventories), 'a');
        },
      );

      test('returns null when there are no inventories', () {
        const prefs = UserPreferences(defaultInventoryId: 'b');
        expect(prefs.resolveDefaultInventoryId(const []), isNull);
      });
    });
  });
}
