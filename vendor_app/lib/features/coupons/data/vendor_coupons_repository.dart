import 'package:supabase_flutter/supabase_flutter.dart';
import '../domain/models/vendor_coupon_model.dart';

class VendorCouponsRepository {
  final SupabaseClient _client;

  VendorCouponsRepository(this._client);

  Future<List<VendorCouponModel>> fetchCoupons() async {
    final data = await _client.rpc('fetch_vendor_coupons');
    return (data as List<dynamic>)
        .map((r) => VendorCouponModel.fromMap(r as Map<String, dynamic>))
        .toList();
  }

  Future<String> createCoupon({
    required String code,
    required String discountType,
    required double discountValue,
    String? description,
    double? minOrderAmount,
    double? maxDiscountAmount,
    int? usageLimit,
    DateTime? validFrom,
    DateTime? validTo,
    bool isActive = true,
    String customerEligibility = 'all',
    int? maxOrderWiseLimit,
    List<String> selectedCustomerIds = const [],
  }) async {
    final id = await _client.rpc('create_vendor_coupon', params: {
      'p_code': code.toUpperCase().trim(),
      'p_discount_type': discountType,
      'p_discount_value': discountValue,
      if (description != null && description.isNotEmpty)
        'p_description': description,
      if (minOrderAmount != null) 'p_min_order_amount': minOrderAmount,
      if (maxDiscountAmount != null) 'p_max_discount_amount': maxDiscountAmount,
      if (usageLimit != null) 'p_usage_limit': usageLimit,
      if (validFrom != null) 'p_valid_from': validFrom.toIso8601String().split('T')[0],
      if (validTo != null) 'p_valid_to': validTo.toIso8601String().split('T')[0],
      'p_is_active': isActive,
      'p_customer_eligibility': customerEligibility,
      if (maxOrderWiseLimit != null) 'p_max_order_wise_limit': maxOrderWiseLimit,
      if (selectedCustomerIds.isNotEmpty)
        'p_selected_customer_ids': selectedCustomerIds,
    });
    return id as String;
  }

  Future<void> updateCoupon({
    required String couponId,
    required String code,
    required String discountType,
    required double discountValue,
    String? description,
    double? minOrderAmount,
    double? maxDiscountAmount,
    int? usageLimit,
    DateTime? validFrom,
    DateTime? validTo,
    required bool isActive,
    String customerEligibility = 'all',
    int? maxOrderWiseLimit,
    List<String> selectedCustomerIds = const [],
  }) async {
    await _client.rpc('update_vendor_coupon', params: {
      'p_coupon_id': couponId,
      'p_code': code.toUpperCase().trim(),
      'p_discount_type': discountType,
      'p_discount_value': discountValue,
      'p_description': description?.isNotEmpty == true ? description : null,
      'p_min_order_amount': minOrderAmount,
      'p_max_discount_amount': maxDiscountAmount,
      'p_usage_limit': usageLimit,
      'p_valid_from': validFrom?.toIso8601String().split('T')[0],
      'p_valid_to': validTo?.toIso8601String().split('T')[0],
      'p_is_active': isActive,
      'p_customer_eligibility': customerEligibility,
      'p_max_order_wise_limit': maxOrderWiseLimit,
      if (selectedCustomerIds.isNotEmpty)
        'p_selected_customer_ids': selectedCustomerIds,
    });
  }

  Future<void> deleteCoupon(String couponId) async {
    await _client.rpc('delete_vendor_coupon', params: {'p_coupon_id': couponId});
  }
}
