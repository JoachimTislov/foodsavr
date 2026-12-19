import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:logger/logger.dart';

/// Detects when a hosted web build is stale compared with the deployed release.
///
/// The revision embedded in the running bundle is compared with `/release.json`
/// at startup, on app resume, and periodically while the page stays open. When
/// they differ, [updateAvailable] becomes true so the UI can offer a refresh
/// on every screen, including pages without pull-to-refresh.
class AppUpdateMonitor extends ChangeNotifier with WidgetsBindingObserver {
  AppUpdateMonitor({
    required this.loadedRevision,
    required Future<String?> Function() fetchServedRevision,
    required void Function() reload,
    required Logger logger,
    this.interval = const Duration(seconds: 30),
  }) : _fetchServedRevision = fetchServedRevision,
       _reload = reload,
       _logger = logger;

  final String loadedRevision;
  final Future<String?> Function() _fetchServedRevision;
  final void Function() _reload;
  final Logger _logger;
  final Duration interval;

  bool _started = false;
  bool _checking = false;
  bool _updateAvailable = false;
  Timer? _timer;

  /// True outside hosted builds the check is unavailable.
  bool get isSupported => loadedRevision.trim().isNotEmpty;

  bool get updateAvailable => _updateAvailable;

  /// Starts startup, resume, and periodic checks; a no-op without a revision.
  void start() {
    if (_started || !isSupported) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(interval, (_) => unawaited(check()));
    unawaited(check());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(check());
  }

  /// Checks the deployed revision once; errors stay quiet and retry later.
  Future<void> check() async {
    if (!isSupported || _updateAvailable || _checking) return;
    _checking = true;
    try {
      final served = (await _fetchServedRevision())?.trim() ?? '';
      if (served.isNotEmpty && served != loadedRevision.trim()) {
        _updateAvailable = true;
        _timer?.cancel();
        _timer = null;
        notifyListeners();
      }
    } on Object catch (error) {
      _logger.w('App release check failed: ${error.runtimeType}');
    } finally {
      _checking = false;
    }
  }

  /// Reloads the page to pick up the newer deployment.
  void refresh() => _reload();

  @override
  void dispose() {
    _timer?.cancel();
    if (_started) WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
