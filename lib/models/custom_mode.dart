import 'package:json_annotation/json_annotation.dart';

/// Base view a custom mode projects. Constrained to state already present
/// in Inventory, Shopping, or Expiry.
enum CustomModeBaseView { inventory, shopping, expiry }

/// Reads and writes [CustomMode] lists on [UserPreferences] JSON.
class CustomModeListConverter
    implements JsonConverter<List<CustomMode>, List<dynamic>> {
  const CustomModeListConverter();

  @override
  List<CustomMode> fromJson(List<dynamic> json) => [
    for (final item in json)
      if (item is Map<String, dynamic>)
        CustomMode.fromJson(item)
      else if (item is Map)
        CustomMode.fromJson(Map<String, dynamic>.from(item)),
  ];

  @override
  List<dynamic> toJson(List<CustomMode> object) => [
    for (final mode in object) mode.toJson(),
  ];
}

/// A user-defined mode: a named filter preset over one base view.
///
/// At most [maxCustomModes] are stored. Filters stay within the target
/// view's existing query state (collection, expiry status, sort).
class CustomMode {
  static const int maxCustomModes = 3;

  static const List<String> icons = [
    'ac_unit',
    'kitchen',
    'shopping_cart',
    'star_outline',
  ];

  final String id;
  final String name;
  final CustomModeBaseView baseView;
  final String? collectionId;
  final String? status;
  final String sort;
  final String icon;

  const CustomMode({
    required this.id,
    required this.name,
    required this.baseView,
    this.collectionId,
    this.status,
    this.sort = 'original',
    this.icon = 'star_outline',
  });

  factory CustomMode.fromJson(Map<String, dynamic> json) {
    final base = CustomModeBaseView.values.asNameMap()[json['baseView']];
    return CustomMode(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      baseView: base ?? CustomModeBaseView.inventory,
      collectionId: json['collectionId'] as String?,
      status: json['status'] as String?,
      sort: json['sort'] as String? ?? 'original',
      icon: json['icon'] as String? ?? 'star_outline',
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'baseView': baseView.name,
    if (collectionId != null) 'collectionId': collectionId,
    if (status != null) 'status': status,
    'sort': sort,
    'icon': icon,
  };

  CustomMode copyWith({
    String? id,
    String? name,
    CustomModeBaseView? baseView,
    String? collectionId,
    bool clearCollectionId = false,
    String? status,
    bool clearStatus = false,
    String? sort,
    String? icon,
  }) => CustomMode(
    id: id ?? this.id,
    name: name ?? this.name,
    baseView: baseView ?? this.baseView,
    collectionId: clearCollectionId
        ? null
        : (collectionId ?? this.collectionId),
    status: clearStatus ? null : (status ?? this.status),
    sort: sort ?? this.sort,
    icon: icon ?? this.icon,
  );

  @override
  bool operator ==(Object other) =>
      other is CustomMode &&
      other.id == id &&
      other.name == name &&
      other.baseView == baseView &&
      other.collectionId == collectionId &&
      other.status == status &&
      other.sort == sort &&
      other.icon == icon;

  @override
  int get hashCode =>
      Object.hash(id, name, baseView, collectionId, status, sort, icon);
}
