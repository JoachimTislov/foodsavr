/// An optional dashboard quick action the user can show or hide (#810).
///
/// Import is not in this set. It stays on the dashboard because it is the
/// way to bring items in, and the insight tiles do not offer it.
enum DashboardEntryAction {
  scanReceipt,
  integrations,
  addProduct,
  addExpiry,
  exportData,
  createShoppingList,
  createInventory,
  globalProducts,
  activity,
  transfer;

  /// Shown while [shownDashboardActions] is unset, matching the dashboard
  /// before the user chose which actions to keep.
  bool get shownByDefault => true;

  /// Ids shown until the user stores an explicit set.
  static Set<String> get defaultIds => {
    for (final action in values) action.name,
  };
}
