import 'dart:async';

import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/services/beta_access_service.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/feature_modules.dart';

class _AuthService extends Mock implements IAuthService {}

void main() {
  group('FeatureModuleRegistry beta step', () {
    test('a beta member resolves the module with the remote switch off', () {
      final catalog = bundledCatalog();
      final withBeta = catalog.resolve(
        remoteEnabled: (_) => false,
        betaIncludes: (module) => module.betaGroup == 'catalog_beta',
      );
      expect(withBeta.isEnabled('sharedCatalog'), isTrue);
    });

    test('without the beta group the remote switch decides alone', () {
      final catalog = bundledCatalog();
      final withoutBeta = catalog.resolve(
        remoteEnabled: (_) => false,
        betaIncludes: (_) => false,
      );
      expect(withoutBeta.isEnabled('sharedCatalog'), isFalse);
    });

    test('beta access does not bypass a missing plan', () {
      final catalog = bundledCatalog();
      final withBeta = catalog.resolve(
        remoteEnabled: (_) => false,
        betaIncludes: (_) => true,
        planIncludes: (_) => false,
      );
      expect(withBeta.isEnabled('sharedCatalog'), isFalse);
    });
  });

  group('bundled Remote Config defaults per channel', () {
    test('the shared catalog module is off on every deployed channel', () {
      final catalog = bundledCatalog();
      // Both the test and the production deployment pass production: true;
      // only the local dev run (emulators) passes production: false.
      expect(
        catalog.remoteConfigDefaults(production: true)['module_shared_catalog'],
        isFalse,
      );
    });

    test('a local dev run keeps the prod-off module on for developers', () {
      final catalog = bundledCatalog();
      expect(
        catalog.remoteConfigDefaults(
          production: false,
        )['module_shared_catalog'],
        isTrue,
      );
    });
  });

  group('BetaAccessService', () {
    late FakeFirebaseFirestore firestore;
    late _AuthService auth;
    late BetaAccessService service;

    setUp(() {
      firestore = FakeFirebaseFirestore();
      auth = _AuthService();
      when(() => auth.getUserId()).thenReturn('user-1');
      when(() => auth.authStateChanges).thenAnswer((_) => const Stream.empty());
      when(
        () => auth.currentUser,
      ).thenReturn(null); // no real token refresh in tests
      service = BetaAccessService(auth, firestore, Logger(level: Level.off));
      addTearDown(service.dispose);
    });

    test('a plain user has no beta access', () async {
      await service.reload();
      expect(service.isAdmin, isFalse);
      expect(service.hasAccess('catalog_beta'), isFalse);
    });

    test('an admin has access without a member row', () async {
      await firestore.doc('roles/admins').set({'user-1': true});
      await service.reload();
      expect(service.isAdmin, isTrue);
      expect(service.hasAccess('catalog_beta'), isTrue);
    });

    test('a consumed invite grants the member row and access', () async {
      await firestore.doc('betaInvites/invite-1').set({
        'feature': 'catalog_beta',
        'usedBy': null,
        'createdAt': '2026-12-19T00:00:00Z',
      });
      await service.redeemInvite('invite-1');

      final invite = await firestore.doc('betaInvites/invite-1').get();
      expect(invite.data()?['usedBy'], 'user-1');
      final member = await firestore
          .doc('beta/catalog_beta/members/user-1')
          .get();
      expect(member.exists, isTrue);
      expect(service.hasAccess('catalog_beta'), isTrue);
    });

    test('a used invite cannot be redeemed again', () async {
      await firestore.doc('betaInvites/invite-1').set({
        'feature': 'catalog_beta',
        'usedBy': 'someone-else',
        'createdAt': '2026-12-19T00:00:00Z',
      });
      await expectLater(
        service.redeemInvite('invite-1'),
        throwsA(isA<StateError>()),
      );
      final member = await firestore
          .doc('beta/catalog_beta/members/user-1')
          .get();
      expect(member.exists, isFalse);
    });

    test('a missing invite cannot be redeemed', () async {
      await expectLater(
        service.redeemInvite('missing'),
        throwsA(isA<StateError>()),
      );
    });
  });
}
