import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../platform/feature_modules/feature_module_scope.dart';
import '../../services/facebook_auth_availability.dart';
import '../../services/feature_module_resolver.dart';
import 'social_login_button.dart';

/// A [Listenable] that never notifies, so [ListenableBuilder] can always wrap
/// the buttons when the sign-in route has no [FeatureModuleResolver].
class _SilentListenable implements Listenable {
  const _SilentListenable();

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

class SocialAuthSection extends StatelessWidget {
  final bool isLoading;
  final VoidCallback? onGooglePressed;
  final VoidCallback? onFacebookPressed;
  final VoidCallback? onCancel;

  /// Live module resolution for the sign-in route, which sits outside the
  /// shell's [FeatureModuleScope]. A scope below the shell wins when both
  /// are present.
  final FeatureModuleResolver? moduleResolver;

  /// Overrides the Android credential check. Null reads the bundled env.
  final bool? credentialsConfigured;

  const SocialAuthSection({
    super.key,
    required this.isLoading,
    this.onGooglePressed,
    this.onFacebookPressed,
    this.onCancel,
    this.moduleResolver,
    this.credentialsConfigured,
  });

  @override
  Widget build(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<FeatureModuleScope>();
    final resolver = scope == null ? moduleResolver : null;
    return ListenableBuilder(
      listenable: resolver ?? const _SilentListenable(),
      builder: (context, _) {
        final colorScheme = Theme.of(context).colorScheme;
        final showFacebook = facebookAuthOffered(
          moduleEnabled: facebookModuleEnabled(
            scope?.modules ?? resolver?.modules,
          ),
          credentialsConfigured: credentialsConfigured,
        );
        return Column(
          children: [
            SocialLoginButton(
              text: 'auth.social.continue_google'.tr(),
              iconPath: 'assets/logos/google.svg',
              color: colorScheme.surface,
              textColor: colorScheme.onSurface,
              onPressed: isLoading ? null : onGooglePressed,
            ),
            if (showFacebook) ...[
              const SizedBox(height: 12.0),
              SocialLoginButton(
                text: 'auth.social.continue_facebook'.tr(),
                iconPath: 'assets/logos/facebook.svg',
                color: colorScheme.surface,
                textColor: colorScheme.onSurface,
                onPressed: isLoading ? null : onFacebookPressed,
              ),
            ],
            if (isLoading && onCancel != null) ...[
              const SizedBox(height: 8.0),
              TextButton.icon(
                onPressed: onCancel,
                icon: const Icon(Icons.close, size: 18),
                label: Text('common.cancel'.tr()),
              ),
            ],
          ],
        );
      },
    );
  }
}
