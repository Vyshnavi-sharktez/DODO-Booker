class BookingItem {
  final String serviceId;
  final String? customServiceId;
  final String serviceName;
  final String? categoryName;
  final String? subcategoryName;
  final int quantity;
  final double unitPrice;
  final double totalPrice;
  final String? catalogParentNodeId;
  final String? attributeLabel;

  const BookingItem({
    required this.serviceId,
    this.customServiceId,
    required this.serviceName,
    this.categoryName,
    this.subcategoryName,
    required this.quantity,
    required this.unitPrice,
    required this.totalPrice,
    this.catalogParentNodeId,
    this.attributeLabel,
  });

  factory BookingItem.fromJson(Map<String, dynamic> json) {
    final snapshotName = json['service_name'] as String?;
    final itemName = json['item_name'] as String?;
    final catalogNode =
        (json['catalog_nodes'] ?? json['services']) as Map<String, dynamic>?;
    final vsr =
        json['vendor_service_requests'] as Map<String, dynamic>?;
    final customServiceId = json['custom_service_id'] as String?;
    // For VCS items prefer the live VSR name — the snapshot can be stale (e.g.
    // stored as a generic placeholder at booking time).
    final vsrName = vsr?['service_name'] as String?;
    return BookingItem(
      serviceId: (json['service_id'] as String?) ?? '',
      customServiceId: customServiceId,
      serviceName: customServiceId != null
          ? (vsrName?.isNotEmpty == true ? vsrName! : snapshotName ?? itemName ?? '')
          : ((snapshotName?.isNotEmpty == true ? snapshotName : null) ??
              (itemName?.isNotEmpty == true ? itemName : null) ??
              (catalogNode?['name'] as String?) ??
              vsrName ??
              ''),
      categoryName: null,
      subcategoryName: null,
      quantity: (json['quantity'] as int?) ?? 1,
      unitPrice: (json['unit_price'] as num?)?.toDouble() ?? 0.0,
      totalPrice: (json['total_price'] as num?)?.toDouble() ?? 0.0,
      catalogParentNodeId: json['catalog_parent_node_id'] as String?,
      attributeLabel: json['attribute_label'] as String?,
    );
  }
}
