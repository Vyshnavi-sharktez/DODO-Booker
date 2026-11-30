class VendorCategoryModel {
  const VendorCategoryModel({
    required this.id,
    required this.name,
    this.iconUrl,
    this.serviceCount = 0,
    this.isPlaceholder = false,
    this.globalCategoryId,
  });

  final String id;
  final String name;
  final String? iconUrl;
  final int serviceCount;
  final bool isPlaceholder;
  final String? globalCategoryId;

  factory VendorCategoryModel.fromMap(Map<String, dynamic> m) {
    return VendorCategoryModel(
      id: m['id'] as String,
      name: m['name'] as String,
      iconUrl: m['icon_url'] as String?,
      serviceCount: (m['service_count'] as num?)?.toInt() ?? 0,
      isPlaceholder: (m['is_placeholder'] as bool?) ?? false,
      globalCategoryId: m['global_category_id'] as String?,
    );
  }
}
