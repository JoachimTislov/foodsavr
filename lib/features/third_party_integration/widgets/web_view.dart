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

  @override
  void initState() {
    super.initState();
    // Connecting notifies the connection list below this page, so it waits
    // until this frame is built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _connect();
    });
  }

  void _connect() {
    _controller.connect(widget.sourceId).whenComplete(() {
      if (!mounted) return;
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

  @override
  void dispose() {
    _controller.cancelConnection();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final source = _controller.sources.byId(widget.sourceId);
    final name = source?.displayName;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          ['settings.integrations.actions.connecting'.tr(), ?name].join(' '),
        ),
      ),
      body: source?.usesWebView ?? false
          ? WebViewWidget(controller: _controller.webview)
          : const Center(child: CircularProgressIndicator()),
    );
  }
}
