class VendorServiceRequestModel {
  const VendorServiceRequestModel({
    required this.id,
    required this.serviceName,
    required this.status,
    required this.requestType,
    this.description,
    this.price,
    this.activePrice,
    this.newPrice,
    this.imageUrl,
    this.rejectionReason,
    this.parentRequestId,
    this.createdAt,
    this.isActive = false,
    this.vendorCategoryId,
    this.vendorNodeId,
    this.sourceCatalogNodeId,
    this.pricingType = 'fixed',
    this.pricePerMinute,
    this.durationMinutes,
    this.discountType = 'none',
    this.discountValue = 0,
    this.availabilityStatus = 'active',
    this.requestData,
    this.isAdminCreated = false,
  });

  final String id;
  final String serviceName;
  final String status;
  final String requestType; // 'new_service' | 'price_change' | 'delete_service'
  final String? description;
  final double? price;
  final double? activePrice;
  final double? newPrice;
  final String? imageUrl;
  final String? rejectionReason;
  final String? parentRequestId;
  final DateTime? createdAt;
  final bool isActive;
  final String? vendorCategoryId;
  final String? vendorNodeId;
  final String? sourceCatalogNodeId;
  final String pricingType; // 'fixed' | 'minutes_based' | 'duration_based'
  final double? pricePerMinute;
  final int? durationMinutes;
  final String discountType;  // 'none' | 'percentage' | 'fixed'
  final double discountValue;
  final String availabilityStatus; // 'active' | 'temporarily_unavailable' | 'hidden'
  final Map<String, dynamic>? requestData;
  final bool isAdminCreated;

  String? get unavailabilityMessage =>
      requestData?['unavailability_message'] as String?;

  List<String> get disabledAreaIds =>
      ((requestData?['disabled_area_ids'] as List<dynamic>?) ?? const [])
          .map((e) => e.toString())
          .toList();

  bool get hasLocationRestriction => disabledAreaIds.isNotEmpty;

  int get sortOrder => (requestData?['sort_order'] as num?)?.toInt() ?? 0;

  Map<String, int> get nodeSortOrders {
    final raw = requestData?['node_sort_orders'];
    if (raw is! Map) return const {};
    return {
      for (final e in raw.entries)
        if (e.value is num) e.key.toString(): (e.value as num).toInt(),
    };
  }

  bool get isDodoClone => sourceCatalogNodeId != null;

  bool get isMinutesBased => pricingType == 'minutes_based';
  bool get isDurationBased => pricingType == 'duration_based';
  bool get hasDiscount => discountType != 'none' && discountValue > 0;

  bool get isPending => status == 'pending';
  bool get isNeedsCatalog => status == 'needs_catalog';
  bool get isCompleted => status == 'completed';
  bool get isRejected => status == 'rejected';
  bool get isDeleted => status == 'deleted';
  bool get isPendingDeletion => status == 'pending_deletion';

  bool get isNewService => requestType == 'new_service';
  bool get isPriceChange => requestType == 'price_change';
  bool get isDeleteService => requestType == 'delete_service';
  bool get isEditService => requestType == 'edit_service';
  bool get isSlotConfig => requestType == 'slot_config';
  bool get isConfigChange => requestType == 'config_change';
  bool get isDisableRequest => requestType == 'disable_request';
  bool get isCalendarOverride => requestType == 'calendar_override';

  /// Shown in Custom Services: approved service (or pending approval), including while deletion is pending.
  bool get isActiveCustomService => isNewService && (isCompleted || isPendingDeletion || isPending);

  /// The current live price shown to customers.
  double? get currentPrice => activePrice ?? price;

  String get formattedPrice =>
      price != null ? '₹${price!.toStringAsFixed(0)}' : '—';

  String get formattedActivePrice =>
      activePrice != null ? '₹${activePrice!.toStringAsFixed(0)}' : formattedPrice;

  String get formattedNewPrice =>
      newPrice != null ? '₹${newPrice!.toStringAsFixed(0)}' : '—';

  String get formattedDate {
    if (createdAt == null) return '—';
    final d = createdAt!.toLocal();
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${d.day} ${months[d.month - 1]} ${d.year}';
  }

  String? get editSection => requestData?['edit_section'] as String?;

  String get requestTypeLabel => switch (requestType) {
        'price_change' => 'Price Change',
        'delete_service' => 'Deletion',
        'edit_service' => switch (editSection) {
          'addons' => 'Add-on Edit',
          'attrs' => 'Attribute Edit',
          'warranty' => 'Warranty Edit',
          'content' => 'Content Edit',
          _ => 'Edit Proposal',
        },
        'slot_config' => 'Slot Config Change',
        'config_change' => 'Config Change',
        'disable_request' => 'Disable Request',
        'calendar_override' => 'Calendar Override',
        _ => 'New Service',
      };

  factory VendorServiceRequestModel.fromMap(Map<String, dynamic> m) {
    return VendorServiceRequestModel(
      id: m['id'] as String,
      serviceName: m['service_name'] as String? ?? '',
      status: m['status'] as String? ?? 'pending',
      requestType: m['request_type'] as String? ?? 'new_service',
      description: m['description'] as String?,
      price: (m['price'] as num?)?.toDouble(),
      activePrice: (m['active_price'] as num?)?.toDouble(),
      newPrice: (m['new_price'] as num?)?.toDouble(),
      imageUrl: m['image_url'] as String?,
      rejectionReason: m['rejection_reason'] as String?,
      parentRequestId: m['parent_request_id'] as String?,
      createdAt: m['created_at'] != null
          ? DateTime.tryParse(m['created_at'] as String)
          : null,
      isActive: m['is_active'] as bool? ?? false,
      vendorCategoryId: m['vendor_category_id'] as String?,
      vendorNodeId: m['vendor_node_id'] as String?,
      sourceCatalogNodeId: m['source_catalog_node_id'] as String?,
      pricingType: m['pricing_type'] as String? ?? 'fixed',
      pricePerMinute: (m['price_per_minute'] as num?)?.toDouble(),
      durationMinutes: (m['duration_minutes'] as num?)?.toInt(),
      discountType: m['discount_type'] as String? ?? 'none',
      discountValue: (m['discount_value'] as num?)?.toDouble() ?? 0,
      availabilityStatus: m['availability_status'] as String? ?? 'active',
      requestData: m['request_data'] is Map
          ? Map<String, dynamic>.from(m['request_data'] as Map)
          : null,
      isAdminCreated: m['is_admin_created'] as bool? ?? false,
    );
  }
}
