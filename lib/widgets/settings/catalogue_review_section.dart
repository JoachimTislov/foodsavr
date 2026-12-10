import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../contracts/ids.dart';
import '../../domains/catalogue/api.dart';
import 'settings_section.dart';
import 'settings_tile.dart';

/// Settings entry to the global-registry review queue, visible to admins.
class CatalogueReviewSection extends StatefulWidget {
  const CatalogueReviewSection({
    super.key,
    required this.catalogue,
    required this.viewer,
  });

  final CatalogueApi catalogue;
  final OwnerId viewer;

  @override
  State<CatalogueReviewSection> createState() => _CatalogueReviewSectionState();
}

class _CatalogueReviewSectionState extends State<CatalogueReviewSection> {
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _probe();
  }

  Future<void> _probe() async {
    final allowed = await widget.catalogue.canReviewGlobalCandidates(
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
          title: 'settings.catalogueReview.section'.tr(),
          children: [
            SettingsTile(
              icon: Icons.fact_check_outlined,
              title: 'settings.catalogueReview.title'.tr(),
              subtitle: 'settings.catalogueReview.subtitle'.tr(),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.go('/settings/catalogue-review'),
            ),
          ],
        ),
        const SizedBox(height: 24),
      ],
    );
  }
}
