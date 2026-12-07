import 'dart:convert';

import 'package:flutter/services.dart' show AssetBundle, rootBundle;

import '../utils/config.dart';

/// The legal document a screen or route shows. Each environment's manifest
/// decides which document backs it (see [LegalDocumentManifest.documentFor]).
enum LegalDoc { privacy, terms }

/// Document kinds of `specs/schemas/legal-documents.schema.json`.
enum LegalDocumentKind { tester, privacy, terms, subscription }

/// The operator named by a manifest (ADR 0009).
class LegalOperator {
  const LegalOperator({
    required this.kind,
    required this.jurisdiction,
    required this.contactEmail,
  });

  factory LegalOperator.fromJson(Map<String, dynamic> json) => LegalOperator(
    kind: json['kind'] as String,
    jurisdiction: json['jurisdiction'] as String,
    contactEmail: json['contactEmail'] as String,
  );

  final String kind;
  final String jurisdiction;
  final String contactEmail;
}

/// One versioned document of a manifest, with a text path per locale.
class LegalDocument {
  const LegalDocument({
    required this.kind,
    required this.version,
    required this.effectiveFrom,
    required this.materialChange,
    required this.locales,
    this.publicPath,
  });

  factory LegalDocument.fromJson(Map<String, dynamic> json) => LegalDocument(
    kind: LegalDocumentKind.values.byName(json['kind'] as String),
    version: json['version'] as int,
    effectiveFrom: DateTime.parse(json['effectiveFrom'] as String),
    materialChange: json['materialChange'] as bool,
    locales: Map<String, String>.from(json['locales'] as Map),
    publicPath: json['publicPath'] as String?,
  );

  final LegalDocumentKind kind;
  final int version;
  final DateTime effectiveFrom;
  final bool materialChange;
  final Map<String, String> locales;
  final String? publicPath;

  /// Asset path of the text in [languageCode], falling back to English.
  String assetPathFor(String languageCode) =>
      locales[languageCode] ?? locales['en']!;
}

/// The legal document set of one environment.
class LegalDocumentManifest {
  const LegalDocumentManifest({
    required this.environment,
    required this.operator,
    required this.documents,
  });

  factory LegalDocumentManifest.fromJson(Map<String, dynamic> json) =>
      LegalDocumentManifest(
        environment: json['environment'] as String,
        operator: LegalOperator.fromJson(
          json['operator'] as Map<String, dynamic>,
        ),
        documents: [
          for (final document in json['documents'] as List)
            LegalDocument.fromJson(document as Map<String, dynamic>),
        ],
      );

  final String environment;
  final LegalOperator operator;
  final List<LegalDocument> documents;

  /// The document behind [document]: outside production the tester terms
  /// stand in for the terms of service.
  LegalDocument documentFor(LegalDoc document) {
    final kinds = switch (document) {
      LegalDoc.privacy => const [LegalDocumentKind.privacy],
      LegalDoc.terms =>
        environment == 'production'
            ? const [LegalDocumentKind.terms]
            : const [LegalDocumentKind.tester],
    };
    for (final kind in kinds) {
      for (final candidate in documents) {
        if (candidate.kind == kind) return candidate;
      }
    }
    throw StateError('No $document document in the $environment manifest');
  }
}

/// Loads the legal documents of the running environment from its manifest.
class LegalDocs {
  static const environments = ['development', 'test', 'staging', 'production'];

  /// Token in document texts replaced by the manifest's operator contact.
  static const contactEmailToken = '{contactEmail}';

  /// The legal environment: `LEGAL_ENVIRONMENT` when set, otherwise the flavor.
  static String get environment => Config.legalEnvironment.isEmpty
      ? Config.environment
      : Config.legalEnvironment;

  static String manifestPathFor(String environment) {
    if (!environments.contains(environment)) {
      throw StateError('Unsupported legal environment: $environment');
    }
    return 'assets/legal/legal_$environment.json';
  }

  static Future<LegalDocumentManifest> loadManifest({
    String? environment,
    AssetBundle? bundle,
  }) async {
    final json = await (bundle ?? rootBundle).loadString(
      manifestPathFor(environment ?? LegalDocs.environment),
    );
    return LegalDocumentManifest.fromJson(
      jsonDecode(json) as Map<String, dynamic>,
    );
  }

  /// The text of [document] in [languageCode] (English when the manifest has
  /// no text in that language), with the operator contact filled in.
  static Future<String> load(
    LegalDoc document,
    String languageCode, {
    String? environment,
    AssetBundle? bundle,
  }) async {
    final manifest = await loadManifest(
      environment: environment,
      bundle: bundle,
    );
    final text = await (bundle ?? rootBundle).loadString(
      manifest.documentFor(document).assetPathFor(languageCode),
    );
    return text.replaceAll(contactEmailToken, manifest.operator.contactEmail);
  }
}
