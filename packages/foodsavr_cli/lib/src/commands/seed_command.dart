/// Workspace seeding command (`seed [--force]`).
library;

import '../exit_codes.dart';
import '../serializers.dart';
import 'base_command.dart';

/// Seeds realistic demo catalog, inventory, shopping list, and history data
/// into the active workspace store.
class SeedCommand extends FoodSavrCommand {
  SeedCommand(super.ctx) {
    argParser.addFlag(
      'force',
      abbr: 'f',
      negatable: false,
      help: 'Reset existing workspace data and re-seed demo fixtures.',
    );
  }

  @override
  String get name => 'seed';

  @override
  String get description =>
      'Populate the workspace with realistic demo inventory, catalog, shopping, and history data.';

  @override
  Future<int> execute() async {
    final force = argResults!['force'] as bool;
    final rt = await ctx.runtime();
    final seeded = await rt.seedDemoData(ctx.ownerId, force: force);
    final summary = await rt.getSummary(ctx.ownerId);

    if (ctx.jsonOutput) {
      ctx.writeJson({
        'seeded': seeded,
        'forced': force,
        'summary': workspaceSummaryToJson(summary),
      });
      return CliExitCode.ok;
    }

    if (!seeded) {
      ctx.io.writeln(
        'Workspace already contains data (re-run with --force to reset and re-seed).',
      );
      return CliExitCode.ok;
    }

    ctx.io.writeln(
      'Seeded demo workspace for ${ctx.ownerId.value}: '
      '${summary.catalogCount} catalog items, '
      '${summary.inStockEntryCount} inventory batches, '
      '${summary.uncheckedShoppingCount} shopping items.',
    );
    return CliExitCode.ok;
  }
}
