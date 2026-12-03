import 'package:flutter/foundation.dart';

/// The selection mode of a list of items.
class ItemSelectionController extends ChangeNotifier {
  Set<String>? _ids;

  bool get isActive => _ids != null;

  bool contains(String id) => _ids?.contains(id) ?? false;

  /// The selected ids among [shown], so hidden items are never changed.
  Set<String> among(Iterable<String> shown) => shown.where(contains).toSet();

  /// Enters selection mode, or replaces the selection.
  void select(Iterable<String> ids) {
    _ids = ids.toSet();
    notifyListeners();
  }

  void toggle(String id) {
    final ids = _ids;
    if (ids == null) return;
    if (!ids.remove(id)) ids.add(id);
    notifyListeners();
  }

  void clear() {
    if (_ids == null) return;
    _ids = null;
    notifyListeners();
  }
}
