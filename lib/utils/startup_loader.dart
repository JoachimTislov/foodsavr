import 'package:flutter/scheduler.dart';
import 'package:injectable/injectable.dart';

import 'startup_loader_stub.dart'
    if (dart.library.js_interop) 'startup_loader_web.dart'
    as platform;

export 'startup_loader_stub.dart'
    if (dart.library.js_interop) 'startup_loader_web.dart';

/// Holds the pre-boot HTML startup loader until the app has fully loaded
/// (#659): translations and auth are initialized, the redirect has settled,
/// and the destination has rendered its first data. `web/index.html` bounds
/// the wait, so the loader never stays up indefinitely. Interim until
/// onboarding (#535).
@lazySingleton
class StartupLoaderGate {
  /// Routes that never count as loaded: the router waits on auth there.
  static const _waitingRoutes = {'/splash'};

  /// Routes that signal [ready] themselves once their first data renders.
  static const _dataRoutes = {
    '/dashboard',
    '/dashboard/expiry',
    '/dashboard/my-products',
    '/dashboard/products',
    '/dashboard/registry',
    '/dashboard/receipts',
    '/dashboard/purchases',
    '/dashboard/waste',
    '/dashboard/activity',
    '/my-inventory',
    '/shopping-lists',
    '/select-products',
  };

  final void Function() _dismiss;
  bool _dismissed = false;

  StartupLoaderGate() : this.withDismiss(platform.dismissStartupLoader);

  StartupLoaderGate.withDismiss(this._dismiss);

  bool get isDismissed => _dismissed;

  /// Called when the router settles on [path]; dismisses after its first frame
  /// unless the route is still waiting or loads its own data.
  void routeSettled(String path) {
    if (_waitingRoutes.contains(path) || _dataRoutes.contains(path)) return;
    ready();
  }

  /// The destination has rendered: dismisses after the current frame.
  void ready() {
    if (_dismissed) return;
    SchedulerBinding.instance.endOfFrame.then((_) => dismissNow());
  }

  /// Dismisses at once, for startup errors.
  void dismissNow() {
    if (_dismissed) return;
    _dismissed = true;
    _dismiss();
  }
}
