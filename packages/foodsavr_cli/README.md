# foodsavr_cli

Pure-Dart text-mode CLI and interactive REPL for running FoodSavr's core app logic without Flutter UI, a browser, an emulator, or Firebase credentials.

## Quick start

Run standalone from the repository root:

```bash
# Instant ephemeral demo workspace (JSON output, agent-friendly)
dart run packages/foodsavr_cli/bin/foodsavr.dart --memory --seed --json status

# Persistent local JSON workspace (default: ~/.local/share/foodsavr/state.json or $FOODSAVR_STORE)
dart run packages/foodsavr_cli/bin/foodsavr.dart --store /tmp/foodsavr.json seed
dart run packages/foodsavr_cli/bin/foodsavr.dart --store /tmp/foodsavr.json inventory list
dart run packages/foodsavr_cli/bin/foodsavr.dart --store /tmp/foodsavr.json insights expiring --days 7

# Interactive text mode (automatically starts when invoked with no args on a TTY)
dart run packages/foodsavr_cli/bin/foodsavr.dart --store /tmp/foodsavr.json
# Or explicitly:
dart run packages/foodsavr_cli/bin/foodsavr.dart --store /tmp/foodsavr.json repl
```

## Global flags

| Flag | Short | Description |
| --- | --- | --- |
| `--json` | `-j` | Emit machine-readable JSON on stdout (including structured error envelopes). |
| `--store <path>` | `-s` | Local JSON state file path (defaults to `$FOODSAVR_STORE` or `~/.local/share/foodsavr/state.json`). |
| `--memory` | | Use an ephemeral in-memory store (no disk I/O). |
| `--seed` | | Seed realistic demo data if the store is empty. |
| `--owner <id>` | `-o` | Scope all reads and writes to an owner ID (default: `local-owner`). |

## Commands

| Command | Subcommands |
| --- | --- |
| `status` | Workspace summary (stock, expiring, shopping, waste, suggestions) |
| `inventory` (`inv`) | `list`, `get`, `add`, `consume`, `discard`, `expiry`, `move`, `delete`, `revert` |
| `shopping` (`shop`) | `list`, `add`, `buy`, `revert-buy`, `remove`, `pending`, `replay-pending` |
| `catalog` (`cat`) | `list`, `add`, `lookup`, `search`, `delete`, `suggest`, `queue`, `review` |
| `shared-catalog` (`sc`) | `list`, `get`, `upsert` |
| `intake` | `parse`, `ingest` |
| `insights` | `expiring`, `waste`, `activity`, `spend` |
| `suggestions` | `shopping`, `shelf-life`, `invalidate` |
| `history` | `list`, `purchase-capture` |
| `domain` | `status`, `pause`, `resume`, `disable` |
| `export` | Export portable owner data (`--json`, `--out <file>`, `--domain <name>`) |
| `erase` | Erase owner data across all domains (`--yes` required) |
| `seed` / `repl` | Populate demo workspace / start interactive text REPL |

## Exit codes

| Code | Meaning |
| --- | --- |
| `0` | Success (or usage shown on non-TTY with no subcommand). |
| `1` | Unexpected runtime or I/O error. |
| `2` | Usage error, invalid flag, or malformed date/number input. |
| `3` | Resource not found (inventory batch, shopping entry, catalog item, operation). |
| `4` | Domain state conflict (for example, writing to a paused or disabled domain). |

## Mounting inside a unified `foodsavr` CLI

`packages/foodsavr_cli` is structured as a reusable Dart library so a companion developer CLI can mount it without duplicating domain logic:

Option 1 — Mount as a dedicated `app` command group (`foodsavr app ...`):

```dart
import 'package:args/command_runner.dart';
import 'package:foodsavr_cli/foodsavr_cli.dart';

final runner = CommandRunner<int>('foodsavr', 'Unified FoodSavr CLI')
  ..addCommand(FoodSavrAppCommand());
```

Option 2 — Mount all app subcommands directly at top level:

```dart
import 'package:args/command_runner.dart';
import 'package:foodsavr_cli/foodsavr_cli.dart';

final runner = CommandRunner<int>('foodsavr', 'Unified FoodSavr CLI');
registerAppCommands(runner);
```

Option 3 — Plug in a custom backend (for example, Firebase/emulator or remote BFF):

```dart
final ctx = FoodSavrCliContext(
  runtimeFactory: (config) async => AppRuntime.custom(...),
);
runner.addCommand(FoodSavrAppCommand(context: ctx));
```
