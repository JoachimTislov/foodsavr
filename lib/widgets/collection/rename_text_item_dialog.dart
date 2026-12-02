import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// Asks for a new name for a free-text shopping-list item.
class RenameTextItemDialog extends StatefulWidget {
  final String name;

  const RenameTextItemDialog._(this.name);

  /// Returns the new name, or null when it was cancelled or left blank.
  static Future<String?> show(BuildContext context, String name) async {
    final result = await showDialog<String>(
      context: context,
      builder: (_) => RenameTextItemDialog._(name),
    );
    final trimmed = result?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }

  @override
  State<RenameTextItemDialog> createState() => _RenameTextItemDialogState();
}

class _RenameTextItemDialogState extends State<RenameTextItemDialog> {
  late final _controller = TextEditingController(text: widget.name);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    if (_controller.text.trim().isEmpty) return;
    Navigator.pop(context, _controller.text);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('collection.textItem.edit'.tr()),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: 200,
        onSubmitted: (_) => _save(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('common.cancel'.tr()),
        ),
        ValueListenableBuilder(
          valueListenable: _controller,
          builder: (context, value, _) => FilledButton(
            onPressed: value.text.trim().isEmpty ? null : _save,
            child: Text('common.save'.tr()),
          ),
        ),
      ],
    );
  }
}
