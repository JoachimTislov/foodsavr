#!/usr/bin/env bash
# Runs the integration_test/ selection on the emulator. The android-smoke job
# calls this as a single line (the emulator runner executes each script line as
# a separate sh -c invocation) and passes the selection precomputed by the
# "Select tests" step, because dart run select_tests.dart does not run reliably
# inside that per-line shell.
set -euo pipefail

event="${1:-}"
files="${2:-}"

if [ "$event" = workflow_dispatch ] || [ "$files" = ALL ] || [ -z "$files" ]; then
  flutter test integration_test/all_tests.dart --flavor development --no-pub
  exit 0
fi

integration=$(echo "$files" | tr ' ' '\n' | { grep '^integration_test/' || true; } | tr '\n' ' ')
if [ -n "$integration" ]; then
  echo "Running the selected integration tests: $integration"
  flutter test $integration --flavor development --no-pub
else
  echo "No integration_test/ files in this selection; nothing to run on the emulator."
fi
