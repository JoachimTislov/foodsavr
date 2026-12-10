import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// One sub-section of the single settings entry point.
enum SettingsSectionId {
  profile('profile', Icons.person_outline),
  functionality('functionality', Icons.tune),
  importExport('import-export', Icons.import_export),
  social('connections', Icons.people_outline),
  language('language', Icons.language_outlined),
  theme('theme', Icons.dark_mode_outlined),
  changelog('changelog', Icons.new_releases_outlined),
  legal('legal', Icons.policy_outlined),
  integrations('integrations', Icons.storefront_outlined),
  catalogue('catalogue', Icons.fact_check_outlined),
  about('about', Icons.info_outline);

  const SettingsSectionId(this.path, this.icon);

  /// Path segment under `/settings`.
  final String path;

  final IconData icon;

  /// Literal `.tr()` calls so the locale check sees every key.
  String get label => switch (this) {
    SettingsSectionId.profile => 'profile.title'.tr(),
    SettingsSectionId.functionality => 'settings.sections.functionality'.tr(),
    SettingsSectionId.importExport => 'settings.sections.importExport'.tr(),
    SettingsSectionId.social => 'settings.sections.social'.tr(),
    SettingsSectionId.language => 'settings.language'.tr(),
    SettingsSectionId.theme => 'settings.theme_mode'.tr(),
    SettingsSectionId.changelog => 'changelog.title'.tr(),
    SettingsSectionId.legal => 'settings.sections.legal'.tr(),
    SettingsSectionId.integrations => 'settings.integrations.title'.tr(),
    SettingsSectionId.catalogue => 'settings.catalogueReview.section'.tr(),
    SettingsSectionId.about => 'settings.about'.tr(),
  };
}
