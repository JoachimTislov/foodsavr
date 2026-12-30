/// Deterministic exit codes for the FoodSavr text CLI.
library;

/// Standard process exit codes used across all CLI subcommands.
abstract final class CliExitCode {
  /// Command completed normally.
  static const int ok = 0;

  /// Unexpected runtime or I/O error.
  static const int error = 1;

  /// Invalid flags, arguments, or input format.
  static const int usage = 2;

  /// Requested resource (inventory entry, shopping item, catalog item) missing.
  static const int notFound = 3;

  /// Operation blocked by domain state (e.g., paused or disabled domain).
  static const int conflict = 4;
}

/// Typed CLI exception carrying a deterministic exit code and machine-readable
/// error code for `--json` output.
final class CliException implements Exception {
  const CliException(
    this.message, {
    required this.exitCode,
    required this.code,
    this.details,
  });

  final String message;
  final int exitCode;
  final String code;
  final Map<String, Object?>? details;

  @override
  String toString() => 'CliException($code, exitCode: $exitCode): $message';
}
