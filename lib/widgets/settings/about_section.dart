import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../constants/public_routes.dart';
import '../../controllers/pwa_install_controller.dart';
import '../common/pwa_install_banner.dart';
import 'settings_section.dart';
import 'settings_tile.dart';

/// App installation, legal documents, the changelog, licenses and the app version.
///
/// Each group is its own settings sub-section; pass only the flags that
/// belong in the section being shown.
class AboutSection extends StatelessWidget {
  final PwaInstallController? pwaInstallController;
  final String? version;
  final String? title;
  final bool showInstall;
  final bool showLegal;
  final bool showChangelog;
  final bool showLicenses;
  final bool showVersion;

  const AboutSection({
    super.key,
    required this.pwaInstallController,
    required this.version,
    this.title,
    this.showInstall = true,
    this.showLegal = true,
    this.showChangelog = true,
    this.showLicenses = true,
    this.showVersion = true,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: pwaInstallController ?? ChangeNotifier(),
      builder: (context, _) {
        final pwa = pwaInstallController;
        return SettingsSection(
          title: title ?? 'settings.about'.tr(),
          children: [
            if (showInstall && pwa != null && pwa.canInstall)
              SettingsTile(
                icon: Icons.install_mobile_outlined,
                title: 'settings.install_app'.tr(),
                subtitle: 'settings.install_app_subtitle'.tr(),
                onTap: () => PwaInstallSheet.handleInstallTap(context, pwa),
              )
            else if (showInstall && pwa != null && pwa.isInstalled)
              SettingsTile(
                icon: Icons.check_circle_outline,
                title: 'settings.app_installed'.tr(),
              ),
            if (showLegal) ...[
              SettingsTile(
                icon: Icons.description_outlined,
                title: 'settings.terms_of_service'.tr(),
                onTap: () => context.push(PublicRoutes.terms),
              ),
              SettingsTile(
                icon: Icons.privacy_tip_outlined,
                title: 'settings.privacy_policy'.tr(),
                onTap: () => context.push(PublicRoutes.privacy),
              ),
            ],
            if (showChangelog)
              SettingsTile(
                icon: Icons.new_releases_outlined,
                title: 'changelog.title'.tr(),
                onTap: () => context.push(PublicRoutes.changelog),
              ),
            if (showLicenses)
              SettingsTile(
                icon: Icons.policy_outlined,
                title: 'settings.licenses.title'.tr(),
                onTap: () => context.go('/settings/licenses'),
              ),
            if (showVersion)
              SettingsTile(
                icon: Icons.info_outline,
                title: 'settings.app_version'.tr(),
                trailing: version == null ? null : Text(version!),
              ),
          ],
        );
      },
    );
  }
}
