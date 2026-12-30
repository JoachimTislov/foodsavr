/// Pluggable storage seam for local/offline workspaces.
library;

import 'dart:convert';
import 'dart:io';

import 'local_workspace_snapshot.dart';

/// Persists and loads a [LocalWorkspaceSnapshot].
///
/// The seam has two adapters out of the box: [MemoryStateStore] for ephemeral
/// sessions and tests, and [JsonFileStateStore] for durable local CLI runs.
abstract interface class LocalStateStore {
  /// Loads the persisted snapshot, or returns null when no state exists yet.
  Future<LocalWorkspaceSnapshot?> load();

  /// Persists [snapshot] durably.
  Future<void> save(LocalWorkspaceSnapshot snapshot);
}

/// Ephemeral in-memory [LocalStateStore] with zero filesystem I/O.
class MemoryStateStore implements LocalStateStore {
  MemoryStateStore([this._snapshot]);

  LocalWorkspaceSnapshot? _snapshot;

  @override
  Future<LocalWorkspaceSnapshot?> load() async => _snapshot;

  @override
  Future<void> save(LocalWorkspaceSnapshot snapshot) async {
    _snapshot = snapshot;
  }
}

/// Durable JSON file-backed [LocalStateStore] with atomic temp-and-rename
/// writes so an interrupted process never leaves a half-written file.
class JsonFileStateStore implements LocalStateStore {
  JsonFileStateStore(this.filePath);

  final String filePath;

  static const _encoder = JsonEncoder.withIndent('  ');

  @override
  Future<LocalWorkspaceSnapshot?> load() async {
    final file = File(filePath);
    if (!await file.exists()) return null;
    final raw = await file.readAsString();
    if (raw.trim().isEmpty) return null;
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Workspace state file must be a JSON object');
    }
    return LocalWorkspaceSnapshot.fromJson(decoded);
  }

  @override
  Future<void> save(LocalWorkspaceSnapshot snapshot) async {
    final file = File(filePath);
    await file.parent.create(recursive: true);
    final temp = File(
      '$filePath.tmp.$pid.${DateTime.now().microsecondsSinceEpoch}',
    );
    await temp.writeAsString('${_encoder.convert(snapshot.toJson())}\n');
    await temp.rename(filePath);
  }
}
