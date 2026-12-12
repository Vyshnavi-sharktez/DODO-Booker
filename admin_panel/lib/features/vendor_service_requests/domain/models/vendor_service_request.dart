import 'package:intl/intl.dart';

class VendorServiceRequest {
  const VendorServiceRequest({
    required this.id,
    required this.vendorId,
    required this.vendorName,
    this.vendorTier,
    required this.serviceName,
    this.description,
    this.price,
    this.activePrice,
    this.newPrice,
    this.newServiceName,
    this.imageUrl,
    required this.status,
    this.rejectionReason,
    required this.requestType,
    this.parentRequestId,
    required this.createdAt,
    required this.updatedAt,
    this.isActive = false,
    this.warrantyEnabled = false,
    this.warrantyDays,
    this.warrantyCovers,
    this.warrantyExclusions,
    this.includedItems = const <Map<String, dynamic>>[],
    this.excludedItems = const <Map<String, dynamic>>[],
    this.beforeAfterPairs = const [],
    this.pricingType = 'fixed',
    this.discountType = 'none',
    this.discountValue = 0,
    this.vendorCategoryId,
    this.vendorCategoryName,
    this.sourceCatalogNodeId,
    this.vendorNodeId,
    this.availabilityStatus = 'active',
    this.modeId,
    this.instaHelpResourceId,
    this.requestData,
    this.vendorNodeName,
  });

  final String id;
  final String vendorId;
  final String vendorName;
  final String? vendorTier;
  final String serviceName;
  final String? description;
  final double? price;
  final double? activePrice;
  final double? newPrice;
  final String? newServiceName;
  final String? imageUrl;
  final String status; // pending | needs_catalog | completed | rejected | deleted | pending_deletion
  final String? rejectionReason;
  final String requestType; // new_service | price_change | delete_service
  final String? parentRequestId;
  final DateTime createdAt;
  final DateTime updatedAt;
  final bool isActive;
  final bool warrantyEnabled;
  final int? warrantyDays;
  final String? warrantyCovers;
  final String? warrantyExclusions;
  final List<Map<String, dynamic>> includedItems;
  final List<Map<String, dynamic>> excludedItems;
  final List<Map<String, String>> beforeAfterPairs;
  final String pricingType;    // 'fixed' | 'minutes_based' | 'duration_based'
  final String discountType;   // 'none' | 'percentage' | 'fixed'
  final double discountValue;
  final String? vendorCategoryId;
  final String? vendorCategoryName;
  final String? sourceCatalogNodeId;
  final String? vendorNodeId;
  final String availabilityStatus;
  final String? modeId;
  final String? instaHelpResourceId;
  final Map<String, dynamic>? requestData;
  final String? vendorNodeName;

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

  double? get currentPrice => activePrice ?? price;

  bool get isActiveCustomService =>
      isNewService && (isCompleted || isPendingDeletion || isPending);

  bool get isDodoClone => sourceCatalogNodeId != null;
  bool get isBatchNotified => requestData?['suppress_notification'] == true;
  bool get isDodoCloneBulkPending =>
      isDodoClone &&
      isPending &&
      (isNewService || (isDeleteService && isBatchNotified));
  bool get isInstaHelp => requestType.startsWith('instahelp_');
  bool get isInstaHelpDuration =>
      requestType == 'instahelp_new_duration' ||
      requestType == 'instahelp_edit_duration' ||
      requestType == 'instahelp_delete_duration';
  bool get isInstaHelpActivity =>
      requestType == 'instahelp_new_activity' ||
      requestType == 'instahelp_edit_activity' ||
      requestType == 'instahelp_delete_activity';
  bool get isInstaHelpSlotConfig => requestType == 'instahelp_slot_config';
  bool get isInstaHelpFinancialConfig => requestType == 'instahelp_financial_config';

  bool get hasDiscount =>
      pricingType == 'fixed' &&
      discountType != 'none' &&
      discountValue > 0 &&
      price != null &&
      activePrice != null &&
      price! > activePrice!;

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
  bool get isVcsAmcPlanNew    => requestType == 'vcs_amc_plan_new';
  bool get isVcsAmcPlanEdit   => requestType == 'vcs_amc_plan_edit';
  bool get isVcsAmcPlanDelete => requestType == 'vcs_amc_plan_delete';
  bool get isVcsAmcPlan       => isVcsAmcPlanNew || isVcsAmcPlanEdit || isVcsAmcPlanDelete;
  bool get isAttrPriceChange  => requestType == 'attr_price_change';

  String get statusLabel => switch (status) {
        'needs_catalog' => 'Needs Catalog',
        'completed' => 'Completed',
        'rejected' => 'Rejected',
        'pending_deletion' => 'Pending Deletion',
        'deleted' => 'Deleted',
        _ => 'Pending',
      };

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
        'instahelp_new_duration' => 'New Duration',
        'instahelp_edit_duration' => 'Edit Duration',
        'instahelp_delete_duration' => 'Delete Duration',
        'instahelp_new_activity' => 'New Activity',
        'instahelp_edit_activity' => 'Edit Activity',
        'instahelp_delete_activity' => 'Delete Activity',
        'instahelp_slot_config' => 'Slot Config',
        'instahelp_financial_config' => 'Financial Config',
        'config_change' => 'Config Change',
        'disable_request' => 'Disable Request',
        'calendar_override' => 'Calendar Override',
        'vcs_amc_plan_new'    => 'AMC Plan Proposal',
        'vcs_amc_plan_edit'   => 'AMC Plan Edit',
        'vcs_amc_plan_delete' => 'AMC Plan Delete',
        'attr_price_change'   => 'Variant Price Change',
        _ => isPendingDeletion ? 'Deletion Request' : 'New Service',
      };

  String get formattedDate =>
      DateFormat('dd MMM yyyy, hh:mm a').format(createdAt.toLocal());

  String get formattedPrice =>
      price != null ? '₹${price!.toStringAsFixed(0)}' : '—';

  String get formattedActivePrice =>
      activePrice != null ? '₹${activePrice!.toStringAsFixed(0)}' : '—';

  String get formattedNewPrice =>
      newPrice != null ? '₹${newPrice!.toStringAsFixed(0)}' : '—';

  factory VendorServiceRequest.fromMap(Map<String, dynamic> m) {
    final vendor = m['vendors'] as Map<String, dynamic>? ?? {};
    final tierMap = vendor['vendor_tiers'] as Map<String, dynamic>?;
    return VendorServiceRequest(
      id: m['id'] as String,
      vendorId: m['vendor_id'] as String,
      vendorName: vendor['business_name'] as String? ?? '—',
      vendorTier: tierMap?['name'] as String?,
      serviceName: m['service_name'] as String,
      description: m['description'] as String?,
      price: (m['price'] as num?)?.toDouble(),
      activePrice: (m['active_price'] as num?)?.toDouble(),
      newPrice: (m['new_price'] as num?)?.toDouble(),
      newServiceName: m['new_service_name'] as String?,
      imageUrl: m['image_url'] as String?,
      status: m['status'] as String? ?? 'pending',
      rejectionReason: m['rejection_reason'] as String?,
      requestType: m['request_type'] as String? ?? 'new_service',
      parentRequestId: m['parent_request_id'] as String?,
      createdAt: DateTime.parse(m['created_at'] as String),
      updatedAt: DateTime.parse(m['updated_at'] as String),
      isActive: m['is_active'] as bool? ?? false,
      warrantyEnabled: m['warranty_enabled'] as bool? ?? false,
      warrantyDays: m['warranty_days'] as int?,
      warrantyCovers: m['warranty_covers'] as String?,
      warrantyExclusions: m['warranty_exclusions'] as String?,
      includedItems: ((m['included_items'] as List?) ?? [])
          .map((e) => e is Map
              ? {'name': (e['name'] ?? '').toString(), 'image_url': e['image_url'] as String?}
              : {'name': e.toString(), 'image_url': null})
          .where((m) => (m['name'] as String).isNotEmpty)
          .toList(),
      excludedItems: ((m['excluded_items'] as List?) ?? [])
          .map((e) => e is Map
              ? {'name': (e['name'] ?? '').toString(), 'image_url': e['image_url'] as String?}
              : {'name': e.toString(), 'image_url': null})
          .where((m) => (m['name'] as String).isNotEmpty)
          .toList(),
      beforeAfterPairs: ((m['before_after_pairs'] as List?) ?? [])
          .map((e) => Map<String, String>.from(
              (e as Map).map((k, v) => MapEntry(k.toString(), v.toString()))))
          .toList(),
      pricingType: m['pricing_type'] as String? ?? 'fixed',
      discountType: m['discount_type'] as String? ?? 'none',
      discountValue: (m['discount_value'] as num?)?.toDouble() ?? 0,
      vendorCategoryId: m['vendor_category_id'] as String?,
      vendorCategoryName:
          (m['vendor_categories'] as Map<String, dynamic>?)?['name'] as String? ??
              (m['request_data'] as Map<String, dynamic>?)?['vendor_category_name']
                  as String?,
      sourceCatalogNodeId: m['source_catalog_node_id'] as String?,
      vendorNodeId: m['vendor_node_id'] as String?,
      availabilityStatus: m['availability_status'] as String? ?? 'active',
      modeId: m['mode_id'] as String?,
      instaHelpResourceId: m['instahelp_resource_id'] as String?,
      requestData: m['request_data'] != null
          ? Map<String, dynamic>.from(m['request_data'] as Map)
          : null,
      vendorNodeName: (m['vendor_catalog_nodes'] as Map<String, dynamic>?)?['name'] as String?,
    );
  }
}
