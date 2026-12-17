import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../contracts/ids.dart';
import '../../domains/catalog/api.dart';
import 'settings_section.dart';
import 'settings_tile.dart';

/// Settings entry to the global-registry review queue, visible to admins.
class CatalogReviewSection extends StatefulWidget {
  const CatalogReviewSection({
    super.key,
    required this.catalog,
    required this.viewer,
  });

  final CatalogApi catalog;
  final OwnerId viewer;

  @override
  State<CatalogReviewSection> createState() => _CatalogReviewSectionState();
}

class _CatalogReviewSectionState extends State<CatalogReviewSection> {
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _probe();
  }

  Future<void> _probe() async {
    final allowed = await widget.catalog.canReviewGlobalCandidates(
      widget.viewer,
    );
    if (mounted) setState(() => _visible = allowed);
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSection(
          title: 'settings.catalogReview.section'.tr(),
          children: [
            SettingsTile(
              icon: Icons.fact_check_outlined,
              title: 'settings.catalogReview.title'.tr(),
              subtitle: 'settings.catalogReview.subtitle'.tr(),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.go('/settings/catalog-review'),
            ),
          ],
        ),
        const SizedBox(height: 24),
      ],
    );
  }
}
