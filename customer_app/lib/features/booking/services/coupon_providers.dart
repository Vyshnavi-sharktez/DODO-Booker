import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../models/coupon_model.dart';
import 'coupon_service.dart';

final couponServiceProvider = Provider<CouponService>(
  (_) => CouponService(),
);

// Admin coupons (vendor_id IS NULL) — catalog checkout and home screen.
final activeCouponsProvider = FutureProvider<List<CouponModel>>(
  (ref) => ref.read(couponServiceProvider).fetchActiveCoupons(),
);

// Vendor-scoped coupons for VCS checkout.
final activeVendorCouponsProvider =
    FutureProvider.autoDispose.family<List<CouponModel>, String>(
  (ref, vendorId) =>
      ref.read(couponServiceProvider).fetchActiveCoupons(vendorId: vendorId),
);

/// Holds the coupon selected during the current booking session.
/// Reset to null after the booking completes or fails.
final selectedCouponProvider = StateProvider<CouponModel?>((_) => null);
