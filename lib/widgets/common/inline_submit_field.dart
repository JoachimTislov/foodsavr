import 'package:flutter/material.dart';

/// A text field with its submit button inside. The button and the keyboard
/// action do nothing while the input is blank, so every inline add behaves the
/// same.
class InlineSubmitField extends StatelessWidget {
  final TextEditingController controller;

  /// Runs on the button and the keyboard action when the input can be sent.
  final VoidCallback onSubmit;

  /// Names the submit button.
  final String tooltip;
  final IconData icon;

  /// Further limits what counts as input; blank text never does.
  final bool Function(String text)? canSubmit;

  /// False where a separate button below the field submits.
  final bool showButton;

  /// The field's own decoration; the submit button becomes its suffix.
  final InputDecoration decoration;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;
  final TextInputAction textInputAction;
  final TextCapitalization textCapitalization;
  final bool autocorrect;

  const InlineSubmitField({
    super.key,
    required this.controller,
    required this.onSubmit,
    required this.tooltip,
    this.icon = Icons.add,
    this.canSubmit,
    this.showButton = true,
    this.decoration = const InputDecoration(),
    this.focusNode,
    this.onChanged,
    this.textInputAction = TextInputAction.done,
    this.textCapitalization = TextCapitalization.none,
    this.autocorrect = true,
  });

  bool get _ready {
    final text = controller.text;
    return text.trim().isNotEmpty && (canSubmit?.call(text) ?? true);
  }

  void _submit() {
    if (_ready) onSubmit();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: controller,
      builder: (context, _, _) => TextField(
        controller: controller,
        focusNode: focusNode,
        onChanged: onChanged,
        onSubmitted: (_) => _submit(),
        textInputAction: textInputAction,
        textCapitalization: textCapitalization,
        autocorrect: autocorrect,
        decoration: showButton
            ? decoration.copyWith(
                suffixIcon: IconButton(
                  icon: Icon(icon),
                  tooltip: tooltip,
                  onPressed: _ready ? _submit : null,
                ),
              )
            : decoration,
      ),
    );
  }
}
