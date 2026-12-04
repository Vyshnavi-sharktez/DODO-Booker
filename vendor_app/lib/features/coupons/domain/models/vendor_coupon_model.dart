class VendorCouponModel {
  final String id;
  final String code;
  final String? description;
  final String discountType; // 'percentage' | 'flat'
  final double discountValue;
  final double? minOrderAmount;
  final double? maxDiscountAmount;
  final int? usageLimit;
  final int usedCount;
  final DateTime? validFrom;
  final DateTime? validTo;
  final bool isActive;
  final String customerEligibility; // 'all' | 'selected'
  final int? maxOrderWiseLimit;
  final List<String> selectedCustomerIds;

  const VendorCouponModel({
    required this.id,
    required this.code,
    this.description,
    required this.discountType,
    required this.discountValue,
    this.minOrderAmount,
    this.maxDiscountAmount,
    this.usageLimit,
    this.usedCount = 0,
    this.validFrom,
    this.validTo,
    required this.isActive,
    this.customerEligibility = 'all',
    this.maxOrderWiseLimit,
    this.selectedCustomerIds = const [],
  });

  factory VendorCouponModel.fromMap(Map<String, dynamic> map) {
    return VendorCouponModel(
      id: map['id'] as String,
      code: map['code'] as String? ?? '',
      description: map['description'] as String?,
      discountType: map['discount_type'] as String? ?? 'percentage',
      discountValue: (map['discount_value'] as num?)?.toDouble() ?? 0.0,
      minOrderAmount: (map['min_order_amount'] as num?)?.toDouble(),
      maxDiscountAmount: (map['max_discount_amount'] as num?)?.toDouble(),
      usageLimit: map['usage_limit'] as int?,
      usedCount: map['used_count'] as int? ?? 0,
      validFrom: map['valid_from'] != null
          ? DateTime.tryParse(map['valid_from'] as String)
          : null,
      validTo: map['valid_to'] != null
          ? DateTime.tryParse(map['valid_to'] as String)
          : null,
      isActive: map['is_active'] as bool? ?? false,
      customerEligibility:
          map['customer_eligibility'] as String? ?? 'all',
      maxOrderWiseLimit: map['max_order_wise_limit'] as int?,
      selectedCustomerIds: (map['selected_customer_ids'] as List<dynamic>?)
              ?.map((e) => e as String)
              .toList() ??
          [],
    );
  }

  String get discountLabel {
    if (discountType == 'percentage') {
      final pct = discountValue == discountValue.floorToDouble()
          ? discountValue.toStringAsFixed(0)
          : discountValue.toStringAsFixed(1);
      final cap = maxDiscountAmount != null
          ? ' (up to ₹${maxDiscountAmount!.toStringAsFixed(0)})'
          : '';
      return '$pct% off$cap';
    }
    return '₹${discountValue.toStringAsFixed(0)} off';
  }

  String get statusLabel {
    if (!isActive) return 'Inactive';
    final now = DateTime.now();
    if (validFrom != null && now.isBefore(validFrom!)) return 'Scheduled';
    if (validTo != null && now.isAfter(validTo!)) return 'Expired';
    if (usageLimit != null && usedCount >= usageLimit!) return 'Exhausted';
    return 'Active';
  }

  bool get isLive {
    if (!isActive) return false;
    final now = DateTime.now();
    if (validFrom != null && now.isBefore(validFrom!)) return false;
    if (validTo != null && now.isAfter(validTo!)) return false;
    if (usageLimit != null && usedCount >= usageLimit!) return false;
    return true;
  }
}
