import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../constants/legal_docs.dart';
import '../constants/public_routes.dart';
import '../widgets/common/document_body.dart';
import '../widgets/common/url_modal_dialog.dart';

class LegalDocumentView extends StatefulWidget {
  const LegalDocumentView({
    super.key,
    required this.document,
    this.environment,
  });

  final LegalDoc document;

  /// Legal environment whose manifest is shown; the running one when null.
  final String? environment;

  @override
  State<LegalDocumentView> createState() => _LegalDocumentViewState();
}

class _LegalDocumentViewState extends State<LegalDocumentView> {
  Future<String>? _documentFuture;
  String? _loadedLanguageCode;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ensureLoaded();
  }

  @override
  void didUpdateWidget(covariant LegalDocumentView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.document != widget.document ||
        oldWidget.environment != widget.environment) {
      _documentFuture = null;
      _ensureLoaded();
    }
  }

  void _ensureLoaded() {
    final languageCode = context.locale.languageCode;
    if (_documentFuture == null || _loadedLanguageCode != languageCode) {
      _loadedLanguageCode = languageCode;
      _documentFuture = LegalDocs.load(
        widget.document,
        languageCode,
        environment: widget.environment,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final (title, icon, otherDocLink) = switch (widget.document) {
      LegalDoc.privacy => (
        'common.privacy_notice'.tr(),
        Icons.privacy_tip_outlined,
        UrlModalLink(
          label: 'common.terms_of_service'.tr(),
          location: PublicRoutes.terms,
        ),
      ),
      LegalDoc.terms => (
        'common.terms_of_service'.tr(),
        Icons.gavel_outlined,
        UrlModalLink(
          label: 'common.privacy_notice'.tr(),
          location: PublicRoutes.privacy,
        ),
      ),
    };

    return UrlModalDialog(
      title: title,
      icon: icon,
      footerLinks: [otherDocLink],
      child: FutureBuilder<String>(
        future: _documentFuture,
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
