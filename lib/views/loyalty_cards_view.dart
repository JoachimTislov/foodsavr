import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:foodsavr/constants/adaptive_layout.dart';
import 'package:foodsavr/constants/material3_config.dart';
import 'package:foodsavr/contracts/loyalty_code.dart';
import 'package:foodsavr/features/loyalty_cards/loyalty_cards_controller.dart';
import 'package:foodsavr/features/loyalty_cards/models/loyalty_card_entry.dart';
import 'package:foodsavr/features/loyalty_cards/utils/ean13_encoder.dart';
import 'package:foodsavr/features/loyalty_cards/widgets/ean13_barcode_widget.dart';
import 'package:foodsavr/features/loyalty_cards/widgets/manual_loyalty_card_sheet.dart';
import 'package:foodsavr/features/loyalty_cards/widgets/qr_code_widget.dart';
import 'package:foodsavr/injection.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/screen_wake_lock.dart';
import 'package:foodsavr/utils/open_external_url.dart';
import 'package:foodsavr/widgets/common/content_constraint.dart';
import 'package:go_router/go_router.dart';

/// Unified checkout card screen showing offline static EAN-13 barcodes and
/// expiring/rotating QR codes across mobile, desktop, and PWA.
class LoyaltyCardsView extends StatefulWidget {
  const LoyaltyCardsView({
    super.key,
    this.initialSourceId,
    this.initialCardId,
    this.controller,
    this.wakeLock,
    this.openUrl,
  });

  final String? initialSourceId;
  final String? initialCardId;
  final LoyaltyCardsController? controller;
  final ScreenWakeLock? wakeLock;
  final Future<bool> Function(Uri)? openUrl;

  @override
  State<LoyaltyCardsView> createState() => _LoyaltyCardsViewState();
}

class _LoyaltyCardsViewState extends State<LoyaltyCardsView>
    with WidgetsBindingObserver {
  late final LoyaltyCardsController _controller;
  late final bool _ownsController;
  late final ScreenWakeLock _wakeLock;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _wakeLock = widget.wakeLock ?? createScreenWakeLock();
    unawaited(_wakeLock.acquire());

    _ownsController = widget.controller == null;
    _controller = widget.controller ?? getIt<LoyaltyCardsController>();
    unawaited(
      _controller.load(
        initialSourceId: widget.initialSourceId,
        initialCardId: widget.initialCardId,
      ),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_wakeLock.acquire());
    }
  }

  @override
  void didUpdateWidget(covariant LoyaltyCardsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialCardId != null &&
        widget.initialCardId != oldWidget.initialCardId) {
      unawaited(_controller.selectCard(widget.initialCardId!));
    } else if (widget.initialSourceId != null &&
        widget.initialSourceId != oldWidget.initialSourceId) {
      unawaited(_controller.selectSource(widget.initialSourceId!));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_wakeLock.release());
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  void _showErrorSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openAddSheet() async {
    final result = await ManualLoyaltyCardSheet.show(context);
    if (result == null || !mounted) return;
    try {
      await _controller.addManualStaticCard(
        chainName: result.chainName,
        ean13: result.ean13,
        sourceId: result.sourceId,
      );
    } catch (_) {
      _showErrorSnackBar('loyaltyCards.saveError'.tr());
    }
  }

  Future<void> _openEditSheet(LoyaltyCardEntry card) async {
    final result = await ManualLoyaltyCardSheet.show(
      context,
      initialCard: card,
    );
    if (result == null || !mounted) return;
    try {
      await _controller.updateManualStaticCard(
        id: card.id,
        chainName: result.chainName,
        ean13: result.ean13,
        sourceId: result.sourceId,
      );
    } catch (_) {
      _showErrorSnackBar('loyaltyCards.saveError'.tr());
    }
  }

  Future<void> _confirmDelete(LoyaltyCardEntry card) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('loyaltyCards.deleteCardTitle'.tr()),
        content: Text(
          'loyaltyCards.deleteCardConfirm'.tr(
            namedArgs: {'chain': card.chainName},
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text('common.cancel'.tr()),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text('common.delete'.tr()),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await _controller.deleteCard(card.id);
    } catch (_) {
      _showErrorSnackBar('loyaltyCards.deleteError'.tr());
    }
  }

  Future<void> _openWalletPass(WalletPassLink pass) async {
    final uri = Uri.tryParse(pass.url);
    if (uri == null || !isSafeExternalHttpsUri(uri)) {
      return;
    }
    final launcher = widget.openUrl ?? openExternalUrl;
    final opened = await launcher(uri);
    if (!mounted || opened) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'loyaltyCards.walletPassCopied'.tr(
            namedArgs: {'url': uri.toString()},
          ),
        ),
      ),
    );
  }

  void _navigateToConnectStore() {
    final router = GoRouter.maybeOf(context);
    if (router == null) return;
    final storeSyncOn = FeatureModuleScope.isEnabled(
      context,
      FeatureModuleIds.storePurchaseSync,
    );
    router.push(storeSyncOn ? '/settings/integrations' : '/settings');
  }

  @override
  Widget build(BuildContext context) {
    final router = GoRouter.maybeOf(context);
    final canPop = Navigator.canPop(context);

    return Scaffold(
      appBar: AppBar(
        leading: canPop || router == null
            ? null
            : IconButton(
                icon: const Icon(Icons.home_outlined),
                tooltip: 'loyaltyCards.backToDashboard'.tr(),
                onPressed: () => router.go('/dashboard'),
              ),
        title: Text('loyaltyCards.title'.tr()),
        actions: [
          IconButton(
            key: const Key('loyalty_cards_add_button'),
            icon: const Icon(Icons.add),
            tooltip: 'loyaltyCards.addCard'.tr(),
            onPressed: _openAddSheet,
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          if (_controller.isLoading && _controller.cards.isEmpty) {
            return const Center(child: CircularProgressIndicator());
          }
          if (_controller.cards.isEmpty) {
            return _EmptyLoyaltyCardsState(
              onAddManual: _openAddSheet,
              onConnectStore: _navigateToConnectStore,
            );
          }
          return _LoadedLoyaltyCardsBody(
            controller: _controller,
            onEditCard: _openEditSheet,
            onDeleteCard: _confirmDelete,
            onOpenWalletPass: _openWalletPass,
          );
        },
      ),
    );
  }
}

class _EmptyLoyaltyCardsState extends StatelessWidget {
  const _EmptyLoyaltyCardsState({
    required this.onAddManual,
    required this.onConnectStore,
  });

  final VoidCallback onAddManual;
  final VoidCallback onConnectStore;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(Material3Config.spacing24),
        child: ContentConstraint(
          maxWidth: AdaptiveLayout.pageMaxWidth,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.credit_card_outlined,
                size: 56,
                color: colorScheme.primary,
              ),
              const SizedBox(height: Material3Config.spacing16),
              Text(
                'loyaltyCards.emptyTitle'.tr(),
                style: theme.textTheme.headlineSmall,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: Material3Config.spacing8),
              Text(
                'loyaltyCards.emptySubtitle'.tr(),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: Material3Config.spacing24),
              FilledButton.icon(
                key: const Key('empty_add_manual_card_button'),
                onPressed: onAddManual,
                icon: const Icon(Icons.add),
                label: Text('loyaltyCards.addManualAction'.tr()),
              ),
              const SizedBox(height: Material3Config.spacing12),
              OutlinedButton.icon(
                key: const Key('empty_connect_store_button'),
                onPressed: onConnectStore,
                icon: const Icon(Icons.store_outlined),
                label: Text('loyaltyCards.connectStoreAction'.tr()),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LoadedLoyaltyCardsBody extends StatelessWidget {
  const _LoadedLoyaltyCardsBody({
    required this.controller,
    required this.onEditCard,
    required this.onDeleteCard,
    required this.onOpenWalletPass,
  });

  final LoyaltyCardsController controller;
  final Future<void> Function(LoyaltyCardEntry card) onEditCard;
  final Future<void> Function(LoyaltyCardEntry card) onDeleteCard;
  final Future<void> Function(WalletPassLink pass) onOpenWalletPass;

  String _modeLabel(LoyaltyCodeMode mode) => switch (mode) {
    LoyaltyCodeMode.bonusId => 'loyaltyCards.modeBonus'.tr(),
    LoyaltyCodeMode.payment => 'loyaltyCards.modePayment'.tr(),
    LoyaltyCodeMode.membership => 'loyaltyCards.modeMembership'.tr(),
    LoyaltyCodeMode.staticOffline => 'loyaltyCards.modeStaticOffline'.tr(),
  };

  String _walletPassLabel(WalletPassLink pass) {
    if (pass.label != null && pass.label!.trim().isNotEmpty) {
      return pass.label!;
    }
    return switch (pass.platform) {
      WalletPassPlatform.googleWallet => 'loyaltyCards.addToGoogleWallet'.tr(),
      WalletPassPlatform.appleWallet => 'loyaltyCards.addToAppleWallet'.tr(),
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final activeCard = controller.activeCard;
    if (activeCard == null) return const SizedBox.shrink();

    final activeCode = controller.activeCode;
    final remaining = controller.remaining;
    final progress = controller.remainingProgress;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(Material3Config.spacing20),
      child: ContentConstraint(
        maxWidth: AdaptiveLayout.pageMaxWidth,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final card in controller.cards) ...[
                    ChoiceChip(
                      avatar: Icon(
                        card.supportsRotatingQr
                            ? Icons.qr_code_2
                            : Icons.barcode_reader,
                        size: 18,
                      ),
                      label: Text(card.chainName),
                      selected: card.id == activeCard.id,
                      onSelected: (_) => controller.selectCard(card.id),
                    ),
                    const SizedBox(width: Material3Config.spacing8),
                  ],
                ],
              ),
            ),
            const SizedBox(height: Material3Config.spacing16),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        activeCard.chainName,
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (activeCode?.memberLabel != null)
                        Text(
                          activeCode!.memberLabel!,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                if (activeCard.isManualStatic) ...[
                  IconButton(
                    key: const Key('edit_manual_card_button'),
                    icon: const Icon(Icons.edit_outlined),
                    tooltip: 'loyaltyCards.editCardTitle'.tr(),
                    onPressed: () => onEditCard(activeCard),
                  ),
                  IconButton(
                    key: const Key('delete_manual_card_button'),
                    icon: const Icon(Icons.delete_outline),
                    tooltip: 'common.delete'.tr(),
                    onPressed: () => onDeleteCard(activeCard),
                  ),
                ],
              ],
            ),
            if (activeCard.supportsRotatingQr &&
                controller.availableModes.length > 1) ...[
              const SizedBox(height: Material3Config.spacing12),
              Wrap(
                spacing: Material3Config.spacing8,
                runSpacing: Material3Config.spacing8,
                children: [
                  for (final mode in controller.availableModes)
                    ChoiceChip(
                      label: Text(_modeLabel(mode)),
                      selected: controller.selectedMode == mode,
                      onSelected: (_) => controller.selectMode(mode),
                    ),
                ],
              ),
            ],
            const SizedBox(height: Material3Config.spacing16),
            if (controller.isCapabilityUnavailable) ...[
              _StatusBanner(
                backgroundColor: colorScheme.secondaryContainer,
                foregroundColor: colorScheme.onSecondaryContainer,
                icon: Icons.cloud_off_outlined,
                message: controller.isShowingCachedStaticFallback
                    ? 'loyaltyCards.unavailableWithFallback'.tr()
                    : 'loyaltyCards.temporarilyUnavailable'.tr(),
              ),
              const SizedBox(height: Material3Config.spacing12),
            ] else if (controller.codeError != null) ...[
              _StatusBanner(
                backgroundColor: colorScheme.errorContainer,
                foregroundColor: colorScheme.onErrorContainer,
                icon: controller.isOfflineError
                    ? Icons.wifi_off_outlined
                    : Icons.error_outline,
                message: controller.isOfflineError
                    ? 'loyaltyCards.offlineError'.tr()
                    : 'loyaltyCards.fetchError'.tr(),
                actionLabel: 'loyaltyCards.retry'.tr(),
                onAction: controller.refreshActiveCode,
              ),
              const SizedBox(height: Material3Config.spacing12),
            ],
            Card(
              key: const Key('loyalty_scanner_surface'),
              color: Colors.white,
              elevation: Material3Config.elevationLevel1,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(
                  Material3Config.radiusLarge,
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.all(Material3Config.spacing20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (controller.loadingCode && activeCode == null)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 48),
                        child: CircularProgressIndicator(),
                      )
                    else if (activeCode != null)
                      _CodeSurfaceBody(payload: activeCode)
                    else
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 32),
                        child: Text(
                          controller.isCapabilityUnavailable
                              ? 'loyaltyCards.temporarilyUnavailable'.tr()
                              : 'loyaltyCards.noCodeAvailable'.tr(),
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.black87),
                        ),
                      ),
                    if (activeCode != null &&
                        !activeCode.isStatic &&
                        remaining != null) ...[
                      const SizedBox(height: Material3Config.spacing16),
                      Row(
                        children: [
                          const Icon(
                            Icons.timer_outlined,
                            size: 18,
                            color: Colors.black87,
                          ),
                          const SizedBox(width: Material3Config.spacing6),
                          Expanded(
                            child: Text(
                              'loyaltyCards.expiresIn'.tr(
                                namedArgs: {
                                  'seconds': '${remaining.inSeconds}',
                                },
                              ),
                              style: const TextStyle(
                                color: Colors.black87,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          TextButton.icon(
                            key: const Key('refresh_loyalty_code_button'),
                            onPressed: controller.loadingCode
                                ? null
                                : controller.refreshActiveCode,
                            icon: const Icon(Icons.refresh, size: 18),
                            label: Text('loyaltyCards.refresh'.tr()),
                          ),
                        ],
                      ),
                      if (progress != null) ...[
                        const SizedBox(height: Material3Config.spacing6),
                        LinearProgressIndicator(value: progress),
                      ],
                    ] else if (activeCode != null && activeCode.isStatic) ...[
                      const SizedBox(height: Material3Config.spacing12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(
                            Icons.offline_pin_outlined,
                            size: 16,
                            color: Colors.black54,
                          ),
                          const SizedBox(width: Material3Config.spacing6),
                          Text(
                            'loyaltyCards.offlineReady'.tr(),
                            style: const TextStyle(
                              color: Colors.black54,
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (controller.activeWalletPasses.isNotEmpty) ...[
              const SizedBox(height: Material3Config.spacing16),
              Wrap(
                spacing: Material3Config.spacing8,
                runSpacing: Material3Config.spacing8,
                alignment: WrapAlignment.center,
                children: [
                  for (final pass in controller.activeWalletPasses)
                    OutlinedButton.icon(
                      key: Key('wallet_pass_button_${pass.platform.name}'),
                      onPressed: () => onOpenWalletPass(pass),
                      icon: const Icon(Icons.wallet_outlined),
                      label: Text(_walletPassLabel(pass)),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CodeSurfaceBody extends StatelessWidget {
  const _CodeSurfaceBody({required this.payload});

  final LoyaltyCodePayload payload;

  @override
  Widget build(BuildContext context) {
    if (payload.format == LoyaltyCodeFormat.qr) {
      return Center(child: QrCodeWidget(data: payload.value));
    }
    if (payload.format == LoyaltyCodeFormat.ean13 &&
        isValidEan13(payload.value)) {
      return Ean13BarcodeWidget(digits: payload.value);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: SelectableText(
        payload.value,
        textAlign: TextAlign.center,
        style: const TextStyle(
          color: Colors.black,
          fontFamily: 'monospace',
          fontSize: 20,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.5,
        ),
      ),
    );
  }
}

class _StatusBanner extends StatelessWidget {
  const _StatusBanner({
    required this.backgroundColor,
    required this.foregroundColor,
    required this.icon,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final Color backgroundColor;
  final Color foregroundColor;
  final IconData icon;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: backgroundColor,
      borderRadius: BorderRadius.circular(Material3Config.radiusMedium),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: Material3Config.spacing16,
          vertical: Material3Config.spacing12,
        ),
        child: Row(
          children: [
            Icon(icon, color: foregroundColor),
            const SizedBox(width: Material3Config.spacing12),
            Expanded(
              child: Text(
                message,
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(color: foregroundColor),
              ),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(width: Material3Config.spacing8),
              TextButton(
                key: const Key('loyalty_retry_button'),
                onPressed: onAction,
                child: Text(actionLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
