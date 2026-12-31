# Local web

Run the app in Chrome against the local Firebase emulators with one command.

## Prerequisites

- Flutter **3.47.6**, the version CI pins in [`.github/workflows/_reusable-dart-checks.yml`](../.github/workflows/_reusable-dart-checks.yml). `./foodsavr run deps` checks `flutter` on `PATH` and stops when it does not match. `python3 scripts/ci/local_ci.py --flutter-bin` prints a matching binary when local-ci has installed one.
- The [Firebase CLI](https://firebase.google.com/docs/cli) (`firebase` on `PATH`). CI uses `firebase-tools@15`.
- Google Chrome.
- Node.js, which the Firebase CLI uses, and `lsof`, which the port check uses.

No manual `flutter pub get`, `dart run build_runner`, or `scripts/link_local_files.sh`.

## One command

From a checkout or a fresh worktree:

```bash
./foodsavr run chrome
```

What it does:

1. `./foodsavr run deps` checks the Flutter pin, runs `flutter pub get`, and runs `dart run build_runner build` when a `part` file (`*.g.dart` or `*.freezed.dart`) is missing.
2. `./foodsavr run emulators start` links `firebase.json` from the main worktree when that file exists. Otherwise it writes the same emulator config CI uses: Auth **4337**, Firestore **8737**, UI **4077**, rules from `firestore.rules`.
3. Starts the emulators when those ports are free, then runs `flutter run -d chrome`.

The app uses Auth on 4337 and Firestore on 8737 (`lib/utils/config.dart`). The ports sit off the Firebase defaults on purpose, so a server already on 8080 cannot block the emulators. Both the host and the ports are overridable (`--dart-define=EMULATOR_HOST=...`, `EMULATOR_AUTH_PORT`, `EMULATOR_FIRESTORE_PORT`). Web defaults to `localhost`.

## Golden path: release build + emulators + serve (for E2E)

One command starts the emulators, builds the release web bundle, serves `build/web` on port 8738, and prints the exact Playwright invocation for the E2E suite (#930 item 27; the broader CLI entry points are #696):

```bash
./foodsavr run web
```

What it does, in order:

1. `./foodsavr run deps` (Flutter pin check, `flutter pub get`, `build_runner` when needed).
2. `./foodsavr run emulators start` (Auth 4337, Firestore 8737, UI 4077, same as above).
3. The same release build as `./foodsavr run build web`: `flutter create . --platforms web`, `flutter build web --release`, the per-build stamp from `scripts/web/deploy_web.py stamp`, and the landing config.
4. Serves `build/web` at `http://localhost:8738` (`--port` overrides) and prints the command to run the Playwright suite against that build:

```bash
(cd test/e2e && BASE_URL=http://localhost:8738 \
  FIREBASE_AUTH_EMULATOR_HOST=localhost:4337 \
  FIREBASE_FIRESTORE_EMULATOR_HOST=localhost:8737 \
  npx playwright test --project=smoke)
```

Stop the server with Ctrl-C and the emulators with `./foodsavr run emulators stop`.

## Occupied ports

If 8737, 4337, or the emulator UI port 4077 is already taken, startup names the port and stops. When this user can see the listener, it also names the process and pid. A listener in another network namespace (for example `docker-proxy` on 8737 while 4337 is free) is still reported, without a process name. Free the port, or stop a previous suite with `./foodsavr run emulators stop`, and run `./foodsavr run chrome` again.

When both 8737 and 4337 are already the Firebase emulators (Java or Node), startup leaves them running.

## Harness library path

Some agent shells set `LD_LIBRARY_PATH` to a toolchain that makes the Firebase CLI's Node fail with a `GLIBCXX` error. `./foodsavr run emulators start` clears `LD_LIBRARY_PATH` for the `firebase` process only. To start the CLI yourself:

```bash
env -u LD_LIBRARY_PATH firebase emulators:start --project demo-project
```

## First run on an empty emulator

The first launch can stay on the loading screen. That is not a hang.

Development auto-login signs in `bob@example.com` / `password123`. On an empty Auth emulator that user does not exist yet (`user-not-found`). Seeding then creates the user and stops when `firestore.rules` denies the `roles/admins` write (the comment in `lib/service_locator.dart`). Inventory seeding and the sign-in of that new user run only after that write, so they do not run. Nothing is signed in, and the shell stays on the splash.

Reload the Chrome tab. The test user now exists, auto-login succeeds, and seeding is skipped. Inventory from that first attempt is not filled, because seeding stopped before it. Sign in by hand with `bob@example.com` / `password123` if a reload is not enough.

## End-to-end tests against the local build

`./foodsavr e2e` adds two fast entry points for E2E testing: `./foodsavr e2e app start`
(emulators + web build + server on http://localhost:8738 in one command) and
`./foodsavr e2e browser playwright` (runs any or all `test/e2e/` specs against it).
See [local-e2e.md](local-e2e.md).

## Android emulator and physical devices

On Linux, the Android emulator needs VM acceleration to run at a usable speed: [configure VM acceleration for Android (Linux)](https://developer.android.com/studio/run/emulator-acceleration#vm-linux), with [qemu setup details on the Arch Wiki](https://wiki.archlinux.org/title/QEMU). To run the app on a physical device against the same local emulators instead of an emulator, see [connecting physical devices to your Firebase emulator](https://medium.com/@Toglefritz/connecting-physical-devices-to-your-firebase-emulator-dae629c6d192).
