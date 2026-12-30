/// Order-sensitive equality for lists, for value classes that hold a list.
///
/// Not exported from `contracts.dart`; it exists for the contracts' own
/// `==` operators.
library;

bool sameList<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
