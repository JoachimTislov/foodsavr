import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../utils/shopping_list_parser.dart';

/// A field that adds typed shopping-list items without creating products.
class AddTextItemField extends StatefulWidget {
  /// Saves the items; false keeps the text for another attempt.
  final Future<bool> Function(List<ParsedShoppingItem> items) onAdd;

  const AddTextItemField({super.key, required this.onAdd});

  @override
  State<AddTextItemField> createState() => _AddTextItemFieldState();
}

class _AddTextItemFieldState extends State<AddTextItemField> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  bool _saving = false;

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    final text = _controller.text;
    final items = ShoppingListParser.parse(text, skipChecked: false);
    if (items.isEmpty) return;
    _saving = true;
    final saved = await widget.onAdd(items);
    _saving = false;
    if (!mounted) return;
    // Text typed while saving is kept.
    if (saved && _controller.text == text) _controller.clear();
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _controller,
      focusNode: _focus,
      textInputAction: TextInputAction.done,
      textCapitalization: TextCapitalization.sentences,
      onSubmitted: (_) => _submit(),
      decoration: InputDecoration(
        hintText: 'collection.textItem.hint'.tr(),
        border: const OutlineInputBorder(),
        isDense: true,
        suffixIcon: IconButton(
          icon: const Icon(Icons.add),
          tooltip: 'collection.textItem.add'.tr(),
          onPressed: _submit,
        ),
      ),
    );
  }
}
