# Local E2E testing

Two fast CLI entry points under `./foodsavr e2e` run the app and its browser test
suite end to end, without the manual four-step setup (emulators, build, serve,
Playwright). Both are non-interactive, return deterministic exit codes
(`0` success, `1` setup/runtime failure, `2` usage error), and tear down the
background emulators and web server they started (unless `--no-teardown`).

Prerequisites are the same as [local web](local-web.md) (CI-pinned Flutter, the
Firebase CLI, Node.js, `lsof`), plus Playwright dependencies for the browser
runner (`--install` installs them).

## App CLI (plain syntax): `./foodsavr e2e app`

Launches and operates the FoodSavr app for E2E testing.

```bash
./foodsavr e2e app start     # emulators + clean web build + server, one command
./foodsavr e2e app status    # report state; exit 0 only when fully up (--json for machines)
./foodsavr e2e app seed      # seed the local emulators with demo data
./foodsavr e2e app stop      # stop the web server and emulators
```

`start` uses the dedicated ports from
[`scripts/cli/emulators.py`](../scripts/cli/emulators.py): Firestore **8737**,
Auth **4337**, emulator UI **4077**, and serves `build/web` at
**http://localhost:8738** (`--port` overrides; `--rebuild` forces a clean web
build). When the emulators or the web server are already running they are reused,
not restarted; when startup fails partway, whatever this command started is
stopped again before exiting non-zero.

## Browser runtime CLI: `./foodsavr e2e browser`

Operates the app in a browser, with both plain CLI syntax and the equivalent
Playwright workflow.

```bash
./foodsavr e2e browser open                  # open the served app in the default browser
./foodsavr e2e browser status                # show BASE_URL and emulator hosts
./foodsavr e2e browser playwright            # run ALL specs under test/e2e/
./foodsavr e2e browser playwright auth.spec.ts transfers.spec.ts
./foodsavr e2e browser playwright --project smoke        # only the PR smoke project
./foodsavr e2e browser playwright --project chromium --project mobile-chrome
./foodsavr e2e browser playwright --install              # npm ci + playwright install chromium first
./foodsavr e2e browser playwright --no-teardown          # keep emulators/server running
```

`playwright` runs the full loop: it starts the emulators when they are down,
builds `build/web` when missing, serves it on **8738**, and then runs
`npx playwright test` in `test/e2e/` with `BASE_URL=http://localhost:8738`,
`FIREBASE_AUTH_EMULATOR_HOST=localhost:4337` and
`FIRESTORE_EMULATOR_HOST=localhost:8737` (the defaults the specs use).
`--base-url` points Playwright at another served instance. Spec arguments accept
`tests/auth.spec.ts` or just `auth.spec.ts`; with no arguments every spec under
`test/e2e/tests/` runs, not only the PR smoke spec. The exit code is Playwright's
exit code; processes this command started are torn down afterwards in a
`finally`, so a failing run still cleans up (use `--no-teardown` to keep them).

Projects match [test/e2e/playwright.config.ts](../test/e2e/playwright.config.ts):
`smoke` (the PR gate spec), `chromium` (desktop), and `mobile-chrome` (Pixel 7).
Default is all three, i.e. the CI "full" suite.
