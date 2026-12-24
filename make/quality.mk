.PHONY: check _run-checks analyze fmt fix test clean locales locale-check locale-clean generate-locales domain-imports shape-sync di-roots web-js
# Code quality commands
check: ## Analyze, check formatting, test and validate translations
	+@CURRENT_HASH=$$($(CHECK_HASH_CMD)); \
	if [ -f .check.sha256 ] && [ "$$CURRENT_HASH" = "$$(cat .check.sha256)" ]; then \
		echo "Code matches cached check. Skipping duplicate checks..."; \
	else \
		python3 scripts/ci/local_ci.py --make-check "$(MAKE)" || exit 1; \
		echo "All checks passed! Caching result..."; \
		$(CHECK_HASH_CMD) > .check.sha256; \
	fi

# Rewrites run before every verifying step, so the hash `check` stores after the
# run covers the exact tree that was analyzed and tested.
_run-checks: fix fmt analyze test locale-check shape-sync di-roots domain-imports web-js

web-js: ## Check hand-written JavaScript under web/**
	@echo "Checking web JavaScript..."
	@python3 scripts/ci/check_web_js.py

shape-sync: deps ## Check shaped artifacts and registry anchors (ADR 0004)
	@echo "Checking shape sync..."
	@dart run scripts/ci/check_shape_sync.dart

di-roots: deps ## Check DI composition roots (#593)
	@echo "Checking DI roots..."
	@dart run scripts/ci/check_di_roots.dart

domain-imports: deps ## Enforce domain and layer boundaries (ADR 0013)
	@echo "Checking domain and layer boundaries..."
	@dart run scripts/ci/check_domain_imports.dart

analyze: deps ## Run static analysis
	@echo "Running Flutter analyze..."
	@flutter analyze --fatal-infos --fatal-warnings --no-pub

fmt: ## Format Dart code
	@echo "Formatting Dart code..."
	@dart format .

fix: deps
	@echo "Fixing Dart code issues..."
	@dart fix --apply

test: deps ## Run the tests the gate selects for the changed files (ADR 0002)
	@echo "Checking for test-relevant changes in local commits or staged changes..."
	@FILES=$$(git --no-pager diff --name-only @{upstream}..HEAD;git --no-pager diff --name-only --staged; git --no-pager diff; git --no-pager ls-files --others --exclude-standard); \
	if echo "$$FILES" | python3 -c "import sys; sys.path.insert(0, 'scripts/ci'); import local_ci; files = [line.strip() for line in sys.stdin if line.strip()]; sys.exit(0 if local_ci.ci_filters(files)['dart'] else 1)"; then \
		if [ -n "$$(git --no-pager diff --name-only; git --no-pager diff --name-only --cached; git --no-pager ls-files --others --exclude-standard)" ]; then \
			echo "Uncommitted changes present; running the full suite."; \
			FORCE_ALL=true SELECTED_FILES=ALL dart run scripts/ci/run_tests.dart || exit 1; \
		else \
			SELECTED=$$(dart run scripts/ci/select_tests.dart | sed -n 's/^files=//p'); \
			if [ -z "$$SELECTED" ]; then \
				echo "make test: the test selection is empty; failing instead of reporting green." >&2; \
				exit 1; \
			fi; \
			echo "Running the selected tests..."; \
			SELECTED_FILES="$$SELECTED" dart run scripts/ci/run_tests.dart || exit 1; \
		fi; \
	else \
		echo "No test-relevant changes detected in local commits or staged changes. Skipping tests."; \
	fi

clean:
	@echo "Cleaning build artifacts..."
	@flutter clean
	@rm .deps-stamp .check.sha256 2>/dev/null || true

locales:
	@echo "Extracting locales..."
	@grep -r -o -E "'.*?'\.tr\(\)" lib/

locale-check: deps ## Check translations
	@echo "Checking localization keys..."
	@dart run scripts/locale/check_localizations.dart

locale-clean: deps
	@echo "Removing unused localization keys..."
	@dart run scripts/locale/remove_unused_locales.dart

generate-locales: deps
	@echo "Generating localization stubs..."
	@dart run scripts/locale/generate_localizations.dart
