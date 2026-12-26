import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:foodsavr/constants/material3_config.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/models/connection_model.dart';
import 'package:foodsavr/features/third_party_integration/services/integration_availability_evaluator.dart';
import 'package:vector_graphics/vector_graphics.dart';

/// One store connection: logo, name, lifecycle status, an explanation when it
/// needs attention or mobile linking, and its actions.
class ConnectionTile extends StatelessWidget {
  const ConnectionTile({
    super.key,
    required this.source,
    required this.connection,
    required this.busy,
    required this.onConnect,
    required this.onDisconnect,
    this.isWeb = false,
    this.showStorageCustody = false,
    this.capabilityDecision,
  });

  static const _logoSize = 40.0;

  final SourceAdapter source;
  final Connection connection;
  final bool busy;
  final VoidCallback onConnect;
  final VoidCallback onDisconnect;
  final bool isWeb;
  final bool showStorageCustody;
  final EffectiveCapabilityDecision? capabilityDecision;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final status = connection.status;
    final lifecycle = connection.lifecycleState;
    final args = {'provider': source.displayName};
    final isServerStored = connection.custody == CredentialCustody.serverBff;
    final hasExistingConnection = connection.isConnected || isServerStored;
    final capabilityUnavailable =
        capabilityDecision?.showTemporarilyUnavailable ?? false;
    final canConnect = capabilityDecision?.canStartNewConnection ?? true;

    final (
      IconData icon,
      String label,
      Color color,
    ) = status == Status.mobile_only
        ? (
            Icons.link_off,
            'settings.integrations.status.notConnected'.tr(),
            colorScheme.onSurfaceVariant,
          )
        : capabilityUnavailable
        ? (
            Icons.cloud_off_outlined,
            'settings.integrations.status.unavailable'.tr(),
            colorScheme.tertiary,
          )
        : switch (lifecycle) {
            ConnectionLifecycleState.connectedLocal => (
              Icons.check_circle,
              (connection.hasBffStatus || showStorageCustody)
                  ? 'settings.integrations.status.connectedLocal'.tr()
                  : 'settings.integrations.status.connected'.tr(),
              colorScheme.primary,
            ),
            ConnectionLifecycleState.connectedServer => (
              Icons.cloud_done_outlined,
              'settings.integrations.status.connectedServer'.tr(),
              colorScheme.primary,
            ),
            ConnectionLifecycleState.needsReconnect => (
              Icons.warning_amber_rounded,
              'settings.integrations.status.reconnectRequired'.tr(),
              colorScheme.error,
            ),
            ConnectionLifecycleState.unavailable => (
              Icons.cloud_off_outlined,
              'settings.integrations.status.unavailable'.tr(),
              colorScheme.tertiary,
            ),
            ConnectionLifecycleState.disconnected => (
              Icons.link_off,
              'settings.integrations.status.notConnected'.tr(),
              colorScheme.onSurfaceVariant,
            ),
          };

    final hint = capabilityUnavailable && status != Status.mobile_only
        ? (hasExistingConnection
              ? 'settings.integrations.unavailableHint'.tr(namedArgs: args)
              : 'settings.integrations.unavailableConnectHint'.tr(
                  namedArgs: args,
                ))
        : switch (lifecycle) {
            ConnectionLifecycleState.needsReconnect =>
              isWeb
                  ? 'settings.integrations.webReconnectHint'.tr(namedArgs: args)
                  : 'settings.integrations.reconnectHint'.tr(namedArgs: args),
            ConnectionLifecycleState.unavailable =>
              hasExistingConnection
                  ? 'settings.integrations.unavailableHint'.tr(namedArgs: args)
                  : 'settings.integrations.unavailableConnectHint'.tr(
                      namedArgs: args,
                    ),
            ConnectionLifecycleState.disconnected
                when isWeb && connection.hasBffStatus =>
              'settings.integrations.webConnectGuidance'.tr(namedArgs: args),
            _ => null,
          };

    final hintIcon = switch ((capabilityUnavailable, lifecycle)) {
      (true, _) => Icons.lock_clock_outlined,
      (false, ConnectionLifecycleState.disconnected) =>
        Icons.phone_android_outlined,
      (false, _) => Icons.lock_clock_outlined,
    };

    final disconnectLabel = isServerStored
        ? 'settings.integrations.actions.disconnectDeleteTokens'.tr()
        : 'settings.integrations.actions.disconnect'.tr();

    final actions = <Widget>[
      if (lifecycle == ConnectionLifecycleState.disconnected &&
          !isWeb &&
          canConnect)
        FilledButton(
          onPressed: busy ? null : onConnect,
          child: Text('settings.integrations.actions.connect'.tr()),
        ),
      if (lifecycle == ConnectionLifecycleState.needsReconnect && !isWeb) ...[
        if (canConnect)
          FilledButton.icon(
            onPressed: busy ? null : onConnect,
            icon: const Icon(Icons.refresh),
            label: Text('settings.integrations.actions.reconnect'.tr()),
          ),
        TextButton(
          onPressed: busy ? null : onDisconnect,
          child: Text(disconnectLabel),
        ),
      ],
      if (lifecycle == ConnectionLifecycleState.needsReconnect && isWeb)
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            foregroundColor: colorScheme.error,
            side: BorderSide(color: colorScheme.error),
          ),
          onPressed: busy ? null : onDisconnect,
          child: Text(disconnectLabel),
        ),
      if (lifecycle == ConnectionLifecycleState.connectedLocal ||
          lifecycle == ConnectionLifecycleState.connectedServer ||
          (lifecycle == ConnectionLifecycleState.unavailable &&
              hasExistingConnection))
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            foregroundColor: colorScheme.error,
            side: BorderSide(color: colorScheme.error),
          ),
          onPressed: busy ? null : onDisconnect,
          child: Text(disconnectLabel),
        ),
    ];

    return Padding(
      padding: const EdgeInsets.all(Material3Config.spacing16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(
                  Material3Config.radiusSmall,
                ),
                child: ColoredBox(
                  color: Colors.white,
                  child: VectorGraphic(
                    loader: AssetBytesLoader(source.logoPath),
                    height: _logoSize,
                    width: _logoSize,
                    placeholderBuilder: (context) => const SizedBox.square(
                      dimension: _logoSize,
                      child: Icon(Icons.storefront_outlined, size: 20),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: Material3Config.spacing12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      source.displayName,
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: Material3Config.spacing4),
                    Row(
                      children: [
                        Icon(icon, size: 16, color: color),
                        const SizedBox(width: Material3Config.spacing4),
                        Flexible(
                          child: Text(
                            label,
                            style: textTheme.labelMedium?.copyWith(
                              color: color,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (connection.bffStatusMessage case final message?
                        when message.trim().isNotEmpty) ...[
                      const SizedBox(height: Material3Config.spacing2),
                      Text(
                        message,
                        style: textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (hint != null) ...[
            const SizedBox(height: Material3Config.spacing12),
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
                    Icon(hintIcon, color: color),
                    const SizedBox(width: Material3Config.spacing12),
                    Expanded(
                      child: Text(
                        hint,
                        style: textTheme.bodyMedium?.copyWith(
                          color: colorScheme.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (connection.isAvailable && actions.isNotEmpty) ...[
            const SizedBox(height: Material3Config.spacing12),
            Wrap(
              spacing: Material3Config.spacing8,
              runSpacing: Material3Config.spacing8,
              children: actions,
            ),
          ],
        ],
      ),
    );
  }
}
