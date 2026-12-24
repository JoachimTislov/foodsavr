import 'package:flutter_test/flutter_test.dart';

import '../../tool/widgetbook/feedback/github_issue.dart';

void main() {
  test(
    'feedback opens a prefilled GitHub issue form with the channel label',
    () {
      final uri = widgetbookFeedbackIssueUri(
        story: 'Dashboard / DashboardView',
        knobs: 'theme=Light\nviewport=Compact (390×844)',
        channel: 'daily',
        sha: 'abc123',
        url: 'https://example.test/widgetbook/#/?path=dashboard',
      );

      expect(uri.scheme, 'https');
      expect(uri.host, 'github.com');
      expect(uri.path, '/JoachimTislov/foodsavr/issues/new');
      expect(uri.queryParameters['template'], 'widgetbook-feedback.yml');
      expect(uri.queryParameters['labels'], 'channel/daily,area/ui');
      expect(uri.queryParameters['story'], 'Dashboard / DashboardView');
      expect(uri.queryParameters['knobs'], contains('theme=Light'));
      expect(uri.queryParameters['channel'], 'daily');
      expect(uri.queryParameters['sha'], 'abc123');
      expect(uri.queryParameters['url'], contains('/widgetbook/'));
      expect(
        uri.queryParameters['title'],
        'Widgetbook: Dashboard / DashboardView',
      );
      expect(uri.toString(), isNot(contains('mailto:')));
    },
  );

  test('unknown channels fall back to develop rather than a title prefix', () {
    expect(widgetbookChannelLabel('local'), 'channel/develop');
    expect(widgetbookChannelName('weekly'), 'weekly');
    final uri = widgetbookFeedbackIssueUri(
      story: 'Dashboard / DashboardView',
      knobs: '(none)',
      channel: 'local',
      sha: 'abc123',
      url: 'https://example.test/widgetbook/',
    );
    expect(
      uri.queryParameters['title'],
      'Widgetbook: Dashboard / DashboardView',
    );
    expect(uri.queryParameters['labels'], 'channel/develop,area/ui');
    expect(uri.queryParameters['title'], isNot(startsWith('local')));
  });

  test('knob maps are serialized in label order', () {
    expect(
      describeWidgetbookKnobs({'viewport': '390', 'theme': 'Dark'}),
      'theme=Dark\nviewport=390',
    );
    expect(describeWidgetbookKnobs(const {}), '(none)');
  });
}
