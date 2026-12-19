import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../services/app_update_monitor.dart';

/// Shows a persistent refresh banner above every route when the running web
/// build differs from the deployed release, so stale screens without
/// pull-to-refresh (including the landing and login pages) always offer a way
/// to load the new version.
class AppUpdateBanner extends StatelessWidget {
  final AppUpdateMonitor? monitor;
  final Widget child;

  const AppUpdateBanner({super.key, required this.child, this.monitor});

  @override
  Widget build(BuildContext context) {
    final resolved = monitor;
    if (resolved == null) return child;
    return ListenableBuilder(
      listenable: resolved,
      builder: (context, _) {
        if (!resolved.updateAvailable) return child;
        final colors = Theme.of(context).colorScheme;
        return Column(
          children: [
            Material(
              color: colors.tertiaryContainer,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 6,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.system_update_alt,
                        size: 20,
                        color: colors.onTertiaryContainer,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'app_update.available'.tr(),
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: colors.onTertiaryContainer),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.tonal(
                        onPressed: resolved.refresh,
                        child: Text('app_update.refresh'.tr()),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            // The banner's SafeArea already consumed the top inset, so the
            // content below must not apply it a second time.
            Expanded(
              child: MediaQuery.removePadding(
                context: context,
                removeTop: true,
                child: child,
              ),
            ),
          ],
        );
      },
    );
  }
}
