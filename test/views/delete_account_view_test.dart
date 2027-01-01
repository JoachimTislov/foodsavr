import 'package:easy_localization/easy_localization.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/user_controller.dart';
import 'package:foodsavr/views/delete_account_view.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_translation_loader.dart';

class _MockUserController extends Mock
    with ChangeNotifier
    implements UserController {}

class _MockUser extends Mock implements User {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  EasyLocalization.logger.enableBuildModes = [];
  EasyLocalization.logger.enableLevels = [];

  late _MockUserController controller;
  late _MockUser user;
  late TestTranslationLoader translations;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    translations = TestTranslationLoader();
    controller = _MockUserController();
    user = _MockUser();
    when(() => user.uid).thenReturn('uid-1');
    when(() => user.isAnonymous).thenReturn(false);
    when(() => controller.user).thenReturn(user);
    when(() => controller.isInitialized).thenReturn(true);
    when(() => controller.isLoading).thenReturn(false);
    when(() => controller.errorMessage).thenReturn(null);
    when(() => controller.deletionRequiresPassword).thenReturn(false);
  });

  Future<void> pumpView(WidgetTester tester) async {
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('en')],
        path: 'assets/translations',
        assetLoader: translations,
        fallbackLocale: const Locale('en'),
        child: Builder(
          builder: (context) => MaterialApp(
            localizationsDelegates: context.localizationDelegates,
            supportedLocales: context.supportedLocales,
            home: Scaffold(body: DeleteAccountView(controller: controller)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> confirmDeletion(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(FilledButton, 'Delete Account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Yes, Delete Account'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'password account shows the password field on the first attempt and '
    'deletes in a single confirmed tap',
    (tester) async {
      when(() => controller.deletionRequiresPassword).thenReturn(true);
      when(
        () => controller.deleteAccount(password: any(named: 'password')),
      ).thenAnswer((_) async => true);

      await pumpView(tester);

      // The password is asked up front, so no requires-recent-login round
      // trip forces a second click.
      expect(find.byType(TextField), findsOneWidget);
      final deleteButton = find.widgetWithText(FilledButton, 'Delete Account');
      expect(tester.widget<FilledButton>(deleteButton).onPressed, isNull);

      await tester.enterText(find.byType(TextField), 'test-input-value');
      await tester.pump();
      expect(tester.widget<FilledButton>(deleteButton).onPressed, isNotNull);

      await confirmDeletion(tester);

      verify(
        () => controller.deleteAccount(password: 'test-input-value'),
      ).called(1);
      expect(find.text('Your account was deleted.'), findsOneWidget);
    },
  );

  testWidgets(
    'OAuth account deletes in a single attempt without a password field',
    (tester) async {
      when(
        () => controller.deleteAccount(password: any(named: 'password')),
      ).thenAnswer((_) async => true);

      await pumpView(tester);

      expect(find.byType(TextField), findsNothing);
      await confirmDeletion(tester);

      verify(() => controller.deleteAccount(password: null)).called(1);
      expect(find.text('Your account was deleted.'), findsOneWidget);
    },
  );

  testWidgets('cancelling the confirmation aborts without deleting', (
    tester,
  ) async {
    when(
      () => controller.deleteAccount(password: any(named: 'password')),
    ).thenAnswer((_) async => true);

    await pumpView(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete Account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    verifyNever(
      () => controller.deleteAccount(password: any(named: 'password')),
    );
    expect(find.text('Your account was deleted.'), findsNothing);
  });

  testWidgets(
    'a failed first attempt shows the error and does not mark the account deleted',
    (tester) async {
      when(
        () => controller.deleteAccount(password: any(named: 'password')),
      ).thenAnswer((_) async => false);
      when(
        () => controller.errorMessage,
      ).thenReturn('Wrong password provided for that user.');

      await pumpView(tester);
      await confirmDeletion(tester);

      verify(() => controller.deleteAccount(password: null)).called(1);
      expect(
        find.text('Wrong password provided for that user.'),
        findsOneWidget,
      );
      expect(find.text('Your account was deleted.'), findsNothing);
    },
  );
}
