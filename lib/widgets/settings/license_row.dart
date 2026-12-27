import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../services/license_catalog.dart';

/// One package in the open-source licenses list.
class LicenseRow extends StatelessWidget {
  final PackageLicense license;
  final bool selected;
  final bool showChevron;
  final VoidCallback onTap;

  const LicenseRow({
    super.key,
    required this.license,
    required this.onTap,
    this.selected = false,
    this.showChevron = true,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      selected: selected,
      onTap: onTap,
      title: Text(license.name),
      subtitle: Text(
        'settings.licenses.noticeCount'.plural(license.notices.length),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Chip(
            label: Text(license.spdx),
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
          ),
          if (showChevron) ...[
            const SizedBox(width: 4),
            Icon(
              Icons.chevron_right,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ],
        ],
      ),
    );
  }
}
