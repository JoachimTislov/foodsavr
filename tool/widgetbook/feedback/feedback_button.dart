import 'package:flutter/material.dart';
import 'package:widgetbook/widgetbook.dart';

import 'github_issue.dart';
import 'open_github_issue.dart';

/// Per-screen action that opens GitHub's new-issue form for this use case.
class WidgetbookFeedbackButton extends StatelessWidget {
  const WidgetbookFeedbackButton({super.key});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Align(
        alignment: Alignment.topRight,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: FilledButton.tonalIcon(
            onPressed: () => openGithubIssue(_issueUri(context)),
            icon: const Icon(Icons.feedback_outlined, size: 18),
            label: const Text('Report issue'),
          ),
        ),
      ),
    );
  }

  Uri _issueUri(BuildContext context) {
    final state = WidgetbookState.maybeOf(context);
    final story = (state?.path?.trim().isNotEmpty ?? false)
        ? state!.path!
        : 'catalog';
    final knobs = describeWidgetbookKnobs(state?.queryParams ?? const {});
    return widgetbookFeedbackIssueUri(
      story: story,
      knobs: knobs,
      channel: widgetbookChannelDefine,
      sha: widgetbookShaDefine,
      url: Uri.base.toString(),
    );
  }
}
