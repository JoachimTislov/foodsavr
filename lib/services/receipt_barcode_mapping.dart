import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Barcode choices on this device, private to the user and receipt chain.
class ReceiptBarcodeMapping {
  final _store = SharedPreferencesAsync();
  String _key(String user, String chain, String name) =>
      'receiptMatch.${jsonEncode([user, chain.trim().toLowerCase(), name.trim().toLowerCase()])}';

  Future<String?> read(String user, String chain, String name) =>
      _store.getString(_key(user, chain, name));
  Future<void> remember(
    String user,
    String chain,
    String name,
    String barcode,
  ) => _store.setString(_key(user, chain, name), barcode);
}
