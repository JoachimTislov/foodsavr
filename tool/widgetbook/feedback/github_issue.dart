/// Builds a GitHub new-issue URL for Widgetbook design feedback.
///
/// Static Hosting cannot create the issue; the reviewer submits GitHub's form.
library;

import 'package:widgetbook/widgetbook.dart';

const String githubFeedbackOwner = 'JoachimTislov';
const String githubFeedbackRepo = 'foodsavr';
const String githubFeedbackTemplate = 'widgetbook-feedback.yml';
const List<String> widgetbookChannels = [
  'develop',
  'daily',
  'weekly',
  'stable',
];

const String widgetbookChannelDefine = String.fromEnvironment(
  'WIDGETBOOK_CHANNEL',
  defaultValue: 'develop',
);
const String widgetbookShaDefine = String.fromEnvironment('WIDGETBOOK_SHA');

/// Channel label used by the GitHub form prefill (`channel/develop`, …).
String widgetbookChannelLabel([String channel = widgetbookChannelDefine]) {
  final normalized = channel.trim().toLowerCase();
  if (widgetbookChannels.contains(normalized)) {
    return 'channel/$normalized';
  }
  return 'channel/develop';
}

String widgetbookChannelName([String channel = widgetbookChannelDefine]) {
  return widgetbookChannelLabel(channel).substring('channel/'.length);
}

/// Native GitHub issue form with story, knobs, channel, SHA, and URL prefilled.
Uri widgetbookFeedbackIssueUri({
  required String story,
  required String knobs,
  required String channel,
  required String sha,
  required String url,
}) {
  final channelName = widgetbookChannelName(channel);
  return Uri.https(
    'github.com',
    '/$githubFeedbackOwner/$githubFeedbackRepo/issues/new',
    {
      'template': githubFeedbackTemplate,
      'labels': '${widgetbookChannelLabel(channelName)},area/ui',
      'title': 'Widgetbook: $story',
      'story': story,
      'knobs': knobs,
      'channel': channelName,
      'sha': sha,
      'url': url,
    },
  );
}

String describeWidgetbookKnobs(Map<String, String> queryParams) {
  if (queryParams.isEmpty) return '(none)';
  final keys = queryParams.keys.toList()..sort();
  return [for (final key in keys) '$key=${queryParams[key]}'].join('\n');
}

/// Live addon and knob values, including defaults that are not yet in the URL.
String describeWidgetbookState(WidgetbookState? state) {
  if (state == null) return '(none)';
  final values = <String, String>{};
  for (final addon in state.addons ?? const <WidgetbookAddon>[]) {
    if (addon.fields.isEmpty) continue;
    final group = FieldCodec.decodeQueryGroup(
      state.queryParams[addon.groupName],
    );
    final resolved = addon.valueFromQueryGroup(group);
    values[addon.groupName] = resolved?.toString() ?? '(none)';
  }
  for (final label in state.knobs.keys) {
    final knob = state.knobs[label];
    if (knob == null) continue;
    final group = FieldCodec.decodeQueryGroup(state.queryParams['knobs']);
    final resolved = knob.valueFromQueryGroup(group);
    values['knob.$label'] = resolved?.toString() ?? '(none)';
  }
  return describeWidgetbookKnobs(values);
}
