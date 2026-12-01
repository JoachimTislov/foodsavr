import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';

import '../interfaces/i_auth_service.dart';

/// Signs out. Signing out deletes a guest account with its data, so a guest
/// confirms first; a failure is shown in a snackbar.
@lazySingleton
class SignOutFlow {
  const SignOutFlow(this._authService, this._logger);

  final IAuthService _authService;
  final Logger _logger;

  Future<void> run(BuildContext context) async {
    final authService = _authService;
    if (authService.currentUser?.isAnonymous ?? false) {
      if (!await _confirmGuestSignOut(context) || !context.mounted) return;
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    final failure = 'profile.error_sign_out'.tr();
    try {
      await authService.signOut();
    } catch (e, stack) {
      _logger.e('Sign out failed', error: e, stackTrace: stack);
      messenger?.showSnackBar(SnackBar(content: Text(failure)));
    }
  }

  Future<bool> _confirmGuestSignOut(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('settings.guestLogout.title'.tr()),
        content: Text('settings.guestLogout.message'.tr()),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text('common.cancel'.tr()),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text('settings.logout'.tr()),
          ),
        ],
      ),
    );
    return confirmed ?? false;
  }
}
