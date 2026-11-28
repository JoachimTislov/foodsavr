import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../constants/changelog.dart';
import '../widgets/common/document_body.dart';
import '../widgets/common/url_modal_dialog.dart';

/// User-facing changes, newest first, grouped by the date they were made.
class ChangelogView extends StatefulWidget {
  const ChangelogView({super.key});

  @override
  State<ChangelogView> createState() => _ChangelogViewState();
}

class _ChangelogViewState extends State<ChangelogView> {
  Future<String>? _changelog;
  String? _languageCode;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final languageCode = context.locale.languageCode;
    if (languageCode != _languageCode) {
      _languageCode = languageCode;
      _changelog = Changelog.load(languageCode).then(
        (text) =>
            Changelog.formatDates(text, DateFormat.yMMMMd(languageCode).format),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return UrlModalDialog(
      title: 'changelog.title'.tr(),
      icon: Icons.new_releases_outlined,
      child: FutureBuilder<String>(
        future: _changelog,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Text('legal.load_error'.tr());
          }
          final text = snapshot.data;
          if (text == null) {
            return const SizedBox(
              height: 160,
              child: Center(child: CircularProgressIndicator()),
            );
          }
          return DocumentBody(content: text);
        },
      ),
    );
  }
}
