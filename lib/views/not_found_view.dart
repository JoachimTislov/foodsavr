import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../constants/material3_config.dart';

/// Shown for a path that matches no route.
class NotFoundView extends StatelessWidget {
  const NotFoundView({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(Material3Config.spacing24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.search_off,
                  size: 64,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(height: Material3Config.spacing16),
                Semantics(
                  header: true,
                  child: Text(
                    'not_found.title'.tr(),
                    style: theme.textTheme.headlineSmall,
                    textAlign: TextAlign.center,
                  ),
                ),
                const SizedBox(height: Material3Config.spacing8),
                Text(
                  'not_found.message'.tr(),
                  style: theme.textTheme.bodyMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: Material3Config.spacing24),
                FilledButton(
                  // The redirect sends a signed-in user on to the dashboard.
                  onPressed: () => context.go('/'),
                  child: Text('not_found.home'.tr()),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
