import 'package:supabase_flutter/supabase_flutter.dart';

class VendorCustomServiceModel {
  const VendorCustomServiceModel({
    required this.id,
    required this.serviceName,
    this.description,
    required this.activePrice,
    this.basePrice,
    this.imageUrl,
    required this.vendorId,
    required this.vendorName,
    this.rating = 0.0,
    this.reviewCount = 0,
    this.includedItems = const <Map<String, dynamic>>[],
    this.excludedItems = const <Map<String, dynamic>>[],
    this.beforeAfterPairs = const [],
    this.warrantyEnabled = false,
    this.warrantyDays,
    this.warrantyCovers,
    this.warrantyExclusions,
    this.vendorCategoryId,
    this.pricingType = 'fixed',
    this.pricePerMinute,
    this.durationMinutes,
    this.categoryName,
    this.categoryIconKey,
    this.optionsCount = 0,
    this.discountType = 'none',
    this.discountValue = 0,
    this.sourceCatalogNodeId,
    this.vendorNodeId,
    this.loyaltyConfig,
    this.vendorRootCategoryName,
    this.availabilityStatus = 'active',
    this.minimumOrderAmount,
    this.sortOrder = 0,
    this.nodeSortOrders = const {},
    this.globalCategoryId,
  });

  final String id;
  final String serviceName;
  final String? description;
  final double activePrice;
  final double? basePrice;      // original pre-discount price (vsr.price)
  final String? imageUrl;
  final String vendorId;
  final String vendorName;
  final double rating;
  final int reviewCount;
  final int optionsCount;
  final List<Map<String, dynamic>> includedItems;
  final List<Map<String, dynamic>> excludedItems;
  final List<Map<String, String>> beforeAfterPairs;
  final bool warrantyEnabled;
  final int? warrantyDays;
  final String? warrantyCovers;
  final String? warrantyExclusions;
  final String? vendorCategoryId;
  final String pricingType; // 'fixed' | 'minutes_based' | 'duration_based'
  final double? pricePerMinute;
  final int? durationMinutes;
  final String? categoryName;
  final String? vendorRootCategoryName;
  final String? categoryIconKey;
  final String discountType;    // 'none' | 'percentage' | 'fixed'
  final double discountValue;
  final String? sourceCatalogNodeId;
  final String? vendorNodeId;
  final Map<String, dynamic>? loyaltyConfig;
  final String availabilityStatus;    // 'active' | 'temporarily_unavailable' | 'hidden'
  final double? minimumOrderAmount;
  final int sortOrder;
  final Map<String, int> nodeSortOrders;
  final String? globalCategoryId;

  bool get isMinutesBased => pricingType == 'minutes_based';
  bool get isDurationBased => pricingType == 'duration_based';

  /// Loyalty points this VCS service earns, based on vendor-configured loyalty.
  /// Returns 0 if no vendor loyalty config is set or earn is disabled.
  int get loyaltyPoints {
    final cfg = loyaltyConfig;
    if (cfg == null) return 0;
    final rule = cfg['earn_rule'] as String? ?? 'global';
    if (rule == 'fixed') {
      return (cfg['fixed_points'] as num?)?.toInt() ?? 0;
    }
    if (rule == 'percentage') {
      final per100 = (cfg['earn_per_100'] as num?)?.toInt() ?? 0;
      return ((activePrice / 100) * per100).floor();
    }
    return 0;
  }

  bool get hasDiscount =>
      pricingType == 'fixed' &&
      discountType != 'none' &&
      discountValue > 0 &&
      basePrice != null &&
      basePrice! > activePrice;

  String get formattedPrice => '₹${activePrice.toInt()}';

  String get pricingLabel {
    if (!isMinutesBased || pricePerMinute == null || durationMinutes == null) {
      return formattedPrice;
    }
    return '₹${pricePerMinute!.toStringAsFixed(0)}/min × ${durationMinutes}min';
  }

  factory VendorCustomServiceModel.fromMap(Map<String, dynamic> m) {
    return VendorCustomServiceModel(
      id: m['id'] as String,
      serviceName: m['service_name'] as String,
      description: m['description'] as String?,
      activePrice: m['active_price'] != null
          ? double.parse(m['active_price'].toString())
          : m['price'] != null
              ? double.parse(m['price'].toString())
              : 0.0,
      basePrice: m['price'] != null
          ? double.tryParse(m['price'].toString())
          : null,
      imageUrl: m['image_url'] as String?,
      vendorId: m['vendor_id'] as String,
      vendorName: (m['vendor_name'] as String?) ?? '',
      rating: m['rating'] != null
          ? double.parse(m['rating'].toString())
          : 0.0,
      reviewCount: (m['review_count'] as int?) ?? 0,
      includedItems: (m['included_items'] as List<dynamic>?)
              ?.map((e) => e is Map
                  ? {'name': (e['name'] ?? '').toString(), 'image_url': e['image_url'] as String?}
                  : {'name': e.toString(), 'image_url': null})
              .where((m) => (m['name'] as String).isNotEmpty)
              .toList() ??
          const <Map<String, dynamic>>[],
      excludedItems: (m['excluded_items'] as List<dynamic>?)
              ?.map((e) => e is Map
                  ? {'name': (e['name'] ?? '').toString(), 'image_url': e['image_url'] as String?}
                  : {'name': e.toString(), 'image_url': null})
              .where((m) => (m['name'] as String).isNotEmpty)
              .toList() ??
          const <Map<String, dynamic>>[],
      beforeAfterPairs: (m['before_after_pairs'] as List<dynamic>?)
              ?.map((e) => Map<String, String>.from(
                  (e as Map).map((k, v) => MapEntry(k.toString(), v.toString()))))
              .toList() ??
          [],
      warrantyEnabled: (m['warranty_enabled'] as bool?) ?? false,
      warrantyDays: m['warranty_days'] as int?,
      warrantyCovers: m['warranty_covers'] as String?,
      warrantyExclusions: m['warranty_exclusions'] as String?,
      vendorCategoryId: m['vendor_category_id'] as String?,
      pricingType: m['pricing_type'] as String? ?? 'fixed',
      pricePerMinute: m['price_per_minute'] != null
          ? double.tryParse(m['price_per_minute'].toString())
          : null,
      durationMinutes: (m['duration_minutes'] as num?)?.toInt(),
      categoryName: m['category_name'] as String?,
      vendorRootCategoryName: m['vendor_root_category_name'] as String?,
      categoryIconKey: m['category_icon_key'] as String?,
      optionsCount: (m['options_count'] as num?)?.toInt() ?? 0,
      discountType: m['discount_type'] as String? ?? 'none',
      discountValue: m['discount_value'] != null
          ? double.tryParse(m['discount_value'].toString()) ?? 0
          : 0,
      sourceCatalogNodeId: m['source_catalog_node_id'] as String?,
      vendorNodeId: m['vendor_node_id'] as String?,
      loyaltyConfig: m['loyalty_config'] != null
          ? Map<String, dynamic>.from(m['loyalty_config'] as Map)
          : null,
      availabilityStatus: m['availability_status'] as String? ?? 'active',
      minimumOrderAmount: m['minimum_order_amount'] != null
          ? double.tryParse(m['minimum_order_amount'].toString())
          : null,
      sortOrder: (m['sort_order'] as num?)?.toInt() ?? 0,
      nodeSortOrders: m['node_sort_orders'] is Map
          ? {
              for (final e in (m['node_sort_orders'] as Map).entries)
                if (e.value is num) e.key.toString(): (e.value as num).toInt(),
            }
          : const {},
      globalCategoryId: m['global_category_id'] as String?,
    );
  }

  /// Searches active vendor custom services by name/description.
  /// When lat/lng are provided, only vendors serving that area are returned.
  static Future<List<VendorCustomServiceModel>> search(
    String query, {
    double? lat,
    double? lng,
    double? radiusKm,
  }) async {
    try {
      final data = await Supabase.instance.client
          .rpc('search_vendor_custom_services', params: {
        'p_query': query,
        if (lat != null) 'p_lat': lat,
        if (lng != null) 'p_lng': lng,
        if (radiusKm != null) 'p_radius_km': radiusKm,
      });
      return (data as List)
          .map((e) => VendorCustomServiceModel.fromMap(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }
}
