/// Shared runtime configuration, formatting, and lazy [AppRuntime] access for
/// FoodSavr text CLI commands.
library;

import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:clock/clock.dart';
import 'package:contracts/ids.dart';
import 'package:domain/local.dart';
import 'package:path/path.dart' as p;

import 'cli_io.dart';

/// Immutable configuration resolved from CLI flags and environment variables.
final class CliRuntimeConfig {
  const CliRuntimeConfig({
    required this.ownerId,
    required this.inMemory,
    required this.storePath,
    required this.seedIfEmpty,
    required this.jsonOutput,
    required this.clock,
  });

  final OwnerId ownerId;
  final bool inMemory;
  final String storePath;
  final bool seedIfEmpty;
  final bool jsonOutput;
  final Clock clock;
}

/// Pluggable factory for creating an [AppRuntime] from [CliRuntimeConfig].
///
/// The default factory builds a local offline runtime ([MemoryStateStore] or
/// [JsonFileStateStore]). A host binary can supply a custom factory to bind to
/// Firebase/emulator or remote backends without changing any CLI command.
typedef CliRuntimeFactory =
    Future<AppRuntime> Function(CliRuntimeConfig config);

/// Registers the shared global app flags on [parser].
///
/// Used both by standalone [FoodSavrCliRunner] and by mountable
/// [FoodSavrAppCommand] so flags behave identically whether run standalone or
/// mounted under a parent binary.
void addFoodSavrGlobalOptions(ArgParser parser) {
  parser
    ..addFlag(
      'json',
      abbr: 'j',
      negatable: false,
      help: 'Emit machine-readable JSON on stdout.',
    )
    ..addOption(
      'store',
      abbr: 's',
      valueHelp: 'path',
      help:
          'Path to the local JSON workspace store '
          '(default: \$FOODSAVR_STORE or ~/.local/share/foodsavr/state.json).',
    )
    ..addFlag(
      'memory',
      negatable: false,
      help: 'Use an ephemeral in-memory store instead of reading/writing disk.',
    )
    ..addFlag(
      'seed',
      negatable: false,
      help: 'Seed realistic demo data if the workspace store is empty.',
    )
    ..addOption(
      'owner',
      abbr: 'o',
      valueHelp: 'id',
      defaultsTo: 'local-owner',
      help: 'Owner ID to scope reads and writes.',
    );
}

/// Resolves the default local JSON store path using `FOODSAVR_STORE`,
/// `XDG_DATA_HOME`, or `HOME`.
String resolveDefaultStorePath({Map<String, String>? environment}) {
  final env = environment ?? Platform.environment;
  final explicit = env['FOODSAVR_STORE'];
  if (explicit != null && explicit.trim().isNotEmpty) {
    return explicit.trim();
  }
  final xdg = env['XDG_DATA_HOME'];
  if (xdg != null && xdg.trim().isNotEmpty) {
    return p.join(xdg.trim(), 'foodsavr', 'state.json');
  }
  final home = env['HOME'] ?? env['USERPROFILE'];
  if (home != null && home.trim().isNotEmpty) {
    return p.join(home.trim(), '.local', 'share', 'foodsavr', 'state.json');
  }
  return p.join(Directory.current.path, '.foodsavr-state.json');
}

/// Default offline runtime factory using [MemoryStateStore] or
/// [JsonFileStateStore].
Future<AppRuntime> defaultCliRuntimeFactory(CliRuntimeConfig config) {
  final LocalStateStore store = config.inMemory
      ? MemoryStateStore()
      : JsonFileStateStore(config.storePath);
  return AppRuntime.local(
    store: store,
    clock: config.clock,
    seedIfEmpty: config.seedIfEmpty,
    seedOwnerId: config.ownerId,
  );
}

/// Mutable per-invocation context shared across commands and interactive
/// sessions.
final class FoodSavrCliContext {
  FoodSavrCliContext({
    CliIo? io,
    Clock? clock,
    CliRuntimeFactory? runtimeFactory,
    AppRuntime? prebuiltRuntime,
    Map<String, String>? environment,
  }) : io = io ?? const StdCliIo(),
       clock = clock ?? const Clock(),
       _runtimeFactory = runtimeFactory ?? defaultCliRuntimeFactory,
       _runtime = prebuiltRuntime,
       _environment = environment;

  final CliIo io;
  final Clock clock;
  final CliRuntimeFactory _runtimeFactory;
  final Map<String, String>? _environment;

  AppRuntime? _runtime;
  CliRuntimeConfig? _config;
  bool _configLocked = false;

  /// Active configuration, falling back to sensible defaults before flags are
  /// applied.
  CliRuntimeConfig get config =>
      _config ??
      CliRuntimeConfig(
        ownerId: const OwnerId('local-owner'),
        inMemory: false,
        storePath: resolveDefaultStorePath(environment: _environment),
        seedIfEmpty: false,
        jsonOutput: false,
        clock: clock,
      );

  OwnerId get ownerId => config.ownerId;
  bool get jsonOutput => config.jsonOutput;

  /// Executes [body] while preserving the active [config] and [runtime] so
  /// subcommands dispatched inside an interactive REPL do not reset global
  /// session flags such as `--memory`, `--store`, or `--owner`.
  Future<T> withLockedConfig<T>(Future<T> Function() body) async {
    final prev = _configLocked;
    _configLocked = true;
    try {
      return await body();
    } finally {
      _configLocked = prev;
    }
  }

  /// Updates the active configuration from parsed top-level or parent-command
  /// [ArgResults].
  void configureFromArgs(ArgResults? parsed) {
    if (parsed == null || _configLocked) return;
    bool flag(String name) => parsed.options.contains(name)
        ? (parsed[name] as bool? ?? false)
        : false;
    String? opt(String name) =>
        parsed.options.contains(name) ? parsed[name] as String? : null;

    final ownerRaw = (opt('owner') ?? 'local-owner').trim();
    final storeRaw = opt('store');
    final resolvedStore = (storeRaw != null && storeRaw.trim().isNotEmpty)
        ? storeRaw.trim()
        : resolveDefaultStorePath(environment: _environment);

    final next = CliRuntimeConfig(
      ownerId: OwnerId(ownerRaw.isEmpty ? 'local-owner' : ownerRaw),
      inMemory: flag('memory'),
      storePath: resolvedStore,
      seedIfEmpty: flag('seed'),
      jsonOutput: flag('json'),
      clock: clock,
    );

    // Only reset a lazily created runtime when storage parameters changed.
    final prev = _config;
    if (prev != null &&
        _runtime != null &&
        (prev.inMemory != next.inMemory || prev.storePath != next.storePath)) {
      _runtime = null;
    }
    _config = next;
  }

  /// Lazily initializes and returns the [AppRuntime].
  Future<AppRuntime> runtime() async {
    return _runtime ??= await _runtimeFactory(config);
  }

  /// Writes pretty-printed JSON to stdout.
  void writeJson(Object? data) {
    const encoder = JsonEncoder.withIndent('  ');
    io.writeln(encoder.convert(data));
  }

  /// Writes an error either as a structured JSON object (when `--json` is on)
  /// or as a concise plain-text message on stderr.
  void writeError({
    required String code,
    required String message,
    Map<String, Object?>? details,
  }) {
    if (jsonOutput) {
      writeJson({
        'ok': false,
        'error': {
          'code': code,
          'message': message,
          if (details != null && details.isNotEmpty) 'details': details,
        },
      });
    } else {
      io.writeErr('error [$code]: $message');
    }
  }

  /// Renders a clean, left-aligned ASCII table to stdout (no emojis, safe for
  /// pipes and narrow terminals).
  void writeTable(List<String> headers, List<List<String>> rows) {
    if (headers.isEmpty) return;
    final widths = List<int>.generate(headers.length, (i) => headers[i].length);
    for (final row in rows) {
      for (var i = 0; i < headers.length && i < row.length; i++) {
        if (row[i].length > widths[i]) {
          widths[i] = row[i].length;
        }
      }
    }

    String formatRow(List<String> cells) {
      final buf = StringBuffer();
      for (var i = 0; i < headers.length; i++) {
        final cell = i < cells.length ? cells[i] : '';
        if (i > 0) buf.write('  ');
        buf.write(i == headers.length - 1 ? cell : cell.padRight(widths[i]));
      }
      return buf.toString();
    }

    io.writeln(formatRow(headers));
    io.writeln(
      [for (var i = 0; i < headers.length; i++) '-' * widths[i]].join('  '),
    );
    for (final row in rows) {
      io.writeln(formatRow(row));
    }
  }
}
