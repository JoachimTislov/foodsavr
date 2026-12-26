import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:foodsavr/constants/material3_config.dart';
import 'package:foodsavr/features/third_party_integration/models/connection_model.dart';
import 'package:foodsavr/features/third_party_integration/models/credential_storage_mode.dart';
import 'package:foodsavr/features/third_party_integration/widgets/credential_storage_card.dart';
import 'package:foodsavr/features/third_party_integration/widgets/proxy_consent_sheet.dart';
import 'package:go_router/go_router.dart';

import '../../../widgets/receipt/grocery_import_notice.dart';
import '../oauth_controller.dart';
import 'connection_tile.dart';
import 'disconnect_confirmation.dart';

class OAuthConnectionsList extends StatelessWidget {
  final OAuthController controller;

  OAuthConnectionsList({super.key, required this.controller}) {
    controller.loadConnections();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final connections = controller.connections;
        final theme = Theme.of(context);
        final colorScheme = theme.colorScheme;
        final busy =
            controller.activeSource != null || controller.switchingStorageMode;
        final divider = Divider(
          height: 1,
          indent: Material3Config.spacing16,
          endIndent: Material3Config.spacing16,
          color: colorScheme.outlineVariant.withValues(alpha: 0.1),
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'settings.integrations.title'.tr().toUpperCase(),
              style: theme.textTheme.labelSmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.2,
              ),
            ),
            const SizedBox(height: Material3Config.spacing8),
            const GroceryImportNotice(),
            if (controller.canToggleStorageMode) ...[
              CredentialStorageCard(controller: controller),
              const SizedBox(height: Material3Config.spacing16),
            ],
            if (controller.isWebPlatform && controller.isBffConfigured) ...[
              DecoratedBox(
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(
                    Material3Config.radiusMedium,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(Material3Config.spacing12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.info_outline,
                        size: 20,
                        color: colorScheme.primary,
                      ),
                      const SizedBox(width: Material3Config.spacing12),
                      Expanded(
                        child: Text(
                          'settings.integrations.webNotice'.tr(),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurface,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: Material3Config.spacing12),
            ],
            Material(
              color: colorScheme.surfaceContainer,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(
                  Material3Config.radiusLarge,
                ),
                side: BorderSide(
                  color: colorScheme.outlineVariant.withValues(alpha: 0.1),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (connections.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(Material3Config.spacing16),
                      child: Text(
                        'settings.integrations.noConnections'.tr(),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  for (final (i, connection) in connections.indexed)
                    if (controller.sources.byId(connection.sourceId)
                        case final source?) ...[
                      if (i > 0) divider,
                      ConnectionTile(
                        source: source,
                        connection: connection,
                        capabilityDecision: controller.storeDecision(
                          connection,
                        ),
                        isWeb: controller.isWebPlatform,
                        showStorageCustody: controller.canToggleStorageMode,
                        // The controller runs one store operation at a time,
                        // so every store's actions wait for it.
                        busy: busy,
                        onConnect: () async {
                          if (controller.isWebPlatform ||
                              !controller
                                  .storeDecision(connection)
                                  .canStartNewConnection) {
                            return;
                          }
                          if (controller.storageMode ==
                                  CredentialStorageMode.serverBff &&
                              controller.needsProxyConsent) {
                            final accepted = await ProxyConsentSheet.show(
                              context,
                              bffHost: controller.bffHost ?? '',
                            );
                            if (!accepted || !context.mounted) return;
                            await controller.acceptProxyConsent();
                            if (!context.mounted) return;
                          }
                          if (source.usesWebView) {
                            context.go(
                              Uri(
                                path: '/settings/web-view',
                                queryParameters: {'source': source.id},
                              ).toString(),
                            );
                          } else {
                            await controller.connect(source.id);
                          }
                        },
                        onDisconnect: () async {
                          final account = controller.signedInAccount;
                          // A stale button while signed out must not open a
                          // confirmation that would revoke whoever signs in
                          // next.
                          if (account == null) return;
                          if (await DisconnectConfirmation.show(
                            context,
                            source,
                            serverStored:
                                connection.custody ==
                                CredentialCustody.serverBff,
                          )) {
                            await controller.disconnect(
                              source.id,
                              account: account,
                            );
                          }
                        },
                      ),
                    ],
                  if (controller.connectionFailed)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        Material3Config.spacing16,
                        0,
                        Material3Config.spacing16,
                        Material3Config.spacing16,
                      ),
                      child: Text(
                        'settings.integrations.connectionFailed'.tr(),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.error,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
