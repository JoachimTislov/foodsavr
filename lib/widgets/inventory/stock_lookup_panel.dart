import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../constants/material3_config.dart';
import '../../contracts/ids.dart';
import '../../interfaces/i_auth_service.dart';
import '../../services/stock_lookup_service.dart';
import '../../utils/barcode_validator.dart';
import '../common/inline_submit_field.dart';

/// Read-only single-item lookup of registered stock (#795): search by name
/// or barcode and see the in-stock quantity and the soonest expiry, or a
/// localized "not registered". The panel never writes; adding or
/// registering the item is the explicit [onAdd] action.
class StockLookupPanel extends StatefulWidget {
  /// Looked up as soon as the panel appears, for example a scanned barcode.
  final String? initialQuery;

  /// The explicit add/register action; the lookup itself never writes.
  final VoidCallback onAdd;

  final StockLookupService lookup;
  final IAuthService authService;

  const StockLookupPanel({
    super.key,
    this.initialQuery,
    required this.onAdd,
    required this.lookup,
    required this.authService,
  });

  @override
  State<StockLookupPanel> createState() => _StockLookupPanelState();
}

class _StockLookupPanelState extends State<StockLookupPanel> {
  static const _minNameLength = 2;
  static final _numeric = RegExp(r'^[0-9]+$');

  final _controller = TextEditingController();
  bool _loading = false;

  /// Drops answers to a query the user has since changed.
  int _sequence = 0;
  StockLookupResult? _result;

  /// The controller also reports selection changes; only new text resets.
  String _lastText = '';

  @override
  void initState() {
    super.initState();
    if (widget.initialQuery case final query?) {
      _controller.text = query;
      _lastText = query;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _lookUp();
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String get _text => _controller.text.trim();

  bool get _canLookUp {
    if (_loading) return false;
    final normalized = BarcodeValidator.normalize(_text);
    return _numeric.hasMatch(normalized)
        ? BarcodeValidator.isUsable(normalized)
        : _text.length >= _minNameLength;
  }

  void _onChanged(String value) {
    if (value == _lastText) return;
    setState(() {
      _lastText = value;
      _sequence++;
      _loading = false;
      _result = null;
    });
  }

  Future<void> _lookUp() async {
    if (!_canLookUp) return;
    final query = _text;
    final sequence = ++_sequence;
    setState(() {
      _loading = true;
      _result = null;
    });
    final userId = widget.authService.getUserId();
    final result = userId == null
        ? const StockLookupNotRegistered()
        : await widget.lookup.lookup(OwnerId(userId), query);
    if (!mounted || sequence != _sequence) return;
    setState(() {
      _loading = false;
      _result = result;
    });
  }

  String _formatDate(DateTime date) => DateFormat.MMMd().format(date);

  Widget _matchResult(BuildContext context, StockLookupMatch match) {
    final theme = Theme.of(context);
    final mutedStyle = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final expiry = match.soonestExpiry;
    final datedBatches = match.batches
        .where((batch) => batch.expiryDate != null)
        .toList();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const ExcludeSemantics(
            child: Icon(Icons.inventory_2_outlined),
          ),
          title: Text(match.name),
          subtitle: Text(
            'inventory.lookup.inStock'.tr(
              namedArgs: {'quantity': '${match.quantity}'},
            ),
          ),
        ),
        Semantics(
          container: true,
          liveRegion: true,
          child: Text(
            expiry == null
                ? 'inventory.lookup.noExpiry'.tr()
                : 'inventory.lookup.soonestExpiry'.tr(
                    namedArgs: {'date': _formatDate(expiry)},
                  ),
            style: mutedStyle,
          ),
        ),
        if (datedBatches.length > 1) ...[
          const SizedBox(height: Material3Config.spacing8),
          Wrap(
            spacing: Material3Config.spacing8,
            runSpacing: Material3Config.spacing8,
            children: [
              for (final batch in datedBatches)
                Chip(
                  label: Text(
                    'batchExpiry.registeredItem'.tr(
                      namedArgs: {
                        'quantity': '${batch.quantity}',
                        'date': _formatDate(batch.expiryDate!),
                      },
                    ),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mutedStyle = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final result = _result;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InlineSubmitField(
          controller: _controller,
          textInputAction: TextInputAction.search,
          autocorrect: false,
          icon: Icons.arrow_forward,
          tooltip: 'inventory.lookup.search'.tr(),
          canSubmit: (_) => _canLookUp,
          onSubmit: _lookUp,
          onChanged: _onChanged,
          decoration: InputDecoration(
            labelText: 'inventory.lookup.field'.tr(),
            prefixIcon: const Icon(Icons.search),
            border: const OutlineInputBorder(),
          ),
        ),
        if (_loading) ...[
          const SizedBox(height: Material3Config.spacing8),
          const LinearProgressIndicator(),
        ],
        if (result != null) ...[
          const SizedBox(height: Material3Config.spacing8),
          switch (result) {
            StockLookupMatch match => _matchResult(context, match),
            StockLookupNotRegistered() => Semantics(
              container: true,
              liveRegion: true,
              child: Text(
                'inventory.lookup.notRegistered'.tr(),
                style: mutedStyle,
              ),
            ),
          },
          const SizedBox(height: Material3Config.spacing8),
          FilledButton.icon(
            onPressed: widget.onAdd,
            icon: const Icon(Icons.add),
            label: Text('inventory.lookup.add'.tr()),
          ),
        ],
      ],
    );
  }
}
