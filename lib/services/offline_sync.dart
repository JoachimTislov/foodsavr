import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';

import '../contracts/ids.dart';
import '../interfaces/i_auth_service.dart';
import '../platform/lifecycle/app_tasks.dart';
import 'barcode_lookup_queue.dart';
import 'scan_stock_service.dart';

/// Replays barcode lookups queued while offline: at start, whenever the app
/// resumes, and periodically while the queue is not empty.
@Named('barcodeLookup')
@LazySingleton(as: OfflineSyncTask)
class BarcodeLookupOfflineSyncTask implements OfflineSyncTask {
  BarcodeLookupOfflineSyncTask(this._scans, this._queue, this._auth);

  final ScanStockService _scans;
  final BarcodeLookupQueue _queue;
  final IAuthService _auth;

  @override
  String get id => 'barcodeLookup';

  @override
  bool get hasPendingWork => _queue.length > 0;

  @override
  Future<void> sync() async {
    final userId = _auth.getUserId();
    if (userId == null || _queue.length == 0) return;
    await _scans.replayQueuedLookups(OwnerId(userId));
  }
}

/// Triggers the registered [OfflineSyncTask] plugins: at start, whenever the
/// app resumes, and periodically while a task has pending work.
@lazySingleton
class OfflineSync {
  static const retryInterval = Duration(seconds: 30);

  final OfflineSyncRunner _runner;
  final Logger _logger;
  Timer? _timer;
  AppLifecycleListener? _lifecycle;

  OfflineSync(this._runner, this._logger);

  void start() {
    if (_timer != null) return;
    _lifecycle = AppLifecycleListener(onResume: replay);
    _timer = Timer.periodic(retryInterval, (_) => replay());
    replay();
  }

  /// Replays every task with pending work; failures are logged and retried on
  /// the next trigger.
  void replay() {
    unawaited(
      _runner.replayAll().then<void>(
        (_) {},
        onError: (Object e) =>
            _logger.w('Offline sync replay failed: ${e.runtimeType}'),
      ),
    );
  }

  @disposeMethod
  void dispose() {
    _timer?.cancel();
    _timer = null;
    _lifecycle?.dispose();
    _lifecycle = null;
  }
}
