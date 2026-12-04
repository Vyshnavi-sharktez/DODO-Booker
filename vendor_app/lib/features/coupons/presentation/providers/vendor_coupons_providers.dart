import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../data/vendor_coupons_repository.dart';
import '../../domain/models/vendor_coupon_model.dart';

final vendorCouponsRepoProvider = Provider<VendorCouponsRepository>(
  (ref) => VendorCouponsRepository(Supabase.instance.client),
);

class VendorCouponsNotifier
    extends StateNotifier<AsyncValue<List<VendorCouponModel>>> {
  final VendorCouponsRepository _repo;

  VendorCouponsNotifier(this._repo) : super(const AsyncValue.loading()) {
    _load();
  }

  Future<void> _load() async {
    state = await AsyncValue.guard(() => _repo.fetchCoupons());
  }

  Future<void> refresh() => _load();

  Future<void> createCoupon({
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
    await _repo.createCoupon(
      code: code,
      discountType: discountType,
      discountValue: discountValue,
      description: description,
      minOrderAmount: minOrderAmount,
      maxDiscountAmount: maxDiscountAmount,
      usageLimit: usageLimit,
      validFrom: validFrom,
      validTo: validTo,
      isActive: isActive,
      customerEligibility: customerEligibility,
      maxOrderWiseLimit: maxOrderWiseLimit,
      selectedCustomerIds: selectedCustomerIds,
    );
    await _load();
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
    await _repo.updateCoupon(
      couponId: couponId,
      code: code,
      discountType: discountType,
      discountValue: discountValue,
      description: description,
      minOrderAmount: minOrderAmount,
      maxDiscountAmount: maxDiscountAmount,
      usageLimit: usageLimit,
      validFrom: validFrom,
      validTo: validTo,
      isActive: isActive,
      customerEligibility: customerEligibility,
      maxOrderWiseLimit: maxOrderWiseLimit,
      selectedCustomerIds: selectedCustomerIds,
    );
    await _load();
  }

  Future<void> deleteCoupon(String couponId) async {
    await _repo.deleteCoupon(couponId);
    await _load();
  }
}

final vendorCouponsProvider = StateNotifierProvider<VendorCouponsNotifier,
    AsyncValue<List<VendorCouponModel>>>(
  (ref) => VendorCouponsNotifier(ref.watch(vendorCouponsRepoProvider)),
);
