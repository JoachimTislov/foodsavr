import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:foodsavr/constants/adaptive_layout.dart';
import 'package:foodsavr/constants/material3_config.dart';
import 'package:foodsavr/features/third_party_integration/models/connection_model.dart';
import 'package:foodsavr/features/third_party_integration/models/credential_storage_mode.dart';
import 'package:foodsavr/features/third_party_integration/oauth_controller.dart';
import 'package:foodsavr/features/third_party_integration/widgets/proxy_consent_sheet.dart';

/// Mobile-only selector allowing the user to keep store tokens strictly in
/// device Keychain/Keystore (`deviceOnly`) or opt into encrypted BFF storage
/// (`serverBff`) after accepting the proxy transparency disclosure.
class CredentialStorageCard extends StatelessWidget {
  const CredentialStorageCard({super.key, required this.controller});

  final OAuthController controller;

  Future<void> _selectMode(
    BuildContext context,
    CredentialStorageMode? next,
  ) async {
    if (next == null || next == controller.storageMode) return;
    if (controller.activeSource != null || controller.switchingStorageMode) {
      return;
    }

    final host = controller.bffHost ?? '';
    if (next == CredentialStorageMode.serverBff) {
      final accepted = await ProxyConsentSheet.show(context, bffHost: host);
      if (!accepted || !context.mounted) return;
      final ok = await controller.switchStorageMode(
        CredentialStorageMode.serverBff,
        consentAccepted: true,
      );
      if (ok && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'settings.integrations.storage.switchedToServer'.tr(
                namedArgs: {'host': host},
              ),
            ),
          ),
        );
      }
      return;
    }

    final hasServerConnections = controller.connections.any(
      (c) => c.custody == CredentialCustody.serverBff,
    );
    if (hasServerConnections) {
      final confirmed = await _confirmSwitchToLocal(context, host: host);
      if (!confirmed || !context.mounted) return;
    }

    final ok = await controller.switchStorageMode(
      CredentialStorageMode.deviceOnly,
    );
    if (ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('settings.integrations.storage.switchedToLocal'.tr()),
        ),
      );
    }
  }

  Future<bool> _confirmSwitchToLocal(
    BuildContext context, {
    required String host,
  }) async {
    final compact = WindowSize.of(context).isCompact;
    final title = Text('settings.integrations.storage.switchToLocalTitle'.tr());
    final description = Text(
      'settings.integrations.storage.switchToLocalDescription'.tr(
        namedArgs: {'host': host},
      ),
    );
    final colorScheme = Theme.of(context).colorScheme;

    if (!compact) {
      final result = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: title,
          content: description,
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text('common.cancel'.tr()),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: colorScheme.error,
                foregroundColor: colorScheme.onError,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(
                'settings.integrations.storage.switchToLocalConfirm'.tr(),
              ),
            ),
          ],
        ),
      );
      return result == true;
    }

    final result = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        final textTheme = Theme.of(sheetContext).textTheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              Material3Config.spacing24,
              0,
              Material3Config.spacing24,
              Material3Config.spacing24,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DefaultTextStyle.merge(
                  style: textTheme.titleLarge,
                  child: title,
                ),
                const SizedBox(height: Material3Config.spacing8),
                DefaultTextStyle.merge(
                  style: textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                  child: description,
                ),
                const SizedBox(height: Material3Config.spacing24),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: colorScheme.error,
                    foregroundColor: colorScheme.onError,
                  ),
                  onPressed: () => Navigator.of(sheetContext).pop(true),
                  child: Text(
                    'settings.integrations.storage.switchToLocalConfirm'.tr(),
                  ),
                ),
                const SizedBox(height: Material3Config.spacing8),
                TextButton(
                  onPressed: () => Navigator.of(sheetContext).pop(false),
                  child: Text('common.cancel'.tr()),
                ),
              ],
            ),
          ),
        );
      },
    );
    return result == true;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final busy =
        controller.activeSource != null || controller.switchingStorageMode;
    final host = controller.bffHost ?? '';

    return Material(
      color: colorScheme.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Material3Config.radiusLarge),
        side: BorderSide(
          color: colorScheme.outlineVariant.withValues(alpha: 0.1),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          vertical: Material3Config.spacing12,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: Material3Config.spacing16,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'settings.integrations.storage.title'.tr(),
                    style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: Material3Config.spacing4),
                  Text(
                    'settings.integrations.storage.subtitle'.tr(),
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (controller.switchingStorageMode) ...[
              const SizedBox(height: Material3Config.spacing8),
              const LinearProgressIndicator(),
            ],
            const SizedBox(height: Material3Config.spacing4),
            RadioGroup<CredentialStorageMode>(
              groupValue: controller.storageMode,
              onChanged: busy ? (_) {} : (next) => _selectMode(context, next),
              child: Column(
                children: [
                  RadioListTile<CredentialStorageMode>(
                    value: CredentialStorageMode.deviceOnly,
                    enabled: !busy,
                    title: Text(
                      'settings.integrations.storage.deviceOnlyTitle'.tr(),
                    ),
                    subtitle: Text(
                      'settings.integrations.storage.deviceOnlyDescription'
                          .tr(),
                    ),
                  ),
                  RadioListTile<CredentialStorageMode>(
                    value: CredentialStorageMode.serverBff,
                    enabled: !busy,
                    title: Text(
                      'settings.integrations.storage.serverBffTitle'.tr(),
                    ),
                    subtitle: Text(
                      'settings.integrations.storage.serverBffDescription'.tr(
                        namedArgs: {'host': host},
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (controller.storageSwitchError != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  Material3Config.spacing16,
                  Material3Config.spacing4,
                  Material3Config.spacing16,
                  Material3Config.spacing4,
                ),
                child: Text(
                  'settings.integrations.storage.switchFailed'.tr(),
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.error,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
