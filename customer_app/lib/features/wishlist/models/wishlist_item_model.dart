import '../../../models/service_model.dart';
import '../../catalog/models/catalog_node_model.dart';
import '../../vendor_custom_service/models/vendor_custom_service_model.dart';

class WishlistItemModel {
  final String id;
  final String customerId;
  final String serviceId; // catalog node ID, or vcs_service_id for VCS items
  final DateTime createdAt;
  final String itemType; // 'catalog' | 'vcs'
  final String? vendorName;

  // Exactly one of these will be non-null:
  final ServiceModel? catalogService;
  final VendorCustomServiceModel? vcsService;

  const WishlistItemModel({
    required this.id,
    required this.customerId,
    required this.serviceId,
    required this.createdAt,
    required this.itemType,
    this.vendorName,
    this.catalogService,
    this.vcsService,
  });

  bool get isVcs => itemType == 'vcs';

  // Convenience getters used by UI
  ServiceModel get service => catalogService!;
  String get displayName => isVcs ? (vcsService?.serviceName ?? '') : (catalogService?.name ?? '');
  double get displayPrice => isVcs ? (vcsService?.activePrice ?? 0) : (catalogService?.startingPrice ?? 0);
  String? get displayCategory => isVcs ? vcsService?.categoryName : catalogService?.categoryName;
  String? get displayImageUrl => isVcs ? vcsService?.imageUrl : catalogService?.imageUrl;

  factory WishlistItemModel.fromJson(Map<String, dynamic> json) {
    final serviceJson = (json['catalog_nodes'] ?? json['services']) as Map<String, dynamic>;
    return WishlistItemModel(
      id: json['id'] as String,
      customerId: json['customer_id'] as String,
      serviceId: json['service_id'] as String,
      createdAt: DateTime.parse(json['created_at'] as String),
      itemType: 'catalog',
      catalogService: ServiceModel.fromJson(serviceJson),
    );
  }

  factory WishlistItemModel.fromNodeMap({
    required String id,
    required String customerId,
    required String serviceId,
    required DateTime createdAt,
    required Map<String, dynamic> nodeData,
  }) {
    final node = CatalogNodeModel.fromMap(nodeData);
    return WishlistItemModel(
      id: id,
      customerId: customerId,
      serviceId: serviceId,
      createdAt: createdAt,
      itemType: 'catalog',
      catalogService: ServiceModel(
        id: node.id,
        name: node.name,
        description: node.description,
        imageUrl: node.imageUrl,
        startingPrice: node.basePrice ?? 0.0,
        durationMinutes: node.estimatedDuration,
        categoryName: node.parentName,
        rating: node.rating,
        reviewCount: node.reviewCount,
        isFeatured: node.isFeatured,
        isActive: node.isActive,
      ),
    );
  }

  factory WishlistItemModel.fromVcs({
    required String id,
    required String customerId,
    required String vcsServiceId,
    required DateTime createdAt,
    required String vendorName,
    required VendorCustomServiceModel vcsService,
  }) {
    return WishlistItemModel(
      id: id,
      customerId: customerId,
      serviceId: vcsServiceId,
      createdAt: createdAt,
      itemType: 'vcs',
      vendorName: vendorName,
      vcsService: vcsService,
    );
  }
}
