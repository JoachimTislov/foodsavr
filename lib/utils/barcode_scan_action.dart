/// What the barcode scanner offers when a barcode does not resolve to a
/// product.
enum BarcodeScanAction {
  /// Open the add-product form without a barcode.
  addWithoutBarcode,

  /// Start the expiry-first batch flow instead.
  expiryFirst,
}
