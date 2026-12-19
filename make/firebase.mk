.PHONY: deploy-firestore-rules publish-remote-config generate-remote-config start-firebase-emulators kill-firebase-emulators view-emulator locale-seed rules-test remote-seed

# Manual bypass: deploy the tracked firestore.rules (ADR 0010) to the Firebase
# project of one environment in deploy/instance.yaml. `make infra-gcp-apply`
# releases the same file through Terraform; the next apply re-releases it.
# Requires a prior `firebase login`.
# Usage: make deploy-firestore-rules ENV=production
FIREBASE_TOOLS ?= firebase-tools@15
deploy-firestore-rules:
	@if [ -z "$(ENV)" ]; then \
		echo "Usage: make deploy-firestore-rules ENV=<environment> (see deploy/instance.yaml)" >&2; \
		exit 1; \
	fi
	@project=$$(cd packages/foodsavr_deploy && dart pub get > /dev/null && \
		dart run bin/levels.dart env --env "$(ENV)" --format dotenv | sed -n "s/^PROJECT_ID='\(.*\)'/\1/p"); \
	if [ -z "$$project" ]; then \
		echo "Environment '$(ENV)' has no Firebase project in deploy/instance.yaml" >&2; \
		exit 1; \
	fi; \
	dir=$$(mktemp -d); \
	trap 'rm -rf "$$dir"' EXIT; \
	cp firestore.rules "$$dir/firestore.rules"; \
	printf '{"firestore":{"rules":"firestore.rules"}}\n' > "$$dir/firebase.json"; \
	echo "Deploying firestore.rules to $$project ($(ENV))..."; \
	(cd "$$dir" && npx -y $(FIREBASE_TOOLS) deploy --only firestore:rules --project "$$project")

# Rewrite deploy/remote-config/{test,production}.json from the feature-module
# catalog. CI fails when those files drift.
generate-remote-config:
	@dart run scripts/infra/generate_remote_config.dart

# Owner-run: add missing module_* Remote Config keys to one environment.
# Dry-run unless APPLY=1. Existing live values stay (ADR 0003).
# Usage: make publish-remote-config ENV=test [APPLY=1]
publish-remote-config:
	@if [ -z "$(ENV)" ]; then \
		echo "Usage: make publish-remote-config ENV=<test|production> [APPLY=1]" >&2; \
		exit 1; \
	fi
	@python3 scripts/infra/publish_remote_config.py $(if $(filter 1 true yes,$(APPLY)),apply,plan) --env "$(ENV)"

# Same emulator ports as .github/actions/start-firebase-emulators/action.yml.
# Ports are deliberately off the Firebase defaults (Auth 9099, Firestore 8080,
# UI 4000) so a stray server on 8080 does not block the emulators. The app reads
# the same numbers from lib/utils/config.dart; keep the three in step.
define START_EMULATORS
set -eu
repo=$$(git rev-parse --show-toplevel)
cd "$$repo"
if [ -L firebase.json ] && [ ! -e firebase.json ]; then
  echo "firebase.json is a broken symlink ($$(readlink firebase.json))." >&2
  echo "Restore the target or remove the link, then retry." >&2
  exit 1
fi
if [ ! -e firebase.json ]; then
  bash "$$repo/scripts/link_local_files.sh" --quiet "$$repo" "$$repo"
fi
if [ -L firebase.json ] && [ ! -e firebase.json ]; then
  echo "firebase.json is a broken symlink ($$(readlink firebase.json))." >&2
  echo "Restore the target or remove the link, then retry." >&2
  exit 1
fi
if [ ! -e firebase.json ]; then
  printf '%s\n' \
    '{' \
    '  "firestore": {' \
    '    "rules": "firestore.rules"' \
    '  },' \
    '  "emulators": {' \
    '    "auth": { "port": 4337 },' \
    '    "firestore": { "port": 8737 },' \
    '    "ui": { "enabled": true, "port": 4077 }' \
    '  }' \
    '}' > firebase.json
  echo "Wrote firebase.json emulator config (Auth 4337, Firestore 8737, UI 4077)."
fi
status=$$(python3 - <<'PY'
import shutil, subprocess, sys
if shutil.which('lsof') is None:
    sys.stderr.write('lsof is required to see which emulator port is in use.\n')
    sys.exit(1)
ports = [(8737, 'Firestore'), (4337, 'Auth'), (4077, 'emulator UI')]
emulators = {'java', 'node', 'firebase'}

def listeners(port):
    proc = subprocess.run(
        ['lsof', '-nP', '-t', '-iTCP:%d' % port, '-sTCP:LISTEN'],
        capture_output=True, text=True,
    )
    rows = []
    seen = set()
    for token in proc.stdout.split():
        if not token.isdigit() or token in seen:
            continue
        seen.add(token)
        ps = subprocess.run(['ps', '-p', token, '-o', 'comm='], capture_output=True, text=True)
        comm = (ps.stdout or '').strip() or 'unknown'
        rows.append((token, comm.rsplit('/', 1)[-1]))
    return rows

def hidden_listen_ports():
    # lsof hides listeners owned by another user or a network namespace
    # (docker-proxy is the case from issue 756). /proc/net/tcp still lists them.
    found_ports = set()
    for path in ('/proc/net/tcp', '/proc/net/tcp6'):
        try:
            fh = open(path)
        except OSError:
            continue
        with fh:
            next(fh, None)
            for line in fh:
                parts = line.split()
                if len(parts) < 4 or parts[3] != '0A':
                    continue
                found_ports.add(int(parts[1].split(':')[1], 16))
    return found_ports

found = {port: listeners(port) for port, _role in ports}
hidden = hidden_listen_ports()
app = found[8737] + found[4337]
foreign = [name for _pid, name in app if name not in emulators]
if found[8737] and found[4337] and not foreign:
    print('already')
    raise SystemExit(0)
lines = []
for port, role in ports:
    rows = found[port]
    if rows:
        for pid, name in rows:
            lines.append('  %s port %s: %s (pid %s)' % (role, port, name, pid))
    elif port in hidden:
        lines.append('  %s port %s: in use, process not visible to this user' % (role, port))
if lines:
    print('busy')
    print('\n'.join(lines))
else:
    print('free')
PY
)
kind=$$(printf '%s\n' "$$status" | awk 'NR==1{print; exit}')
if [ "$$kind" = already ]; then
  echo "Firebase Emulators already running"
  exit 0
fi
if [ "$$kind" = busy ]; then
  echo "Cannot start Firebase emulators. A required port is already in use:" >&2
  printf '%s\n' "$$status" | awk 'NR>1' >&2
  echo "The app connects to Firestore on 8737 and Auth on 4337 (lib/utils/config.dart). dev-chrome does not choose another port." >&2
  echo "Free the port, or stop a previous suite with: make kill-firebase-emulators" >&2
  exit 1
fi
if ! command -v firebase >/dev/null 2>&1; then
  echo "firebase CLI is not on PATH. Install the Firebase CLI (CI uses firebase-tools@15) and retry." >&2
  exit 1
fi
echo "Starting Firebase Emulators..."
env -u LD_LIBRARY_PATH nohup firebase emulators:start --project demo-project > /tmp/firebase-emulators.log 2>&1 &
emu_pid=$$!
ready=0
i=0
while [ "$$i" -lt 120 ]; do
  i=$$((i + 1))
  if lsof -nP -t -iTCP:8737 -sTCP:LISTEN >/dev/null 2>&1 && lsof -nP -t -iTCP:4337 -sTCP:LISTEN >/dev/null 2>&1; then
    ready=1
    break
  fi
  if ! kill -0 "$$emu_pid" 2>/dev/null; then
    echo "Firebase emulator process exited during startup." >&2
    if grep -E -i 'port.*taken|already in use|EADDRINUSE' /tmp/firebase-emulators.log >/dev/null 2>&1; then
      echo "A port was taken while the emulators were starting (Firestore 8737, Auth 4337, UI 4077)." >&2
    fi
    tail -n 20 /tmp/firebase-emulators.log >&2 || true
    exit 1
  fi
  sleep 1
done
if [ "$$ready" -ne 1 ]; then
  echo "Firebase emulators did not become ready within 120s." >&2
  tail -n 20 /tmp/firebase-emulators.log >&2 || true
  kill "$$emu_pid" 2>/dev/null || true
  exit 1
fi
endef
export START_EMULATORS

start-firebase-emulators: ## Start Firebase emulators
	@printenv START_EMULATORS | sh

kill-firebase-emulators: ## Stop Firebase emulators
	@# lsof exits 1 when any one -i selector matches nothing, so its exit status
	@# says "something is not listening", not "nothing is listening". Test the
	@# output instead, or a single leftover listener reads as no emulator at all.
	@pids=$$(lsof -nP -t -i:8737 -i:9177 -i:4337 -i:4077 -sTCP:LISTEN 2>/dev/null || true); \
	if [ -n "$$pids" ]; then \
		echo "Killing Firebase Emulators..."; \
		echo "$$pids" | xargs kill -9; \
	else \
		echo "No Firebase Emulators running"; \
	fi

view-emulator:
	@echo "Opening Firebase Emulator UI in browser..."
	@# Emulator UI port matches the generated firebase.json and the CI action (4077).
	@if [ "$$(uname)" = "Darwin" ]; then \
		open http://localhost:4077; \
	elif [ "$$(uname)" = "Linux" ]; then \
		xdg-open http://localhost:4077; \
	else \
		start http://localhost:4077; \
	fi

locale-seed: start-firebase-emulators
	@echo "Seeding local emulator data using standalone seeder..."
	@dart run scripts/seed_database.dart

rules-test: start-firebase-emulators
	@echo "Running Firestore security rules unit tests..."
	cd firestore-rules && npm ci && npx jest --ci

remote-seed:
	@if [ -z "$(env)" ]; then \
		echo "Error: Provide an environment file (e.g., make seed-remote env=seed-remote-creds.json)"; \
		exit 1; \
	fi
	@echo "Seeding remote database using config: $(env)..."
	@SEED_CONFIG_FILE=$(env) dart run scripts/seed_database.dart
