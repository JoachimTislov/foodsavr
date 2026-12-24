import 'package:flutter/material.dart';
import 'package:widgetbook/widgetbook.dart';

import '../feedback/feedback_button.dart';

/// Overlays a GitHub-issue action on every Widgetbook use case.
class FeedbackAddon extends WidgetbookAddon<bool> {
  FeedbackAddon() : super(name: 'Feedback');

  @override
  List<Field> get fields => const [];

  @override
  bool valueFromQueryGroup(Map<String, String> group) => true;

  @override
  Widget buildUseCase(BuildContext context, Widget child, bool setting) {
    return Stack(
      fit: StackFit.expand,
      children: [child, const WidgetbookFeedbackButton()],
    );
  }
}
