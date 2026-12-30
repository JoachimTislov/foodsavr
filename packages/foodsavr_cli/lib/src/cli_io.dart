/// Injectable terminal I/O seam for deterministic CLI and REPL tests.
library;

import 'dart:collection';
import 'dart:io';

/// Terminal I/O abstraction used by commands and interactive sessions.
abstract interface class CliIo {
  /// Whether interactive input/output is attached to a TTY.
  bool get isTty;

  /// Writes [text] to standard output without a trailing newline.
  void write(String text);

  /// Writes [line] followed by a newline to standard output.
  void writeln([String line = '']);

  /// Writes [line] followed by a newline to standard error.
  void writeErr(String line);

  /// Reads one line from standard input, or `null` on EOF.
  String? readLine();
}

/// Default [CliIo] backed by `dart:io` stdin/stdout/stderr.
final class StdCliIo implements CliIo {
  const StdCliIo({bool? forceTty}) : _forceTty = forceTty;

  final bool? _forceTty;

  @override
  bool get isTty => _forceTty ?? (stdin.hasTerminal && stdout.hasTerminal);

  @override
  void write(String text) => stdout.write(text);

  @override
  void writeln([String line = '']) => stdout.writeln(line);

  @override
  void writeErr(String line) => stderr.writeln(line);

  @override
  String? readLine() => stdin.readLineSync();
}

/// In-memory [CliIo] for automated unit and REPL tests.
final class BufferedCliIo implements CliIo {
  BufferedCliIo({Iterable<String> inputLines = const [], this.isTty = false})
    : _input = Queue<String>.from(inputLines);

  final Queue<String> _input;
  final StringBuffer _stdout = StringBuffer();
  final StringBuffer _stderr = StringBuffer();

  @override
  final bool isTty;

  /// All text written to stdout.
  String get stdoutText => _stdout.toString();

  /// All text written to stderr.
  String get stderrText => _stderr.toString();

  /// Clears captured stdout and stderr buffers.
  void clearOutput() {
    _stdout.clear();
    _stderr.clear();
  }

  /// Appends additional scripted input lines.
  void addInputLines(Iterable<String> lines) => _input.addAll(lines);

  @override
  void write(String text) => _stdout.write(text);

  @override
  void writeln([String line = '']) => _stdout.writeln(line);

  @override
  void writeErr(String line) => _stderr.writeln(line);

  @override
  String? readLine() => _input.isEmpty ? null : _input.removeFirst();
}
