#!/usr/bin/env bash
# Build the Android test APK and upload it to Google Drive.
#
# One implementation for .github/workflows/manual-tools.yml (android-drive-test) and the
# manual bypass `./foodsavr deploy android-apk --local`, so the two cannot drift.
#
#   android_drive.sh build    derive native Android config, build the APK
#   android_drive.sh upload   upload it (GOOGLE_DRIVE_FOLDER_ID, GOOGLE_DRIVE_OAUTH_JSON)
#
# Locally existing android/.../google-services.json and assets/.env are kept
# when ANDROID_ENV_B64 is unset. Firebase client options come from
# FIREBASE_DEFINES or the local defines file (scripts/firebase_options.py).
# The build also needs ANDROID_APP_CHECK_DEBUG_TOKEN, a debug token registered
# for the test project's Android app; the app only reads it in non-production
# debug builds so guest sign-in works against enforced App Check.
set -euo pipefail

apk=build/app/outputs/flutter-apk/app-production-debug.apk

case "${1:-}" in
  build)
    : "${ANDROID_APP_CHECK_DEBUG_TOKEN:?Missing ANDROID_APP_CHECK_DEBUG_TOKEN (run scripts/human/firebase/create-android-app-check-token.sh, then store it with scripts/secrets/rotate.py ANDROID_APP_CHECK_DEBUG_TOKEN)}"
    bash scripts/ci/write_android_test_config.sh
    defines_file="$(python3 scripts/firebase_options.py path)"
    build_defines="$(mktemp)"
    trap 'rm -f "$build_defines"' EXIT
    python3 - "$defines_file" "$build_defines" <<'PY'
import os
import sys

sys.path.insert(0, "scripts")
import firebase_options

try:
    firebase_options.merge_android_app_check_token(sys.argv[1], sys.argv[2], os.environ["ANDROID_APP_CHECK_DEBUG_TOKEN"])
except ValueError as error:
    raise SystemExit(f"::error::{error}" if os.environ.get("GITHUB_ACTIONS") == "true" else str(error))
PY
    flutter pub get
    dart run build_runner build --delete-conflicting-outputs
    build_args=(
      --flavor production
      --debug
      "--dart-define-from-file=$build_defines"
    )
    if [ -n "${INTEGRATION_BFF_URL:-}" ]; then
      build_args+=("--dart-define=INTEGRATION_BFF_URL=$INTEGRATION_BFF_URL")
    fi
    flutter build apk "${build_args[@]}"
    ;;
  upload)
    : "${GOOGLE_DRIVE_FOLDER_ID:?Missing GOOGLE_DRIVE_FOLDER_ID}"
    : "${GOOGLE_DRIVE_OAUTH_JSON:?Missing GOOGLE_DRIVE_OAUTH_JSON}"
    python3 scripts/release/upload_drive.py "$apk"
    ;;
  *)
    echo "usage: $0 build|upload" >&2
    exit 2
    ;;
esac
