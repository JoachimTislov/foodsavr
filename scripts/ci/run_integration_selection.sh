#!/usr/bin/env bash
# Runs the integration_test/ selection on the emulator, matching what the Dart
# job selected for this head. The android-smoke job calls this as a single
# line because the emulator runner executes each script line separately, so
# any multi-line shell logic lives here, not in the workflow.
set -euo pipefail

event="${1:-}"

if [ "$event" = workflow_dispatch ]; then
  flutter test integration_test/all_tests.dart --flavor development --no-pub
  exit 0
fi

dart run scripts/ci/select_tests.dart > selection.txt
files=$(grep '^files=' selection.txt | cut -d= -f2-)
integration=$(echo "$files" | tr ' ' '\n' | grep '^integration_test/' | tr '\n' ' ')

if [ "$files" = ALL ]; then
  flutter test integration_test/all_tests.dart --flavor development --no-pub
elif [ -n "$integration" ]; then
  echo "Running the selected integration tests: $integration"
  flutter test $integration --flavor development --no-pub
else
  echo "No integration_test/ files in this selection; nothing to run on the emulator."
fi
