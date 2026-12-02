import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../controllers/user_controller.dart';
import 'auth_status_messages.dart';

/// Signs in as a guest and opens the dashboard. A failure stays visible above
/// the button with a retry action.
class GuestSignInButton extends StatefulWidget {
  /// Creates the button's own controller, which it disposes.
  final UserController Function() newController;

  const GuestSignInButton({super.key, required this.newController});

  @override
  State<GuestSignInButton> createState() => _GuestSignInButtonState();
}

class _GuestSignInButtonState extends State<GuestSignInButton> {
  // The controller is a factory, so it must outlive rebuilds to keep the error.
  late final UserController _controller = widget.newController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    if (await _controller.signInAsGuest() && mounted) {
      context.go('/dashboard');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AuthStatusMessages(
            errorMessage: _controller.errorMessage,
            onRetry: _signIn,
          ),
          TextButton.icon(
            onPressed: _controller.isLoading ? null : _signIn,
            icon: _controller.isLoading
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.person_outline),
            label: Text('auth.social.continue_guest'.tr()),
          ),
        ],
      ),
    );
  }
}
