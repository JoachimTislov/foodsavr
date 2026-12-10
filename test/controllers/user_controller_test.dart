import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/app/domain_migration_coordinator.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/controllers/user_controller.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

class _MockAuthService extends Mock implements IAuthService {}

class _MockUser extends Mock implements User {}

class _MockMigrationCoordinator extends Mock
    implements DomainMigrationCoordinator {}

class _RecordingCoordinator extends Fake implements DomainMigrationCoordinator {
  final owners = <OwnerId>[];

  @override
  Future<void> migrateFor(OwnerId ownerId) async => owners.add(ownerId);
}

void main() {
  late _MockAuthService auth;
  late StreamController<User?> states;
  late _MockUser user;
  late _RecordingCoordinator coordinator;

  setUpAll(() {
    registerFallbackValue(const OwnerId('fallback'));
  });

  setUp(() {
    auth = _MockAuthService();
    states = StreamController<User?>.broadcast();
    user = _MockUser();
    coordinator = _RecordingCoordinator();
    when(() => user.uid).thenReturn('user-1');
    when(() => auth.currentUser).thenReturn(null);
    when(() => auth.authStateChanges).thenAnswer((_) => states.stream);
  });

  tearDown(() async {
    await states.close();
  });

  test('no signed-in user migrates nothing', () {
    UserController(auth, Logger(level: Level.off));
    expect(coordinator.owners, isEmpty);
  });

  test('migrates the initial user once, fire-and-forget', () async {
    when(() => auth.currentUser).thenReturn(user);

    final controller = UserController(
      auth,
      Logger(level: Level.off),
      domainMigration: coordinator,
    );

    // The call is unawaited: the sign-in is never blocked on it.
    expect(controller.user, user);
    await Future<void>.delayed(Duration.zero);
    expect(coordinator.owners, const [OwnerId('user-1')]);
  });

  test('migrates each arriving user and ignores sign-out', () async {
    final controller = UserController(
      auth,
      Logger(level: Level.off),
      domainMigration: coordinator,
    );

    states.add(user);
    final second = _MockUser();
    when(() => second.uid).thenReturn('user-2');
    states.add(second);
    states.add(null);
    await Future<void>.delayed(Duration.zero);

    expect(coordinator.owners, const [OwnerId('user-1'), OwnerId('user-2')]);
    controller.dispose();
  });

  test('without a coordinator sign-in still works', () async {
    final controller = UserController(auth, Logger(level: Level.off));

    states.add(user);
    await Future<void>.delayed(Duration.zero);

    expect(controller.user, user);
    expect(controller.isInitialized, isTrue);
    controller.dispose();
  });

  test('a migrating error never breaks the controller', () async {
    when(() => auth.currentUser).thenReturn(user);
    final failing = _MockMigrationCoordinator();
    when(() => failing.migrateFor(any())).thenThrow(StateError('offline'));

    final controller = UserController(
      auth,
      Logger(level: Level.off),
      domainMigration: failing,
    );

    expect(controller.user, user);
    controller.dispose();
  });
}
