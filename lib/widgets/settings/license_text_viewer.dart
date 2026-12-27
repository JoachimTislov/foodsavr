import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/license_catalog.dart';
import '../../utils/app_theme.dart';

/// Verbatim license notice with a copy action, capped at a readable line length.
class LicenseTextViewer extends StatelessWidget {
  final PackageLicense license;

  const LicenseTextViewer({super.key, required this.license});

  Future<void> _copy(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: license.text));
    if (!context.mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('settings.licenses.copied'.tr())));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: AppSizes.licenseNoticeMaxWidth,
        ),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(license.name, style: theme.textTheme.headlineSmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Chip(label: Text(license.spdx)),
                Text(
                  'settings.licenses.noticeCount'.plural(
                    license.notices.length,
                  ),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: () => _copy(context),
                icon: const Icon(Icons.content_copy),
                label: Text('settings.licenses.copy'.tr()),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'settings.licenses.notice'.tr(),
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            SelectableText(license.text, style: theme.textTheme.bodyMedium),
          ],
        ),
      ),
    );
  }
}
