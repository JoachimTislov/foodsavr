#!/usr/bin/env python3
"""Validate T4 custom behavioral test and generate exact F2P/P2P manifests for all 8 tasks."""

import json
import os
import shutil
import subprocess
import tempfile

REPO = "/home/joachim/.t3/worktrees/default/t3-d77c51b3-1542d792b570f20d"
FLUTTER = "/home/joachim/flutter-3.47.6/bin/flutter"
DART = "/home/joachim/flutter-3.47.6/bin/dart"
CACHE_DIR = "/tmp/model-routing-cache"
OUT_DIR = "/home/joachim/projects/foodsavr/default/reports/model-routing-study"
HIDDEN_DIR = os.path.join(OUT_DIR, "hidden_eval")

T4_HIDDEN_TEST = r'''import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/dashboard_controller.dart';
import 'package:foodsavr/controllers/preferences_controller.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_oauth_service.dart';
import 'package:foodsavr/features/third_party_integration/models/connection_model.dart';
import 'package:foodsavr/features/third_party_integration/models/provider_model.dart';
import 'package:foodsavr/features/third_party_integration/oauth_controller.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/interfaces/i_receipt_repository.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/receipt_record.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/barcode_scanner_service.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/views/dashboard_view.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import '../../helpers/in_memory_preferences_repository.dart';
import '../../support/app_flows.dart';
import '../../support/localized_app.dart';

class _Auth extends Mock implements IAuthService {}
class _Products extends Mock implements ProductService {}
class _Collections extends Mock implements CollectionService {}
class _OAuth extends Mock implements IOAuthService {}
class _Receipts extends Mock implements IReceiptRepository {}

void main() {
  setUpAll(() async {
    await setUpLocalizedApp();
  });

  late _Auth auth;
  late _Products products;
  late _Collections collections;
  late _OAuth oauth;
  late _Receipts receipts;
  late int oauthFactoryCalls;

  setUp(() async {
    await getIt.reset();
    oauthFactoryCalls = 0;

    auth = _Auth();
    when(() => auth.authStateChanges).thenAnswer((_) => const Stream.empty());
    when(() => auth.getUserId()).thenReturn('user');

    products = _Products();
    when(() => products.getProducts('user')).thenAnswer((_) async => <Product>[]);
    when(() => products.getExpired('user')).thenAnswer((_) async => <Product>[]);
    when(
      () => products.getExpiringSoon('user', expiringSoonDays: any(named: 'expiringSoonDays')),
    ).thenAnswer((_) async => <Product>[]);

    collections = _Collections();
    when(
      () => collections.getCollectionsForUser('user', type: any(named: 'type')),
    ).thenAnswer((_) async => <Collection>[]);

    receipts = _Receipts();
    when(() => receipts.list('user')).thenAnswer((_) async => <ReceiptRecord>[]);

    oauth = _OAuth();
    when(oauth.getConnections).thenAnswer(
      (_) async => [
        const Connection(
          provider: Provider.coop,
          accessToken: null,
          refreshToken: null,
          idToken: null,
          accessTokenExpiration: null,
        ),
      ],
    );

    final logger = Logger(level: Level.off);
    final prefs = PreferencesController(
      auth,
      InMemoryPreferencesRepository(),
      collections,
      logger,
    );
    final dashboard = DashboardController(auth, products, collections, prefs, receipts, logger);

    getIt
      ..registerSingleton<Logger>(logger)
      ..registerSingleton<IAuthService>(auth)
      ..registerSingleton<ProductService>(products)
      ..registerSingleton<CollectionService>(collections)
      ..registerSingleton<IReceiptRepository>(receipts)
      ..registerSingleton<PreferencesController>(prefs)
      ..registerSingleton<DashboardController>(dashboard)
      ..registerFactory<OAuthController>(() {
        oauthFactoryCalls++;
        return OAuthController(oauth, logger);
      });
    registerAppFlows();
  });

  tearDown(() => getIt.reset());

  testWidgets('DashboardView creates OAuthController once across parent rebuilds and keeps Integrations visible', (tester) async {
    const channel = MethodChannel('plugins.flutter.io/camera');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (_) async => <Object>[]);
    BarcodeScannerService.refreshCameraDetection();
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      BarcodeScannerService.refreshCameraDetection();
    });

    tester.view.physicalSize = const Size(1280, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final tick = ValueNotifier<int>(0);
    addTearDown(tick.dispose);

    await pumpLocalized(
      tester,
      ValueListenableBuilder<int>(
        valueListenable: tick,
        builder: (_, v, _) => Scaffold(
          key: const ValueKey('shell'),
          body: Column(
            children: [
              Text('tick:$v'),
              const Expanded(child: DashboardView()),
            ],
          ),
        ),
      ),
    );

    // Force 3 rebuilds of DashboardView
    for (var i = 1; i <= 3; i++) {
      tick.value = i;
      await tester.pumpAndSettle();
    }

    expect(
      oauthFactoryCalls,
      1,
      reason: 'OAuthController factory must be called once per DashboardEntryPoints state, not on every DashboardView rebuild',
    );
    expect(find.text('Integrations'), findsOneWidget);
  });
}
'''


def git_out(args):
    return subprocess.check_output(["git", "-C", REPO] + args, text=True).strip()


def overlay_paths(ref, paths, dest):
    for rel in paths:
        chk = subprocess.run(["git", "-C", REPO, "cat-file", "-e", f"{ref}:{rel}"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        out_path = os.path.join(dest, rel)
        if chk.returncode == 0:
            os.makedirs(os.path.dirname(out_path), exist_ok=True)
            data = subprocess.check_output(["git", "-C", REPO, "show", f"{ref}:{rel}"])
            with open(out_path, "wb") as f:
                f.write(data)
        else:
            if os.path.exists(out_path):
                os.remove(out_path)


def run_flutter_json_tests(work_dir, test_files):
    p = subprocess.run(
        [FLUTTER, "test", "--no-pub", "--reporter", "json"] + test_files,
        cwd=work_dir, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=180,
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


def run_jest_json_tests(work_dir, port=18093):
    fb_path = os.path.join(work_dir, "firebase.json")
    fb = json.load(open(fb_path)) if os.path.exists(fb_path) else {}
    fb.setdefault("emulators", {})["firestore"] = {"host": "127.0.0.1", "port": port}
    with open(fb_path, "w") as f:
        json.dump(fb, f, indent=2)
    json_out = os.path.join(work_dir, ".jest_out.json")
    if os.path.exists(json_out):
        os.remove(json_out)
    env = os.environ.copy()
    env["FIRESTORE_EMULATOR_HOST"] = f"127.0.0.1:{port}"
    p = subprocess.run(
        [
            "firebase", "emulators:exec", "--only", "firestore",
            "--project", "demo-foodsavr",
            f"npm --prefix firestore-rules test -- --json --outputFile={json_out}",
        ],
        cwd=work_dir, env=env, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=120,
    )
    results = {}
    if os.path.exists(json_out):
        data = json.load(open(json_out))
        for suite in data.get("testResults", []):
            for a in suite.get("assertionResults", []):
                results[a["fullName"]] = (a["status"] == "passed")
        os.remove(json_out)
    return p.returncode, results


def main():
    t4_path = os.path.join(HIDDEN_DIR, "T4_dashboard_integrations_rebuild_test.dart")
    with open(t4_path, "w") as f:
        f.write(T4_HIDDEN_TEST)

    task_specs = [
        ("T1_ui_expanded", "ui", "53e20c08", "flutter", None),
        ("T2_ui_a11y", "ui", "b365ba90", "flutter", None),
        ("T3_perf_coalesce", "perf", "d21cc2d4", "flutter", None),
        ("T4_perf_rebuild", "perf", "38fb1ac2", "flutter", t4_path),
        ("T5_flow_recovery", "flow", "9ec70706", "flutter", None),
        ("T6_flow_rollback", "flow", "82f60611", "flutter", None),
        ("T7_data_tx", "data", "45ff0b7b", "flutter", None),
        ("T8_infra_rules", "data", "6962a19b", "firestore_rules", None),
    ]

    manifest = []
    for tid, area, short_sha, kind, custom_test in task_specs:
        full_sha = git_out(["rev-parse", short_sha])
        parent_sha = git_out(["rev-parse", f"{full_sha}^"])
        subject = git_out(["show", "-s", "--format=%s", full_sha])

        if kind == "firestore_rules":
            cache_path = os.path.join(CACHE_DIR, "T8_infra_rules")
            hidden_test = os.path.join(HIDDEN_DIR, "T8_firestore.rules.test.js")
            ref_rules = os.path.join(HIDDEN_DIR, "T8_ref_firestore.rules")
            with tempfile.TemporaryDirectory(prefix="man_t8_") as d:
                w = os.path.join(d, "w")
                shutil.copytree(cache_path, w, symlinks=True)
                shutil.copy2(hidden_test, os.path.join(w, "firestore-rules/tests/firestore.rules.test.js"))
                rc_p, res_p = run_jest_json_tests(w, port=18094)
                shutil.copy2(ref_rules, os.path.join(w, "firestore.rules"))
                rc_r, res_r = run_jest_json_tests(w, port=18095)
            f2p = sorted([k for k, v in res_r.items() if v and not res_p.get(k, False)])
            p2p = sorted([k for k, v in res_r.items() if v and res_p.get(k, False)])
            assert rc_p != 0 and rc_r == 0 and len(f2p) >= 6
            import difflib
            par_lines = subprocess.check_output(["git", "-C", REPO, "show", f"{parent_sha}:firestore.rules"], text=True).splitlines()
            ref_lines = open(ref_rules).read().splitlines()
            ref_loc = sum(1 for l in difflib.unified_diff(par_lines, ref_lines, n=0) if (l.startswith("+") or l.startswith("-")) and not l.startswith(("+++", "---")))
            entry = {
                "id": tid, "area": area, "kind": kind, "short": short_sha,
                "sha": full_sha, "parent": parent_sha, "subject": "Enforce userCommand schema and owner list access in firestore.rules",
                "cache_key": "T8_infra_rules",
                "code_files": ["firestore.rules"],
                "lib_files": ["firestore.rules"],
                "test_paths": ["firestore-rules/tests/firestore.rules.test.js"],
                "test_files": ["firestore-rules/tests/firestore.rules.test.js"],
                "custom_hidden_test": hidden_test,
                "custom_ref_file": ref_rules,
                "ref_loc": ref_loc,
                "f2p_tests": f2p,
                "p2p_tests": p2p,
            }
        else:
            cache_path = os.path.join(CACHE_DIR, short_sha)
            changed = git_out(["diff-tree", "--no-commit-id", "--name-only", "-r", full_sha]).splitlines()
            code_files = [p for p in changed if p.startswith(("lib/", "assets/translations/"))]
            lib_files = [p for p in changed if p.startswith("lib/")]
            numstat = git_out(["diff-tree", "--no-commit-id", "--numstat", "-r", full_sha]).splitlines()
            ref_loc = 0
            for l in numstat:
                parts = l.split("\t")
                if len(parts) == 3 and parts[2] in code_files and parts[0].isdigit() and parts[1].isdigit():
                    ref_loc += int(parts[0]) + int(parts[1])

            if custom_test:
                test_paths = ["test/widgets/dashboard/dashboard_integrations_rebuild_test.dart"]
                test_files = list(test_paths)
            else:
                test_paths = [p for p in changed if p.startswith("test/")]
                test_files = [p for p in test_paths if p.endswith("_test.dart")]

            with tempfile.TemporaryDirectory(prefix=f"man_{short_sha}_") as d:
                w = os.path.join(d, "w")
                shutil.copytree(cache_path, w, symlinks=True)
                if custom_test:
                    shutil.copy2(custom_test, os.path.join(w, test_files[0]))
                else:
                    overlay_paths(full_sha, test_paths, w)
                rc_p, res_p, out_p, err_p = run_flutter_json_tests(w, test_files)
                overlay_paths(full_sha, code_files, w)
                rc_r, res_r, out_r, err_r = run_flutter_json_tests(w, test_files)
                if rc_r != 0:
                    print(f"ERROR {tid} ref failed:", (out_r + err_r)[-500:])
                assert rc_p != 0 and rc_r == 0, f"{tid} validation failed: rc_p={rc_p}, rc_r={rc_r}"

            f2p = sorted([k for k, v in res_r.items() if v and not res_p.get(k, False)])
            p2p = sorted([k for k, v in res_r.items() if v and res_p.get(k, False)])
            entry = {
                "id": tid, "area": area, "kind": kind, "short": short_sha,
                "sha": full_sha, "parent": parent_sha, "subject": subject,
                "cache_key": short_sha,
                "code_files": code_files,
                "lib_files": lib_files,
                "test_paths": test_paths,
                "test_files": test_files,
                "custom_hidden_test": custom_test,
                "ref_loc": ref_loc,
                "f2p_tests": f2p,
                "p2p_tests": p2p,
            }

        manifest.append(entry)
        print(f"[OK] {tid:18s} ({area:4s}) ref_loc={entry['ref_loc']:3d} | F2P={len(entry['f2p_tests']):2d} P2P={len(entry['p2p_tests']):2d} | {entry['subject']}", flush=True)

    out_path = os.path.join(OUT_DIR, "tasks_manifest.json")
    with open(out_path, "w") as f:
        json.dump(manifest, f, indent=2)
    print(f"\nSaved validated 8-task manifest to {out_path}")


if __name__ == "__main__":
    main()
