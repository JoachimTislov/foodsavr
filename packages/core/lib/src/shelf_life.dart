import 'line_item.dart';

/// Category labels used for shelf-life defaults. Intentionally coarse:
/// enough to pick a sane default, overridable per product downstream.
enum FoodCategory {
  dairy,
  meat,
  fish,
  produce,
  bakery,
  pantry,
  frozen,
  beverages,
  other,
}

/// Input that supplied the matched rule.
enum ShelfLifeSource { tag, category, name }

/// Estimated days and the matched tag, category alias, or name keyword.
typedef ShelfLifeEstimate = ({int days, ShelfLifeSource source, String rule});

/// Infers a default shelf life (in days) from category-based defaults.
///
/// Users can always override the result per item in the app; this exists so
/// ingestion can propose sensible expiry dates for items that arrive without
/// one (receipts, loyalty imports).
class ShelfLifeInferer {
  ShelfLifeInferer({Map<FoodCategory, int> defaults = defaultDays})
    : _defaults = Map.of(defaults);

  // Coarse defaults from the original core name inference rules.
  static const Map<FoodCategory, int> defaultDays = {
    FoodCategory.dairy: 7,
    FoodCategory.meat: 3,
    FoodCategory.fish: 2,
    FoodCategory.produce: 5,
    FoodCategory.bakery: 4,
    FoodCategory.pantry: 180,
    FoodCategory.frozen: 180,
    FoodCategory.beverages: 365,
    FoodCategory.other: 14,
  };

  // Specific Open Food Facts defaults from the app's barcode estimator.
  // Category aliases reuse these values to preserve existing app estimates.
  static const _tagDays = {
    // Dairy & Eggs
    'en:milks': 10,
    'en:yogurts': 14,
    'en:cheeses': 30,
    'en:eggs': 28,
    'en:butter': 90,

    // Meats & Fish
    'en:fresh-meats': 4,
    'en:poultries': 4,
    'en:fishes': 2,
    'en:seafood': 2,
    'en:processed-meats': 14, // e.g., sausages, ham
    // Bakery
    'en:breads': 5,
    'en:pastries': 3,

    // Produce
    'en:fresh-fruits': 7,
    'en:fresh-vegetables': 7,
    'en:salads': 5,

    // Pantry / Long-term
    'en:canned-foods': 730,
    'en:dried-products': 365,
    'en:pastas': 730,
    'en:rice': 730,
    'en:cereals': 365,
    'en:condiments': 180,
    'en:sauces': 365,
    'en:snacks': 180,
    'en:beverages': 365,

    // Frozen
    'en:frozen-foods': 180,
    'en:ice-creams': 180,
  };

  static const _categoryAliases = {
    'en:milks': ['dairy', 'milk'],
    'en:fresh-meats': ['meat'],
    'en:poultries': ['poultry'],
    'en:fresh-fruits': ['fruit'],
    'en:fresh-vegetables': ['vegetable'],
    'en:frozen-foods': ['frozen'],
    'en:canned-foods': ['canned'],
    'en:breads': ['bakery', 'bread'],
    'en:condiments': ['pantry'],
  };

  static const Map<String, FoodCategory> _keywordCategories = {
    'milk': FoodCategory.dairy,
    'melk': FoodCategory.dairy,
    'yogurt': FoodCategory.dairy,
    'yoghurt': FoodCategory.dairy,
    'cheese': FoodCategory.dairy,
    'ost': FoodCategory.dairy,
    'butter': FoodCategory.dairy,
    'smør': FoodCategory.dairy,
    'cream': FoodCategory.dairy,
    'chicken': FoodCategory.meat,
    'kylling': FoodCategory.meat,
    'beef': FoodCategory.meat,
    'okse': FoodCategory.meat,
    'pork': FoodCategory.meat,
    'svin': FoodCategory.meat,
    'mince': FoodCategory.meat,
    'kjøtt': FoodCategory.meat,
    'salmon': FoodCategory.fish,
    'laks': FoodCategory.fish,
    'fish': FoodCategory.fish,
    'fisk': FoodCategory.fish,
    'torsk': FoodCategory.fish,
    'apple': FoodCategory.produce,
    'eple': FoodCategory.produce,
    'banana': FoodCategory.produce,
    'banan': FoodCategory.produce,
    'tomato': FoodCategory.produce,
    'tomat': FoodCategory.produce,
    'salad': FoodCategory.produce,
    'salat': FoodCategory.produce,
    'carrot': FoodCategory.produce,
    'gulrot': FoodCategory.produce,
    'onion': FoodCategory.produce,
    'løk': FoodCategory.produce,
    'potato': FoodCategory.produce,
    'potet': FoodCategory.produce,
    'vegetable': FoodCategory.produce,
    'grønt': FoodCategory.produce,
    'fruit': FoodCategory.produce,
    'frukt': FoodCategory.produce,
    'bread': FoodCategory.bakery,
    'brød': FoodCategory.bakery,
    'baguette': FoodCategory.bakery,
    'bun': FoodCategory.bakery,
    'bolle': FoodCategory.bakery,
    'pasta': FoodCategory.pantry,
    'rice': FoodCategory.pantry,
    'ris': FoodCategory.pantry,
    'flour': FoodCategory.pantry,
    'mel': FoodCategory.pantry,
    'sugar': FoodCategory.pantry,
    'sukker': FoodCategory.pantry,
    'cereal': FoodCategory.pantry,
    'kornblanding': FoodCategory.pantry,
    'beans': FoodCategory.pantry,
    'bønner': FoodCategory.pantry,
    'canned': FoodCategory.pantry,
    'hermetikk': FoodCategory.pantry,
    'oil': FoodCategory.pantry,
    'olje': FoodCategory.pantry,
    'frozen': FoodCategory.frozen,
    'frossen': FoodCategory.frozen,
    'is': FoodCategory.frozen,
    'iskrem': FoodCategory.frozen,
    'vaniljeis': FoodCategory.frozen,
    'ice': FoodCategory.frozen,
    'juice': FoodCategory.beverages,
    'saft': FoodCategory.beverages,
    'soda': FoodCategory.beverages,
    'brus': FoodCategory.beverages,
    'water': FoodCategory.beverages,
    'vann': FoodCategory.beverages,
    'coffee': FoodCategory.beverages,
    'kaffe': FoodCategory.beverages,
    'tea': FoodCategory.beverages,
    'te': FoodCategory.beverages,
  };

  final Map<FoodCategory, int> _defaults;

  /// Days of default shelf life for [category], null when unknown.
  int? defaultFor(FoodCategory category) => _defaults[category];

  /// Infers shelf life for a [LineItem] from its normalized name.
  /// Returns the category default in days, or null if no category matches.
  int? infer(LineItem item) =>
      estimate(normalizedName: item.normalizedName)?.days;

  /// Uses the first recognized tag, then a category alias, then a name keyword.
  /// Returns null when the supplied inputs yield no estimate.
  ShelfLifeEstimate? estimate({
    Iterable<String> tags = const [],
    String? category,
    String? normalizedName,
  }) {
    for (final tag in tags) {
      final rule = tag.toLowerCase().trim();
      final days = _tagDays[rule];
      if (days != null) {
        return (days: days, source: ShelfLifeSource.tag, rule: rule);
      }
    }

    if (category != null) {
      final label = category.toLowerCase();
      for (final entry in _categoryAliases.entries) {
        for (final alias in entry.value) {
          if (label.contains(alias)) {
            return (
              days: _tagDays[entry.key]!,
              source: ShelfLifeSource.category,
              rule: alias,
            );
          }
        }
      }
    }

    if (normalizedName == null) return null;
    final match = _matchKeyword(normalizedName);
    if (match == null) return null;
    final days = defaultFor(match.value);
    return days == null
        ? null
        : (days: days, source: ShelfLifeSource.name, rule: match.key);
  }

  static final RegExp _tokenSplit = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

  /// First matching category for a (normalized, lowercase) [name].
  ///
  /// Short keywords (three characters or fewer) match only as whole
  /// tokens, so keys like "ost" or "is" cannot match inside unrelated
  /// words such as "toast" or "pistasj".
  FoodCategory? categorize(String name) => _matchKeyword(name)?.value;

  MapEntry<String, FoodCategory>? _matchKeyword(String name) {
    final tokens = name.split(_tokenSplit).where((t) => t.isNotEmpty).toSet();
    for (final e in _keywordCategories.entries) {
      if (e.key.length <= 3) {
        if (tokens.contains(e.key)) return e;
      } else if (name.contains(e.key)) {
        return e;
      }
    }
    return null;
  }
}
