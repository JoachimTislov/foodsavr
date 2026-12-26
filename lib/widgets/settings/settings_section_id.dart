import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// One sub-section of the single settings entry point.
enum SettingsSectionId {
  profile('profile', Icons.person_outline),
  functionality('functionality', Icons.tune),
  importExport('import-export', Icons.import_export),
  social('connections', Icons.people_outline),
  appearance('appearance', Icons.palette_outlined),
  integrations('integrations', Icons.storefront_outlined),
  catalog('catalog', Icons.fact_check_outlined),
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
    SettingsSectionId.appearance => 'settings.appearance'.tr(),
    SettingsSectionId.integrations => 'settings.integrations.title'.tr(),
    SettingsSectionId.catalog => 'settings.catalogReview.section'.tr(),
    SettingsSectionId.about => 'settings.about'.tr(),
  };
}
