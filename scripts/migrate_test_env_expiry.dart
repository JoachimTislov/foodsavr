// ignore_for_file: avoid_print

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Legacy product-document fields that carry an expiry date. Per #118 an
/// expiry date is only valid in storage (on an inventory batch), never on
/// the product document, so the test-env migration removes them.
const List<String> expiryFieldNames = ['expiries', 'expiryDate'];

/// What one [TestEnvExpiryMigration.run] did.
class ExpiryMigrationReport {
  const ExpiryMigrationReport({
    required this.productsScanned,
    required this.productsCleaned,
    required this.fieldsRemoved,
  });

  /// Product documents read from the `products` collection.
  final int productsScanned;

  /// Product documents that carried an expiry field and were cleaned.
  final int productsCleaned;

  /// Individual expiry fields removed across all documents.
  final int fieldsRemoved;

  @override
  String toString() =>
      'ExpiryMigrationReport(productsScanned: $productsScanned, '
      'productsCleaned: $productsCleaned, fieldsRemoved: $fieldsRemoved)';
}

/// Removes expiry dates from every `products` document of the test
/// environment, so expiry lives on inventory/storage batches only (#118,
/// #1020 item 1).
///
/// Talks to Firestore over the REST API, like `seed_database.dart`: the
/// local emulator by default, a remote test project when `ENV` in the seed
/// config starts with `remote`. A field listed in the update mask but absent
/// from the request body is deleted, so a PATCH with an empty `fields` body
/// removes exactly the expiry fields and leaves every other field untouched.
class TestEnvExpiryMigration {
  final String projectId;
  final String host;
  final String firestorePort;
  final String? token;
  final bool isRemote;
  final http.Client client;

  TestEnvExpiryMigration({
    required this.projectId,
    this.host = 'localhost',
    this.firestorePort = '8737',
    this.token,
    this.isRemote = false,
    http.Client? client,
  }) : client = client ?? http.Client();

  String get _firestoreBaseUrl {
    if (isRemote) {
      return 'https://firestore.googleapis.com/v1/projects/$projectId/databases/(default)/documents';
    }
    return 'http://$host:$firestorePort/v1/projects/$projectId/databases/(default)/documents';
  }

  Map<String, String> get _headers => {
    'Content-Type': 'application/json',
    // The emulator's `owner` token skips firestore.rules, like the
    // seeding script; a remote test project needs an admin token.
    'Authorization': 'Bearer ${isRemote ? (token ?? '') : 'owner'}',
  };

  /// Checks if the Firebase Emulator is running.
  Future<bool> checkEmulators() async {
    if (isRemote) return true;
    try {
      final response = await client
          .get(Uri.parse('http://$host:$firestorePort/'))
          .timeout(const Duration(seconds: 5));
      return response.statusCode == 200 || response.statusCode == 404;
    } catch (e) {
      return false;
    }
  }

  /// Lists every document of the `products` collection, following pages.
  Future<List<Map<String, dynamic>>> listProducts() async {
    final documents = <Map<String, dynamic>>[];
    String? pageToken;
    do {
      var url = '$_firestoreBaseUrl/products?pageSize=300';
      if (pageToken != null) url += '&pageToken=$pageToken';
      final response = await client
          .get(Uri.parse(url), headers: _headers)
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) {
        throw Exception('Listing products failed: ${response.body}');
      }
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      documents.addAll(
        (data['documents'] as List? ?? const [])
            .whereType<Map<String, dynamic>>(),
      );
      pageToken = data['nextPageToken'] as String?;
    } while (pageToken != null);
    return documents;
  }

  /// Deletes [fields] from one product document.
  Future<void> removeFields(String productId, List<String> fields) async {
    final mask = fields.map((f) => 'updateMask.fieldPaths=$f').join('&');
    final response = await client
        .patch(
          Uri.parse('$_firestoreBaseUrl/products/$productId?$mask'),
          headers: _headers,
          body: jsonEncode({'fields': <String, dynamic>{}}),
        )
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw Exception('Cleaning product $productId failed: ${response.body}');
    }
  }

  /// Removes every expiry field from every product document. Idempotent: a
  /// second run finds no expiry fields and cleans nothing.
  Future<ExpiryMigrationReport> run() async {
    final products = await listProducts();
    var productsCleaned = 0;
    var fieldsRemoved = 0;
    for (final doc in products) {
      final name = doc['name'] as String? ?? '';
      final productId = name.split('/').last;
      final fields = (doc['fields'] as Map<String, dynamic>? ?? {}).keys
          .where(expiryFieldNames.contains)
          .toList();
      if (fields.isEmpty) continue;
      await removeFields(productId, fields);
      productsCleaned++;
      fieldsRemoved += fields.length;
    }
    return ExpiryMigrationReport(
      productsScanned: products.length,
      productsCleaned: productsCleaned,
      fieldsRemoved: fieldsRemoved,
    );
  }
}

Future<void> main() async {
  print('Starting test-env expiry migration...');

  String env = 'local';
  String projectId = 'demo-project';
  String? token;

  final configFile = Platform.environment['SEED_CONFIG_FILE'];
  if (configFile != null) {
    try {
      final config =
          jsonDecode(await File(configFile).readAsString())
              as Map<String, dynamic>;
      env = config['ENV']?.toString() ?? 'remote';
      projectId = config['FIREBASE_PROJECT_ID']?.toString() ?? projectId;
      token = config['FIREBASE_TOKEN']?.toString();
    } catch (e) {
      print('Failed to read config file $configFile: $e');
      exit(1);
    }
  }

  final isRemote = env.startsWith('remote');
  if (isRemote && token == null) {
    print(
      'Error: a remote test env needs FIREBASE_TOKEN (admin) in the seed config.',
    );
    exit(1);
  }
  print(
    isRemote ? 'Environment: Remote ($env)' : 'Environment: Local Emulator',
  );

  final migration = TestEnvExpiryMigration(
    projectId: projectId,
    isRemote: isRemote,
    token: token,
  );

  if (!await migration.checkEmulators()) {
    print('Error: Firebase Emulators are not running.');
    print('   Please run "./foodsavr run emulators start" first.');
    exit(1);
  }

  final report = await migration.run();
  print('Done: $report');
  if (report.fieldsRemoved > 0) {
    print(
      'Expiry dates removed from ${report.productsCleaned} product document(s).',
    );
  } else {
    print('No expiry dates found on product documents.');
  }
}
