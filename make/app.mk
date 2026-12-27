.PHONY: run-dev run-prod build-apk-debug build-apk-release install-dev install-prod dev-chrome-prod dev-chrome widgetbook build-web serve-web watch build bump-version deps
DOTENV_FLAGS := $(shell [ -f .env ] && echo "--dart-define-from-file=.env") $(shell python3 scripts/firebase_options.py flags)
FLUTTER_INSTALL := flutter install
FLUTTER_RUN_CMD := flutter run --no-pub $(DOTENV_FLAGS)
# dev:integration_test is ignored when doing a release build - https://github.com/flutter/flutter/issues/169336
FLUTTER_BUILD_APK_CMD := flutter build apk $(DOTENV_FLAGS)
# Hashes every input the CI dart group selects on (GROUPS["dart"].paths in scripts/ci/local_ci.py):
# all Dart files plus assets, manifests, locks and the gate workflows, so a
# lock-only or asset-only change cannot stay cached green.
CHECK_HASH_CMD := { find lib test packages assets web integration_test test_driver deploy/remote-config specs/registries scripts/ci design/WIDGETS.md pubspec.yaml pubspec.lock analysis_options.yaml .github/workflows/pull-request.yml .github/workflows/_reusable-dart-checks.yml -type f -not -path "*/.dart_tool/*" -not -path "*/node_modules/*" -not -path "*/build/*" 2>/dev/null; find . -name "*.dart" -not -path "./.git/*" -not -path "*/.dart_tool/*" -not -path "*/node_modules/*" -not -path "*/build/*" 2>/dev/null; } | sort -u | xargs sha256sum | sha256sum | awk '{print $$1}'


run-dev: deps start-firebase-emulators ## Run the app with emulators
	@$(FLUTTER_RUN_CMD) --flavor development

run-prod: deps ## Run the production flavor
	@$(FLUTTER_RUN_CMD) --flavor production

build-apk-debug: deps ## Build a debug APK
	@$(FLUTTER_BUILD_APK_CMD) --flavor development --debug

build-apk-release: deps ## Build a release APK
	@$(FLUTTER_BUILD_APK_CMD) --flavor production --release

install-dev:
	@$(FLUTTER_INSTALL) --flavor development

install-prod:
	@$(FLUTTER_INSTALL) --flavor production

dev-chrome-prod: deps
	@$(FLUTTER_RUN_CMD) -d chrome --flavor production

dev-chrome: deps start-firebase-emulators ## Run the app in Chrome with emulators
	@echo "First launch on an empty emulator can stay on the loading screen. Reload the tab once; see doc/local-web.md."
	@$(FLUTTER_RUN_CMD) -d chrome

widgetbook: deps ## Run the Widgetbook catalog in Chrome
	@flutter run -t tool/widgetbook/main.dart -d chrome --dart-define=WIDGETBOOK_CHANNEL=develop --dart-define=WIDGETBOOK_SHA=$$(git rev-parse HEAD)

BASE_HREF ?= /
build-web: deps ## Build the web app
	@echo "Building web (base-href $(BASE_HREF))..."
	@flutter create . --platforms web
	@flutter build web --release --base-href "$(BASE_HREF)" $(shell python3 scripts/firebase_options.py flags)
	@python3 scripts/web/deploy_web.py stamp
	@if [ -d build/web/about ]; then python3 scripts/web/write_landing_config.py build/web/about/config.js; fi

serve-web: build-web ## Serve the web app
	@echo "Serving build/web at http://localhost:8738 ..."
	@cd build/web && python3 -m http.server 8738

# CI pin is the first flutter-version in _reusable-dart-checks.yml (same source as local-ci).
define DEPS_FLUTTER_CHECK
import json, re, shutil, subprocess, sys
from pathlib import Path
pin = Path('.github/workflows/_reusable-dart-checks.yml')
text = pin.read_text(encoding='utf-8')
match = re.search(r'flutter-version:\s*([\d.]+)', text)
pinned = match.group(1) if match else ''
if not pinned:
    sys.exit('make deps: could not read the CI Flutter pin from .github/workflows/_reusable-dart-checks.yml')
flutter = shutil.which('flutter')
if not flutter:
    sys.exit('make deps: flutter is not on PATH. CI pins Flutter %s (%s). Install that SDK and put its bin directory first on PATH.' % (pinned, pin))
actual = ''
try:
    out = subprocess.run([flutter, '--version', '--machine'], capture_output=True, text=True, timeout=180)
    raw = out.stdout or ''
    start = raw.find('{')
    actual = json.loads(raw[start:]).get('frameworkVersion', '') if start >= 0 else ''
except (OSError, json.JSONDecodeError, subprocess.TimeoutExpired):
    actual = ''
if actual != pinned:
    sys.exit('make deps: Flutter %s (%s) does not match the CI pin %s (%s).\nInstall that SDK and put it first on PATH. python3 scripts/ci/local_ci.py --flutter-bin prints a matching binary when one is installed.' % (actual or 'unknown', flutter, pinned, pin))
endef
export DEPS_FLUTTER_CHECK

define DEPS_MISSING_CODE
import re
from pathlib import Path
pat = re.compile('part\\s+[' + chr(39) + chr(34) + ']([^' + chr(39) + chr(34) + ']+\\.(?:g|freezed)\\.dart)[' + chr(39) + chr(34) + ']')
missing = []
for root in (Path('lib'), Path('packages')):
    if not root.is_dir():
        continue
    for path in root.rglob('*.dart'):
        if '.dart_tool' in path.parts or path.name.endswith(('.g.dart', '.freezed.dart')):
            continue
        text = path.read_text(encoding='utf-8', errors='replace')
        for name in pat.findall(text):
            target = path.parent / name
            if not target.exists():
                missing.append(str(target))
if missing:
    print('\n'.join(missing))
endef
export DEPS_MISSING_CODE

deps: ## Check the CI Flutter pin, fetch packages, and generate missing code
	@printenv DEPS_FLUTTER_CHECK | python3
	@$(MAKE) -s .deps-stamp
	@set -e; \
	missing=$$(printenv DEPS_MISSING_CODE | python3); \
	if [ -n "$$missing" ]; then \
		echo "Generated files are missing; running build_runner..."; \
		printf '%s\n' "$$missing"; \
		dart=$$(dirname "$$(command -v flutter)")/dart; \
		"$$dart" run build_runner build --delete-conflicting-outputs; \
	fi

.deps-stamp: pubspec.yaml pubspec.lock
	@echo "Getting dependencies..."
	@flutter pub get > /dev/null
	@touch $@

watch:
	@dart run build_runner watch -d

build:
	@dart run build_runner build --delete-conflicting-outputs

part ?= patch
bump-version: ## Bump the app version: make bump-version part=major|minor|patch [DRY=--dry-run]
	@dart run scripts/version/bump_version.dart $(part) $(DRY)
