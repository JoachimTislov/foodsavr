/// An optional dashboard quick action the user can show or hide (#810).
///
/// Import is not in this set. It stays on the dashboard because it is the
/// way to bring items in, and the insight tiles do not offer it. Export,
/// New shopping list and New inventory are not in this set either (#1253):
/// data export stays in Settings and the read-only floor, and creating
/// collections is offered by the dashboard collections section and insight
/// tiles instead.
enum DashboardEntryAction {
  scanReceipt,
  integrations,
  addProduct,
  addExpiry,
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
