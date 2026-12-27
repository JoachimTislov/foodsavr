import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../constants/material3_config.dart';

/// Empty `My data` floor when every editing module is off.
class DashboardReadOnlyEmpty extends StatelessWidget {
  const DashboardReadOnlyEmpty({super.key, required this.onOpenSettings});

  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(Material3Config.spacing24),
        child: Column(
          children: [
            Icon(
              Icons.visibility_off_outlined,
              size: 40,
              color: colorScheme.primary,
            ),
            const SizedBox(height: Material3Config.spacing12),
            Text(
              'dashboard.emptyStoredItems'.tr(),
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: Material3Config.spacing8),
            Text(
              'dashboard.emptyAllOffMessage'.tr(),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: Material3Config.spacing16),
            FilledButton.icon(
              onPressed: onOpenSettings,
              icon: const Icon(Icons.settings_outlined),
              label: Text('dashboard.openSettings'.tr()),
            ),
          ],
        ),
      ),
    );
  }
}
