/// Text-mode CLI and interactive REPL for FoodSavr's core pure-Dart domain
/// logic.
///
/// Can run standalone via `bin/foodsavr.dart` or mount cleanly into a unified
/// `foodsavr` CLI via [FoodSavrAppCommand] (`foodsavr app ...`) or
/// [registerAppCommands] (top-level subcommands).
library;

export 'src/cli_context.dart';
export 'src/cli_io.dart';
export 'src/commands/base_command.dart';
export 'src/commands/catalog_command.dart';
export 'src/commands/history_command.dart';
export 'src/commands/insights_command.dart';
export 'src/commands/intake_command.dart';
export 'src/commands/inventory_command.dart';
export 'src/commands/repl_command.dart';
export 'src/commands/seed_command.dart';
export 'src/commands/shopping_command.dart';
export 'src/commands/status_command.dart';
export 'src/exit_codes.dart';
export 'src/interactive/interactive_session.dart';
export 'src/runner.dart';
export 'src/serializers.dart';
