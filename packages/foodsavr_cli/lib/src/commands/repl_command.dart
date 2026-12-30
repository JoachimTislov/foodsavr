/// Interactive text session command (`repl`).
library;

import '../interactive/interactive_session.dart';
import 'base_command.dart';

/// Callback used by the REPL to dispatch full CLI subcommand tokens.
typedef CliCommandDispatcher = Future<int> Function(List<String> args);

/// Launches the interactive FoodSavr text session.
class ReplCommand extends FoodSavrCommand {
  ReplCommand(super.ctx, this._dispatch);

  final CliCommandDispatcher _dispatch;

  @override
  String get name => 'repl';

  @override
  List<String> get aliases => const ['interactive'];

  @override
  String get description =>
      'Start an interactive text session for browsing and updating FoodSavr.';

  @override
  Future<int> execute() async {
    final session = InteractiveSession(ctx: ctx, dispatch: _dispatch);
    return session.run();
  }
}
