import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:foodsavr/constants/material3_config.dart';
import 'package:foodsavr/features/loyalty_cards/models/loyalty_card_entry.dart';
import 'package:foodsavr/features/loyalty_cards/utils/ean13_encoder.dart';
import 'package:foodsavr/widgets/common/adaptive_sheet.dart';

/// User-submitted details for a local-only static EAN-13 loyalty card.
final class ManualLoyaltyCardInput {
  const ManualLoyaltyCardInput({
    required this.chainName,
    required this.ean13,
    this.sourceId,
  });

  final String chainName;
  final String ean13;
  final String? sourceId;
}

class _PresetChain {
  const _PresetChain(this.sourceId, this.label);

  final String sourceId;
  final String label;
}

const _presetChains = <_PresetChain>[
  _PresetChain('rema', 'Rema 1000'),
  _PresetChain('coop', 'Coop'),
  _PresetChain('trumf', 'Trumf'),
];

/// Adaptive modal sheet/dialog for adding or editing a manual static EAN-13 card.
class ManualLoyaltyCardSheet extends StatefulWidget {
  const ManualLoyaltyCardSheet({super.key, this.initialCard});

  final LoyaltyCardEntry? initialCard;

  static Future<ManualLoyaltyCardInput?> show(
    BuildContext context, {
    LoyaltyCardEntry? initialCard,
  }) => AdaptiveSheet.show<ManualLoyaltyCardInput>(
    context,
    builder: (_) => ManualLoyaltyCardSheet(initialCard: initialCard),
  );

  @override
  State<ManualLoyaltyCardSheet> createState() => _ManualLoyaltyCardSheetState();
}

class _ManualLoyaltyCardSheetState extends State<ManualLoyaltyCardSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _chainController;
  late final TextEditingController _eanController;
  String? _selectedSourceId;
  String? _liveEanError;

  bool get _isEditing => widget.initialCard != null;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialCard;
    _chainController = TextEditingController(text: initial?.chainName ?? '');
    _eanController = TextEditingController(
      text: initial?.staticPayload?.value ?? '',
    );
    _selectedSourceId = _matchingPresetSourceId(initial);
  }

  String? _matchingPresetSourceId(LoyaltyCardEntry? entry) {
    if (entry == null) return null;
    for (final preset in _presetChains) {
      if (preset.sourceId == entry.sourceId) return preset.sourceId;
    }
    return null;
  }

  @override
  void dispose() {
    _chainController.dispose();
    _eanController.dispose();
    super.dispose();
  }

  void _selectPreset(_PresetChain? preset) {
    setState(() {
      if (preset == null) {
        _selectedSourceId = null;
      } else {
        _selectedSourceId = preset.sourceId;
        _chainController.text = preset.label;
      }
    });
  }

  String? _validateEan(String? raw) {
    final digits = (raw ?? '').trim();
    if (digits.length != 13) {
      return 'loyaltyCards.eanLengthError'.tr();
    }
    if (!isValidEan13(digits)) {
      return 'loyaltyCards.eanChecksumError'.tr();
    }
    return null;
  }

  void _onEanChanged(String value) {
    final trimmed = value.trim();
    setState(() {
      if (trimmed.isEmpty) {
        _liveEanError = null;
      } else if (trimmed.length == 13 && !isValidEan13(trimmed)) {
        _liveEanError = 'loyaltyCards.eanChecksumError'.tr();
      } else {
        _liveEanError = null;
      }
    });
  }

  void _submit() {
    final valid = _formKey.currentState?.validate() ?? false;
    if (!valid) return;
    Navigator.of(context).pop(
      ManualLoyaltyCardInput(
        chainName: _chainController.text.trim(),
        ean13: _eanController.text.trim(),
        sourceId: _selectedSourceId,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      child: Form(
        key: _formKey,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _isEditing
                  ? 'loyaltyCards.editCardTitle'.tr()
                  : 'loyaltyCards.addCardTitle'.tr(),
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: Material3Config.spacing8),
            Text(
              'loyaltyCards.manualCardHint'.tr(),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: Material3Config.spacing16),
            Wrap(
              spacing: Material3Config.spacing8,
              runSpacing: Material3Config.spacing8,
              children: [
                for (final preset in _presetChains)
                  ChoiceChip(
                    label: Text(preset.label),
                    selected: _selectedSourceId == preset.sourceId,
                    onSelected: (_) => _selectPreset(preset),
                  ),
                ChoiceChip(
                  label: Text('loyaltyCards.chainPresetCustom'.tr()),
                  selected: _selectedSourceId == null,
                  onSelected: (_) => _selectPreset(null),
                ),
              ],
            ),
            const SizedBox(height: Material3Config.spacing16),
            TextFormField(
              key: const Key('manual_card_chain_field'),
              controller: _chainController,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(
                labelText: 'loyaltyCards.chainNameLabel'.tr(),
                border: const OutlineInputBorder(),
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'loyaltyCards.chainNameRequired'.tr();
                }
                return null;
              },
            ),
            const SizedBox(height: Material3Config.spacing12),
            TextFormField(
              key: const Key('manual_card_ean_field'),
              controller: _eanController,
              keyboardType: TextInputType.number,
              maxLength: 13,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                labelText: 'loyaltyCards.eanFieldLabel'.tr(),
                hintText: 'loyaltyCards.eanFieldHint'.tr(),
                errorText: _liveEanError,
                border: const OutlineInputBorder(),
              ),
              onChanged: _onEanChanged,
              validator: _validateEan,
              onFieldSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: Material3Config.spacing16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text('common.cancel'.tr()),
                ),
                const SizedBox(width: Material3Config.spacing8),
                FilledButton(
                  key: const Key('manual_card_save_button'),
                  onPressed: _submit,
                  child: Text('common.save'.tr()),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
