/// Normalizes loyalty card deep links (`foodsavr://cards?...` and
/// `/cards?...`) into in-app `GoRouter` locations.
///
/// Returns `null` for unrelated URIs.
String? resolveLoyaltyCardsDeepLink(Uri uri) {
  final scheme = uri.scheme.toLowerCase();
  final isFoodsavrScheme =
      scheme == 'foodsavr' &&
      ((uri.host.toLowerCase() == 'cards' &&
              (uri.path.isEmpty || uri.path == '/')) ||
          (uri.host.isEmpty && uri.path == '/cards'));
  final isInAppCardsPath =
      !uri.hasScheme &&
      !uri.hasAuthority &&
      (uri.path == '/cards' || uri.path == '/cards/');

  if (!isFoodsavrScheme && !isInAppCardsPath) {
    return null;
  }

  final params = <String, String>{};
  final source = uri.queryParameters['source']?.trim();
  if (source != null && source.isNotEmpty) {
    params['source'] = source;
  }
  final card = uri.queryParameters['card']?.trim();
  if (card != null && card.isNotEmpty) {
    params['card'] = card;
  }

  return Uri(
    path: '/cards',
    queryParameters: params.isEmpty ? null : params,
  ).toString();
}
