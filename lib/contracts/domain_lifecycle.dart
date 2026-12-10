/// A domain's runtime mode (ADR 0013, Phase 2 S7).
///
/// A domain is one of the seven business boundaries of
/// `specs/registries/domains.yaml`. Its mode is runtime state, not a feature
/// module: the same domain can be active, paused, or disabled while the app
/// runs, and a caller that changes data must ask the lifecycle first.
///
/// - [active]: the domain accepts reads and writes (the default).
/// - [paused]: reads keep working, writes are rejected with a
///   [DomainPausedException], and a caller such as `shopping_lists` queues
///   what it wanted to change until the domain resumes.
/// - [disabled]: reads keep working, writes are rejected the same way, and
///   nothing is queued for a later resume.
library;

/// The runtime mode of one domain.
enum DomainMode {
  /// Reads and writes work.
  active,

  /// Reads work; writes are rejected and may be queued by the caller.
  paused,

  /// Reads work; writes are rejected and nothing queues for a resume.
  disabled;

  /// The mode named [name], or null when the string names no mode.
  static DomainMode? tryByName(String name) => switch (name) {
    'active' => DomainMode.active,
    'paused' => DomainMode.paused,
    'disabled' => DomainMode.disabled,
    _ => null,
  };
}

/// Thrown when a write hits a domain whose mode is not [DomainMode.active].
///
/// Carries no user data: only the domain's id, its mode, and an optional
/// non-PII label.
final class DomainPausedException implements Exception {
  const DomainPausedException({
    required this.domainId,
    required this.mode,
    this.message,
  });

  /// The domain whose mode is [mode].
  final String domainId;

  /// The mode that rejected the write: paused or disabled.
  final DomainMode mode;

  /// An optional non-PII explanation, never user data.
  final String? message;

  @override
  String toString() =>
      'DomainPausedException($domainId, ${mode.name}'
      '${message == null ? '' : ', $message'})';
}

/// Asks and changes the runtime mode of the domains.
///
/// A caller that mutates a domain's data calls [requireActive] first and lets
/// the [DomainPausedException] carry the rejection; a caller that only reads
/// does not ask at all, so read access to one's own data survives a pause
/// (ADR 0008's `inventoryData`).
abstract interface class DomainLifecycle {
  /// The domain's mode; [DomainMode.active] when none was ever set.
  DomainMode modeOf(String domainId);

  /// Whether the domain accepts writes right now.
  bool isActive(String domainId);

  /// Whether the domain rejects writes and may resume later.
  bool isPaused(String domainId);

  /// Whether the domain rejects writes and will not resume.
  bool isDisabled(String domainId);

  /// Changes the domain's mode and persists the change.
  Future<void> setMode(String domainId, DomainMode mode);

  /// Hydrates the persisted modes into memory, so [modeOf] stays synchronous.
  ///
  /// Idempotent: called at startup and safe to call again.
  Future<void> load();

  /// Throws a [DomainPausedException] unless the domain is active.
  void requireActive(String domainId);
}
