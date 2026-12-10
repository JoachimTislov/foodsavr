import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:foodsavr/features/third_party_integration/oauth_controller.dart';
import 'package:go_router/go_router.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// Runs the sign-in flow of the source adapter [sourceId]. An unknown id
/// fails the connection and closes the page. A source that does not use the
/// shared WebView connects without it, behind a progress indicator.
class WebView extends StatefulWidget {
  final String sourceId;
  final OAuthController controller;

  const WebView({super.key, required this.sourceId, required this.controller});

  @override
  State<WebView> createState() => _WebViewState();
}

class _WebViewState extends State<WebView> {
  late final OAuthController _controller = widget.controller;
  late Future<void> _initializationFuture;
  var _generation = 0;

  @override
  void initState() {
    super.initState();
    _initializationFuture = _initializeConnection();
  }

  @override
  void didUpdateWidget(WebView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.sourceId == oldWidget.sourceId) return;
    _controller.cancelConnection();
    setState(() {
      _generation++;
      _initializationFuture = _initializeConnection();
    });
  }

  /// Connecting notifies the connection list below this page, so it waits
  /// until this frame is built. The shared [WebViewController] keeps the
  /// previous provider's page, so a WebView source clears that session
  /// before [OAuthController.connect] and before the widget is shown.
  Future<void> _initializeConnection() async {
    final generation = _generation;
    final frame = Completer<void>();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!frame.isCompleted) frame.complete();
    });
    await frame.future;
    if (!_isCurrent(generation)) return;

    if (_controller.sources.byId(widget.sourceId)?.usesWebView ?? false) {
      await _clearWebViewSession();
      if (!_isCurrent(generation)) return;
    }

    _connect(generation);
  }

  Future<void> _clearWebViewSession() async {
    try {
      await _controller.webview.clearCache();
      await _controller.webview.clearLocalStorage();
    } catch (_) {}
  }

  void _connect(int generation) {
    _controller.connect(widget.sourceId).whenComplete(() {
      if (!mounted || generation != _generation) return;
      if (_controller.connectionFailed) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('settings.integrations.connectionFailed'.tr()),
          ),
        );
      }
      if (ModalRoute.of(context)?.isCurrent == true && context.canPop()) {
        context.pop();
      }
    });
  }

  bool _isCurrent(int generation) => mounted && generation == _generation;

  @override
  void dispose() {
    _controller.cancelConnection();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final source = _controller.sources.byId(widget.sourceId);
    final name = source?.displayName;
    final usesWebView = source?.usesWebView ?? false;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          ['settings.integrations.actions.connecting'.tr(), ?name].join(' '),
        ),
      ),
      body: FutureBuilder<void>(
        key: ValueKey(_generation),
        future: _initializationFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done ||
              !usesWebView) {
            return const Center(child: CircularProgressIndicator());
          }
          return WebViewWidget(controller: _controller.webview);
        },
      ),
    );
  }
}
