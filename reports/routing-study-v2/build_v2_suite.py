#!/usr/bin/env python3
"""Build and validate the 8-task behavioral hidden test suite for routing-study-v2.

Every hidden test is audited to:
1. Assert observable behavior only (no unstated literals, translation keys,
   widget subclasses, or new private/public symbols).
2. Compile cleanly against the parent commit (except R5_flow_rollback whose
   single required API hook `onRejected` is stated identically in every prompt).
3. Fail on the unpatched parent commit (F2P >= 1, P2P all passing).
4. Pass 100% on the ground-truth reference commit.
"""

import json
import os
import re
import shutil
import subprocess
import tempfile

REPO = "/home/joachim/projects/foodsavr/default"
STUDY_DIR = "/home/joachim/projects/foodsavr/default/reports/routing-study-v2"
HIDDEN_DIR = os.path.join(STUDY_DIR, "hidden_eval")
V1_HIDDEN_DIR = "/home/joachim/projects/foodsavr/default/reports/model-routing-study/hidden_eval"
CACHE_DIR = "/tmp/model-routing-cache"
FLUTTER = "/home/joachim/flutter-3.47.6/bin/flutter"
DART = "/home/joachim/flutter-3.47.6/bin/dart"


def git_out(args):
    return subprocess.check_output(["git", "-C", REPO] + args, text=True).strip()


def git_show(ref, rel):
    return subprocess.check_output(["git", "-C", REPO, "show", f"{ref}:{rel}"], text=True)


def overlay_paths(ref, paths, dest):
    for rel in paths:
        chk = subprocess.run(
            ["git", "-C", REPO, "cat-file", "-e", f"{ref}:{rel}"],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        out_path = os.path.join(dest, rel)
        if chk.returncode == 0:
            os.makedirs(os.path.dirname(out_path), exist_ok=True)
            data = subprocess.check_output(["git", "-C", REPO, "show", f"{ref}:{rel}"])
            with open(out_path, "wb") as f:
                f.write(data)
        elif os.path.exists(out_path):
            os.remove(out_path)


def run_flutter_json_tests(work_dir, test_files):
    p = subprocess.run(
        [FLUTTER, "test", "--no-pub", "--reporter", "json"] + test_files,
        cwd=work_dir, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=240,
    )
    tests = {}
    results = {}
    for line in p.stdout.splitlines():
        line = line.strip()
        if not line.startswith("{"):
            continue
        try:
            ev = json.loads(line)
        except Exception:
            continue
        t = ev.get("type")
        if t == "testStart":
            ti = ev.get("test") or {}
            name = ti.get("name", "")
            if name and not name.startswith("loading ") and not name.endswith("(setUpAll)") and not name.endswith("(tearDownAll)"):
                tests[ti["id"]] = name
        elif t == "testDone":
            if ev.get("hidden"):
                continue
            tid = ev.get("testID")
            if tid in tests:
                results[tests[tid]] = (ev.get("result") == "success" and not ev.get("skipped"))
    return p.returncode, results, p.stdout, p.stderr


def count_analyze_errors(work_dir, paths):
    p = subprocess.run(
        [DART, "analyze"] + paths,
        cwd=work_dir, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=120,
    )
    errs = [
        l.strip() for l in (p.stdout + "\n" + p.stderr).splitlines()
        if l.strip().startswith("error - ") or " • error • " in l
    ]
    return errs


def build_r1_hidden_test():
    """R1_ui_a11y: pure Flutter accessibility guidelines on 5 screens (incl. ProfileView), zero hardcoded tooltip/Profile literals."""
    src = git_show("b365ba90", "test/accessibility/screens_guidelines_test.dart")
    # Add ProfileView import & UserController mock/setup if not already present
    assert "package:foodsavr/views/settings_view.dart" in src
    if "profile_view.dart" not in src:
        src = src.replace(
            "import 'package:foodsavr/views/settings_view.dart';",
            "import 'package:foodsavr/views/profile_view.dart';\nimport 'package:foodsavr/views/settings_view.dart';",
        )
    # Add profile to _Screen enum
    src = src.replace(
        "enum _Screen { dashboard, productDetail, productForm, settings }",
        "enum _Screen { dashboard, productDetail, productForm, settings, profile }",
    )
    # Add _Screen.profile to home()
    src = src.replace(
        "_Screen.settings => const SettingsView(),",
        "_Screen.settings => const SettingsView(),\n    _Screen.profile => const ProfileView(),",
    )
    # Replace leaked literal assertions in rendered() with pure widget-presence checks!
    old_rendered = """  Finder rendered(_Screen screen) => switch (screen) {
    _Screen.dashboard => find.text('Product soon'),
    _Screen.productDetail => find.byTooltip('Delete product'),
    _Screen.productForm => find.byTooltip('Increase quantity'),
    _Screen.settings => find.text('Profile'),
  };"""
    new_rendered = """  Finder rendered(_Screen screen) => switch (screen) {
    _Screen.dashboard => find.text('Product soon'),
    _Screen.productDetail => find.byType(ProductDetailView),
    _Screen.productForm => find.byIcon(Icons.add),
    _Screen.settings => find.byType(SettingsView),
    _Screen.profile => find.byType(ProfileView),
  };"""
    assert old_rendered in src, "R1 rendered() pattern mismatch"
    src = src.replace(old_rendered, new_rendered)
    out = os.path.join(HIDDEN_DIR, "R1_screens_guidelines_test.dart")
    with open(out, "w") as f:
        f.write(src)
    return out


def build_r4_hidden_test():
    """R4_flow_recovery: rewrite shopping recovery tests to assert pure behavior (no hardcoded error copy or dialog wording)."""
    src = git_show("9ec70706", "test/views/collection_detail_shopping_actions_test.dart")

    old_block = """  testWidgets('a failed duplicate leaves no stray copy', (tester) async {
    when(
      () => collections.addProductToCollection('inv-1', any()),
    ).thenAnswer((_) async => throw StateError('rejected'));
    await pumpList(tester);

    await tester.tap(find.byType(PopupMenuButton<String>).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Duplicate'));
    await tester.pumpAndSettle();

    expect(repository.added, hasLength(1));
    expect(repository.products.map((p) => p.id), ['milk']);
    expect(find.textContaining('Could not duplicate'), findsOneWidget);
  });

  testWidgets('re-adding a deleted product offers to create it again', (
    tester,
  ) async {
    await history.record(userId, [
      milk.copyWith(id: 'gone', name: 'Eggs', nonExpiringQuantity: 6),
    ], PurchaseSource.manual);
    when(() => collections.addProductToCollection('shop-1', any())).thenAnswer((
      invocation,
    ) async {
      members = [...members, invocation.positionalArguments[1] as String];
    });
    await pumpList(tester);

    await tester.tap(find.text('Re-add'));
    await tester.pumpAndSettle();
    expect(find.text('Create Eggs again with quantity 6?'), findsOneWidget);
    expect(repository.added, isEmpty);
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();

    expect(repository.added.single.name, 'Eggs');
    expect(repository.added.single.quantity, 6);
    expect(members, ['milk', repository.added.single.id]);
  });

  for (final menu in ['popup', 'long-press']) {
    testWidgets('a failed delete from the $menu menu is reported', (
      tester,
    ) async {
      repository.deleteError = StateError('rejected');
      await pumpList(tester);

      if (menu == 'popup') {
        await tester.tap(find.byType(PopupMenuButton<String>).last);
      } else {
        await tester.longPress(find.text('Milk').first);
      }
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();

      expect(find.text('Something went wrong'), findsOneWidget);
      expect(
        tester.widget<Checkbox>(find.byType(Checkbox)).onChanged,
        isNotNull,
      );
    });
  }"""

    new_block = """  testWidgets('a failed duplicate leaves no stray copy', (tester) async {
    when(
      () => collections.addProductToCollection('inv-1', any()),
    ).thenAnswer((_) async => throw StateError('rejected'));
    await pumpList(tester);

    await tester.tap(find.byType(PopupMenuButton<String>).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Duplicate'));
    await tester.pumpAndSettle();

    expect(repository.added, hasLength(1));
    expect(repository.products.map((p) => p.id), ['milk']);
    expect(find.byType(SnackBar), findsOneWidget);
  });

  testWidgets('re-adding a deleted product offers to create it again', (
    tester,
  ) async {
    await history.record(userId, [
      milk.copyWith(id: 'gone', name: 'Eggs', nonExpiringQuantity: 6),
    ], PurchaseSource.manual);
    when(() => collections.addProductToCollection('shop-1', any())).thenAnswer((
      invocation,
    ) async {
      members = [...members, invocation.positionalArguments[1] as String];
    });
    await pumpList(tester);

    await tester.tap(find.text('Re-add'));
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    expect(dialog, findsOneWidget);
    expect(repository.added, isEmpty);
    final confirmButtons = find.descendant(
      of: dialog,
      matching: find.byWidgetPredicate(
        (w) => w is ButtonStyleButton,
      ),
    );
    expect(confirmButtons, findsAtLeastNWidgets(2));
    await tester.tap(confirmButtons.last);
    await tester.pumpAndSettle();

    expect(repository.added.single.name, 'Eggs');
    expect(repository.added.single.quantity, 6);
    expect(members, ['milk', repository.added.single.id]);
  });

  for (final menu in ['popup', 'long-press']) {
    testWidgets('a failed delete from the $menu menu is reported', (
      tester,
    ) async {
      repository.deleteError = StateError('rejected');
      await pumpList(tester);

      if (menu == 'popup') {
        await tester.tap(find.byType(PopupMenuButton<String>).last);
      } else {
        await tester.longPress(find.text('Milk').first);
      }
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();

      expect(find.byType(SnackBar), findsOneWidget);
      expect(
        tester.widget<Checkbox>(find.byType(Checkbox)).onChanged,
        isNotNull,
      );
    });
  }"""

    assert old_block in src, "R4 block mismatch"
    src = src.replace(old_block, new_block)
    out = os.path.join(HIDDEN_DIR, "R4_collection_detail_shopping_actions_test.dart")
    with open(out, "w") as f:
        f.write(src)
    return out


def build_r6_hidden_tests():
    """R6_data_tx: behavioral staged-write test + behavioral dangling-IDs delete sheet test (no FilledButton coupling)."""
    tx_dst = os.path.join(HIDDEN_DIR, "R6_collection_repository_offline_fallback_test.dart")
    shutil.copy2(
        os.path.join(V1_HIDDEN_DIR, "T7_collection_repository_offline_fallback_test.dart"),
        tx_dst,
    )
    src = git_show("45ff0b7b", "test/views/adaptive_collections_test.dart")
    old_block = """    final sheet = find.byType(DeleteCollectionSheet);
    expect(
      find.descendant(of: sheet, matching: find.byType(OutlinedButton)),
      findsNothing,
    );
    expect(
      find.descendant(of: sheet, matching: find.byType(FilledButton)),
      findsOneWidget,
    );
    await tester.tap(
      find.descendant(of: sheet, matching: find.byType(FilledButton)),
    );"""
    new_block = """    final sheet = find.byType(DeleteCollectionSheet);
    expect(sheet, findsOneWidget);
    expect(tester.widget<DeleteCollectionSheet>(sheet).productCount, 0);
    final actionButtons = find.descendant(
      of: sheet,
      matching: find.byWidgetPredicate(
        (w) => w is ButtonStyleButton && w is! TextButton,
      ),
    );
    expect(actionButtons, findsOneWidget);
    await tester.tap(actionButtons.first);"""
    assert old_block in src, "R6 adaptive_collections_test block mismatch"
    src = src.replace(old_block, new_block)
    sheet_dst = os.path.join(HIDDEN_DIR, "R6_adaptive_collections_test.dart")
    with open(sheet_dst, "w") as f:
        f.write(src)
    return tx_dst, sheet_dst


def build_r7_hidden_tests():
    """R7_auth_retry: pure behavioral auth view & auth service tests (zero hardcoded new error copy or reason strings)."""
    # 1. AuthService behavioral test
    svc_src = git_show("66b14ce2", "test/services/auth_service_test.dart")
    old_svc = """    test(
      'an App Check rejection is reported apart from auth failures',
      () async {
        when(() => mockFirebaseAuth.signInAnonymously()).thenThrow(
          FirebaseAuthException(code: 'firebase-app-check-token-is-invalid.'),
        );

        await expectLater(
          authService.signInAsGuest(),
          throwsAuthCode('firebase-app-check-token-is-invalid.'),
        );

        final report = verify(
          () => errorReporter.recordError(
            captureAny(),
            any(),
            reason: 'App Check',
          ),
        ).captured.single;
        expect(report.toString(), contains('App Check rejected Guest sign-in'));
        verifyNoMoreInteractions(errorReporter);
      },
    );

    test('a rejected guest sign-in is reported as a sign-in failure', () async {
      when(
        () => mockFirebaseAuth.signInAnonymously(),
      ).thenThrow(FirebaseAuthException(code: 'internal-error'));

      await expectLater(
        authService.signInAsGuest(),
        throwsAuthCode('internal-error'),
      );

      verify(
        () => errorReporter.recordError(any(), any(), reason: 'Guest sign-in'),
      ).called(1);
      verifyNoMoreInteractions(errorReporter);
    });"""

    new_svc = """    test(
      'an App Check rejection is reported apart from auth failures',
      () async {
        when(() => mockFirebaseAuth.signInAnonymously()).thenThrow(
          FirebaseAuthException(code: 'firebase-app-check-token-is-invalid.'),
        );

        await expectLater(
          authService.signInAsGuest(),
          throwsAuthCode('firebase-app-check-token-is-invalid.'),
        );

        final appCheckCall = verify(
          () => errorReporter.recordError(
            captureAny(),
            any(),
            reason: captureAny(named: 'reason'),
          ),
        ).captured;
        final appCheckCombined = '${appCheckCall[0]} ${appCheckCall[1]}'.toLowerCase();
        expect(appCheckCombined, contains('app check'));

        reset(errorReporter);
        when(
          () => errorReporter.recordError(any(), any(), reason: any(named: 'reason')),
        ).thenAnswer((_) async {});
        when(
          () => mockFirebaseAuth.signInAnonymously(),
        ).thenThrow(FirebaseAuthException(code: 'internal-error'));

        await expectLater(
          authService.signInAsGuest(),
          throwsAuthCode('internal-error'),
        );

        final genericCall = verify(
          () => errorReporter.recordError(
            captureAny(),
            any(),
            reason: captureAny(named: 'reason'),
          ),
        ).captured;
        expect(genericCall[1], isNot(equals(appCheckCall[1])));
      },
    );

    test('a rejected guest sign-in is reported as a sign-in failure', () async {
      when(
        () => mockFirebaseAuth.signInAnonymously(),
      ).thenThrow(FirebaseAuthException(code: 'internal-error'));

      await expectLater(
        authService.signInAsGuest(),
        throwsAuthCode('internal-error'),
      );

      verify(
        () => errorReporter.recordError(
          any(),
          any(),
          reason: any(named: 'reason'),
        ),
      ).called(1);
      verifyNoMoreInteractions(errorReporter);
    });"""
    assert old_svc in svc_src, "R7 auth_service_test block mismatch"
    svc_src = svc_src.replace(old_svc, new_svc)
    svc_dst = os.path.join(HIDDEN_DIR, "R7_auth_service_test.dart")
    with open(svc_dst, "w") as f:
        f.write(svc_src)

    # 2. AuthView / LandingPageView behavioral test
    view_src = git_show("66b14ce2", "test/views/auth_view_test.dart")
    old_view_start = view_src.index("  for (final (name, code, message) in [")
    old_view_end = view_src.index("  for (final width in [390.0, 1280.0]) {")

    new_view_mid = """  Finder findRetryButton() => find.ancestor(
    of: find.byWidgetPredicate((w) {
      if (w is! Text) return false;
      final t = (w.data ?? w.textSpan?.toPlainText() ?? '').toLowerCase();
      return t.contains('try again') || t.contains('retry');
    }),
    matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
  );

  List<String> visibleTexts(WidgetTester tester) => tester
      .widgetList<Text>(find.byType(Text))
      .map((t) => (t.data ?? t.textSpan?.toPlainText() ?? '').trim())
      .where((s) => s.isNotEmpty)
      .toList();

  testWidgets(
    'landing guest sign-in failures stay on screen with distinct messages and retry',
    (tester) async {
      final capturedMessages = <String, Set<String>>{};

      for (final code in [
        'operation-not-allowed',
        'internal-error',
        'firebase-app-check-token-is-invalid.',
      ]) {
        final attempt = Completer<UserCredential>();
        when(() => authService.signInAsGuest()).thenAnswer((_) => attempt.future);
        await pumpView(tester, const LandingPageView());
        final baselineTexts = visibleTexts(tester).toSet();

        await tester.tap(guestButton);
        await tester.pump();
        expect(find.byType(CircularProgressIndicator), findsOneWidget);

        attempt.completeError(FirebaseAuthException(code: code));
        await tester.pumpAndSettle();

        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.text('page /dashboard'), findsNothing);
        // Must stay on screen (not just a transient SnackBar)
        expect(find.byType(SnackBar), findsNothing);

        final afterTexts = visibleTexts(tester).toSet().difference(baselineTexts);
        expect(afterTexts, isNotEmpty, reason: 'Expected visible inline error for $code');

        // A rebuild must not discard the error.
        tester.view.physicalSize = const Size(900, 1900);
        await tester.pumpAndSettle();
        final afterResizeTexts = visibleTexts(tester).toSet().difference(baselineTexts);
        expect(
          afterResizeTexts.intersection(afterTexts),
          isNotEmpty,
          reason: 'Inline error for $code disappeared after rebuild',
        );
        capturedMessages[code] = afterResizeTexts;

        final retry = findRetryButton();
        expect(retry, findsOneWidget, reason: 'Expected retry button for $code');
        when(
          () => authService.signInAsGuest(),
        ).thenAnswer((_) async => _MockUserCredential());
        await tester.tap(retry);
        await tester.pumpAndSettle();
        expect(find.text('page /dashboard'), findsOneWidget);
      }

      // App Check and disabled-provider errors must be distinct from generic guest error.
      expect(
        capturedMessages['firebase-app-check-token-is-invalid.'],
        isNot(equals(capturedMessages['internal-error'])),
      );
      expect(
        capturedMessages['operation-not-allowed'],
        isNot(equals(capturedMessages['internal-error'])),
      );
    },
  );

  testWidgets('a failed email sign-in shows an error and retries', (
    tester,
  ) async {
    when(
      () => authService.signIn(email: 'a@b.com', password: 'password123'),
    ).thenAnswer((_) => Future.error(Exception('offline')));
    await pumpView(tester, const AuthView());

    await tester.enterText(find.byType(TextFormField).first, 'a@b.com');
    await tester.enterText(find.byType(TextFormField).last, 'password123');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Login'));
    await tester.pumpAndSettle();

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(
      find.descendant(of: find.byType(AuthStatusMessages), matching: find.byType(Text)),
      findsWidgets,
    );

    final retry = findRetryButton();
    expect(retry, findsOneWidget);
    await tester.tap(retry);
    await tester.pumpAndSettle();

    verify(
      () => authService.signIn(email: 'a@b.com', password: 'password123'),
    ).called(2);
  });

  for (final (button, serviceCall) in [
    ('Continue with Google', (_MockAuthService s) => s.signInWithGoogle()),
    ('Continue with Facebook', (_MockAuthService s) => s.signInWithFacebook()),
  ]) {
    testWidgets('login: $button shows an error and retries', (tester) async {
      when(() => serviceCall(authService)).thenAnswer(
        (_) =>
            Future.error(FirebaseAuthException(code: 'operation-not-allowed')),
      );
      await pumpView(tester, const AuthView());

      await tester.tap(find.text(button));
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(AuthStatusMessages),
          matching: find.byType(Text),
        ),
        findsWidgets,
      );
      expect(find.byType(CircularProgressIndicator), findsNothing);

      final retry = findRetryButton();
      expect(retry, findsOneWidget);
      await tester.tap(retry);
      await tester.pumpAndSettle();
      verify(() => serviceCall(authService)).called(2);
    });
  }

  testWidgets('a password reset message offers no retry', (tester) async {
    when(
      () => authService.sendPasswordResetEmail('a@b.com'),
    ).thenAnswer((_) => Future.error(Exception('offline')));
    await pumpView(tester, const AuthView());

    await tester.enterText(find.byType(TextFormField).first, 'a@b.com');
    await tester.tap(find.text('Forgot Password?'));
    await tester.pumpAndSettle();

    expect(
      find.descendant(of: find.byType(AuthStatusMessages), matching: find.byType(Text)),
      findsWidgets,
    );
    expect(findRetryButton(), findsNothing);
  });

"""
    view_src = view_src[:old_view_start] + new_view_mid + view_src[old_view_end:]
    view_dst = os.path.join(HIDDEN_DIR, "R7_auth_view_test.dart")
    with open(view_dst, "w") as f:
        f.write(view_src)
    return svc_dst, view_dst


def build_r8_hidden_test():
    """R8_router_auth: pure behavioral router test with ZERO NotFoundView import or hardcoded UI copy."""
    src = git_show("097cde97", "test/router_auth_flow_test.dart")
    src = src.replace("import 'package:foodsavr/views/not_found_view.dart';\n", "")

    old_not_found = """      testWidgets('an unknown path shows not-found with a way home, $who', (
        tester,
      ) async {
        if (signedIn) authService.signInForTest('uid-123');
        router.go('/does-not-exist');
        await pumpRouterApp(tester);

        expect(find.byType(NotFoundView), findsOneWidget);
        expect(location(), '/does-not-exist');
        expect(find.text('Page not found'), findsOneWidget);

        await tester.tap(find.text('Go to the home page'));
        await tester.pumpAndSettle();
        expect(find.byType(home), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      });"""

    new_not_found = """      testWidgets('an unknown path shows not-found with a way home, $who', (
        tester,
      ) async {
        if (signedIn) authService.signInForTest('uid-123');
        router.go('/does-not-exist');
        await pumpRouterApp(tester);

        expect(location(), '/does-not-exist');
        expect(find.byType(DashboardView), findsNothing);
        expect(find.byType(LandingPageView), findsNothing);
        expect(find.byType(AuthView), findsNothing);

        final homeButtons = find.byWidgetPredicate((w) => w is ButtonStyleButton);
        expect(homeButtons, findsAtLeastNWidgets(1));
        await tester.tap(homeButtons.first);
        await tester.pumpAndSettle();
        expect(find.byType(home), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      });"""
    assert old_not_found in src, "R8 not-found block mismatch"
    src = src.replace(old_not_found, new_not_found)

    # Also relax standalone scrim key check in deep-linked legal modal test to pure observable behavior
    src = src.replace(
        """        expect(
          find.byKey(const ValueKey('url_modal_standalone_scrim')),
          findsNothing,
        );\n""",
        "",
    )
    out = os.path.join(HIDDEN_DIR, "R8_router_auth_flow_test.dart")
    with open(out, "w") as f:
        f.write(src)
    return out


def main():
    os.makedirs(HIDDEN_DIR, exist_ok=True)
    r1_test = build_r1_hidden_test()
    r4_test = build_r4_hidden_test()
    r6_tx, r6_sheet = build_r6_hidden_tests()
    r7_svc, r7_view = build_r7_hidden_tests()
    r8_test = build_r8_hidden_test()

    task_specs = [
        {
            "id": "R1_ui_a11y", "area": "ui", "short": "b365ba90",
            "custom_hidden_map": {
                "test/accessibility/screens_guidelines_test.dart": r1_test,
            },
            "test_paths": ["test/accessibility/screens_guidelines_test.dart"],
            "test_files": ["test/accessibility/screens_guidelines_test.dart"],
        },
        {
            "id": "R2_ui_narrow_2x", "area": "ui", "short": "9500dc87",
            "custom_hidden_map": {},
            "test_paths": ["test/views/dashboard_view_test.dart"],
            "test_files": ["test/views/dashboard_view_test.dart"],
        },
        {
            "id": "R3_ui_expanded_2x", "area": "ui", "short": "53e20c08",
            "custom_hidden_map": {},
            "test_paths": ["test/views/adaptive_dashboard_test.dart"],
            "test_files": ["test/views/adaptive_dashboard_test.dart"],
        },
        {
            "id": "R4_flow_recovery", "area": "flow", "short": "9ec70706",
            "custom_hidden_map": {
                "test/views/collection_detail_shopping_actions_test.dart": r4_test,
            },
            "test_paths": [
                "test/support/fake_product_repository.dart",
                "test/views/collection_detail_shopping_actions_test.dart",
            ],
            "test_files": ["test/views/collection_detail_shopping_actions_test.dart"],
        },
        {
            "id": "R5_flow_rollback", "area": "flow", "short": "82f60611",
            "custom_hidden_map": {},
            "test_paths": [
                "test/services/sync_status_test.dart",
                "test/views/collection_detail_shopping_actions_test.dart",
            ],
            "test_files": [
                "test/services/sync_status_test.dart",
                "test/views/collection_detail_shopping_actions_test.dart",
            ],
        },
        {
            "id": "R6_data_tx", "area": "data", "short": "45ff0b7b",
            "custom_hidden_map": {
                "test/repositories/collection_repository_offline_fallback_test.dart": r6_tx,
                "test/views/adaptive_collections_test.dart": r6_sheet,
            },
            "test_paths": [
                "test/repositories/collection_repository_offline_fallback_test.dart",
                "test/views/adaptive_collections_test.dart",
            ],
            "test_files": [
                "test/repositories/collection_repository_offline_fallback_test.dart",
                "test/views/adaptive_collections_test.dart",
            ],
        },
        {
            "id": "R7_auth_retry", "area": "auth", "short": "66b14ce2",
            "custom_hidden_map": {
                "test/services/auth_service_test.dart": r7_svc,
                "test/views/auth_view_test.dart": r7_view,
            },
            "test_paths": [
                "test/services/auth_service_test.dart",
                "test/views/auth_view_test.dart",
            ],
            "test_files": [
                "test/services/auth_service_test.dart",
                "test/views/auth_view_test.dart",
            ],
        },
        {
            "id": "R8_router_auth", "area": "auth", "short": "097cde97",
            "custom_hidden_map": {
                "test/router_auth_flow_test.dart": r8_test,
            },
            "test_paths": ["test/router_auth_flow_test.dart"],
            "test_files": ["test/router_auth_flow_test.dart"],
        },
    ]

    manifest = []
    for spec in task_specs:
        tid = spec["id"]
        short_sha = spec["short"]
        full_sha = git_out(["rev-parse", short_sha])
        parent_sha = git_out(["rev-parse", f"{full_sha}^"])
        subject = git_out(["show", "-s", "--format=%s", full_sha])
        changed = git_out(["diff-tree", "--no-commit-id", "--name-only", "-r", full_sha]).splitlines()
        code_files = [p for p in changed if p.startswith(("lib/", "assets/translations/"))]
        lib_files = [p for p in changed if p.startswith("lib/")]
        numstat = git_out(["diff-tree", "--no-commit-id", "--numstat", "-r", full_sha]).splitlines()
        ref_loc = 0
        for l in numstat:
            parts = l.split("\t")
            if len(parts) == 3 and parts[2] in code_files and parts[0].isdigit() and parts[1].isdigit():
                ref_loc += int(parts[0]) + int(parts[1])

        cache_path = os.path.join(CACHE_DIR, short_sha)
        assert os.path.isdir(cache_path), f"Missing cache dir {cache_path}"

        with tempfile.TemporaryDirectory(prefix=f"val_{tid}_") as d:
            w = os.path.join(d, "w")
            shutil.copytree(cache_path, w, symlinks=True)

            # Overlay hidden tests
            overlay_paths(full_sha, spec["test_paths"], w)
            for rel_dst, src_path in spec["custom_hidden_map"].items():
                dst = os.path.join(w, rel_dst)
                os.makedirs(os.path.dirname(dst), exist_ok=True)
                shutil.copy2(src_path, dst)

            par_an_errs = count_analyze_errors(w, ["lib"] + spec["test_paths"])
            rc_p, res_p, out_p, err_p = run_flutter_json_tests(w, spec["test_files"])

            # Overlay reference code files
            overlay_paths(full_sha, code_files, w)
            ref_an_errs = count_analyze_errors(w, ["lib"] + spec["test_paths"])
            rc_r, res_r, out_r, err_r = run_flutter_json_tests(w, spec["test_files"])

            if rc_r != 0 or ref_an_errs:
                print(f"ERROR {tid}: ref_an_errs={ref_an_errs[:3]} rc_r={rc_r}")
                print("FAILING ON REF:", [k for k, v in res_r.items() if not v][:10])
                print((out_r + "\n" + err_r)[-1500:])
                raise SystemExit(1)

            f2p = sorted([k for k, v in res_r.items() if v and not res_p.get(k, False)])
            p2p = sorted([k for k, v in res_r.items() if v and res_p.get(k, False)])
            assert rc_p != 0 and len(f2p) >= 1, f"{tid} did not fail on parent! rc_p={rc_p}, f2p={len(f2p)}"

            entry = {
                "id": tid,
                "area": spec["area"],
                "kind": "flutter",
                "short": short_sha,
                "sha": full_sha,
                "parent": parent_sha,
                "subject": subject,
                "cache_key": short_sha,
                "code_files": code_files,
                "lib_files": lib_files,
                "test_paths": spec["test_paths"],
                "test_files": spec["test_files"],
                "custom_hidden_test_map": spec["custom_hidden_map"],
                "ref_loc": ref_loc,
                "parent_test_analyze_errors": len(par_an_errs),
                "f2p_tests": f2p,
                "p2p_tests": p2p,
            }
            manifest.append(entry)
            print(
                f"[VALID] {tid:18s} ({spec['area']:4s}) files={len(code_files):2d} ref_loc={ref_loc:3d} "
                f"par_an_err={len(par_an_errs)} | F2P={len(f2p):2d} P2P={len(p2p):2d} | {subject}",
                flush=True,
            )

    out_path = os.path.join(STUDY_DIR, "tasks_manifest.json")
    with open(out_path, "w") as f:
        json.dump(manifest, f, indent=2)
    print(f"\nSaved validated 8-task v2 manifest to {out_path}")


if __name__ == "__main__":
    main()
