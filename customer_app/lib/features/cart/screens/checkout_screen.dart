import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/constants/app_colors.dart';
import '../../../core/widgets/clickable.dart';
import '../../../models/address_model.dart';
import '../../../models/coupon_model.dart';
import '../../../models/time_slot_model.dart';
import '../../../features/booking/widgets/time_slot_card.dart';
import '../../../features/booking/services/booking_providers.dart';
import '../../../features/booking/services/booking_service.dart';
import '../../../features/booking/services/coupon_providers.dart';
import '../../../features/booking/widgets/available_coupons_sheet.dart';
import '../../../features/booking/widgets/booking_success_dialog.dart';
import '../../../features/address/screens/address_screen.dart';
import '../../../features/bookings/utils/my_bookings_launcher.dart';
import '../../../features/address/services/address_providers.dart';
import '../../catalog/services/catalog_service.dart';
import '../../../models/addon_model.dart';
import '../models/cart_item.dart';
import '../providers/cart_provider.dart';
import '../providers/global_cart_addons_provider.dart';
import '../services/checkout_service.dart';
import '../widgets/min_order_card.dart';
import '../widgets/payment_selection_sheet.dart';
import '../widgets/service_unavailable_dialog.dart';
import '../../bookings/services/bookings_providers.dart';
import '../../bookings/services/bookings_service.dart';
import '../../loyalty/models/loyalty_settings_model.dart';
import '../../loyalty/providers/loyalty_providers.dart';
import '../../loyalty/services/loyalty_service.dart';
import '../../loyalty/utils/loyalty_utils.dart';
import '../../tax/models/tax_settings_model.dart';
import '../../tax/providers/tax_provider.dart';
import '../../surge_fee/models/surge_fee_model.dart';
import '../../surge_fee/providers/surge_fee_provider.dart';
import '../../preferred_vendor/providers/preferred_vendor_provider.dart';
import '../../service_charge/providers/service_charge_provider.dart';
import '../../service_availability/services/serviceability_service.dart';
import '../../service_availability/widgets/service_area_unavailable_dialog.dart';
import '../../../features/booking/services/razorpay_service.dart';
import '../../../features/booking/widgets/payment_failed_dialog.dart';
import '../../../features/booking/widgets/booking_restricted_dialog.dart';

class CheckoutScreen extends ConsumerStatefulWidget {
  final bool inModal;
  const CheckoutScreen({super.key, this.inModal = false});

  @override
  ConsumerState<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends ConsumerState<CheckoutScreen> {
  AddressModel? _selectedAddress;
  DateTime? _selectedDate;
  TimeSlotModel? _selectedSlot;
  CouponModel? _selectedCoupon;
  bool _usePoints = false;
  bool _placing = false;
  double _taxTotal = 0.0;
  double _pendingCancellationFee = 0.0;
  TaxSettingsModel _displayTax = TaxSettingsModel.defaults;
  double _surgeTotal = 0.0;
  SurgeFeeModel _displaySurge = SurgeFeeModel.defaults;
  String? _selectedPreferredVendorId;
  double _preferredVendorFeeAmount = 0.0;
  double _serviceChargeTotal = 0.0;
  Set<String> _soldOutServiceIds = {};
  RealtimeChannel? _slotChannel;
  bool? _liveVcsCodAllowed;

  final _bookedForNameCtrl = TextEditingController();
  final _bookedForPhoneCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _fetchPendingCancellationFee();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.invalidate(timeSlotsProvider);
      _refreshVcsCodAllowed();
      _subscribeSlotRealtime();
    });
  }

  Future<void> _refreshVcsCodAllowed() async {
    if (!mounted) return;
    final items = ref.read(cartProvider);
    final vcsItemForCod = items
        .cast<CartItem?>()
        .firstWhere((i) => i!.isCustomService, orElse: () => null);
    final vendorId = vcsItemForCod?.vendorId ?? _selectedPreferredVendorId;
    if (vendorId == null) {
      if (_liveVcsCodAllowed != true) {
        setState(() => _liveVcsCodAllowed = true);
      }
      return;
    }
    try {
      final result = await Supabase.instance.client.rpc(
        'get_vendor_wallet_cod_allowed',
        params: {'p_vendor_id': vendorId},
      );
      if (!mounted) return;
      final allowed = result as bool? ?? true;
      if (_liveVcsCodAllowed != allowed) {
        setState(() => _liveVcsCodAllowed = allowed);
      }
    } catch (_) {}
  }

  void _subscribeSlotRealtime() {
    void refreshSlots() {
      if (!mounted) return;
      ref.invalidate(timeSlotsProvider);
      ref.invalidate(resolvedSchedulingConfigProvider);
    }

    _slotChannel = Supabase.instance.client
        .channel('checkout_slot_refresh')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'slot_locks',
          callback: (_) => refreshSlots(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'bookings',
          callback: (_) => refreshSlots(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'catalog_node_configs',
          callback: (_) => refreshSlots(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'vendor_global_scheduling',
          callback: (_) => refreshSlots(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'global_scheduling',
          callback: (_) => refreshSlots(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'service_scheduling',
          callback: (_) => refreshSlots(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'calendar_schedules',
          callback: (_) => refreshSlots(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'availability_blocks',
          callback: (_) => refreshSlots(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'vendor_wallets',
          callback: (_) => _refreshVcsCodAllowed(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'wallet_transactions',
          callback: (_) => _refreshVcsCodAllowed(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'vendors',
          callback: (_) => _refreshVcsCodAllowed(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'settings',
          callback: (_) => _refreshVcsCodAllowed(),
        )
        .subscribe();
  }

  @override
  void dispose() {
    _bookedForNameCtrl.dispose();
    _bookedForPhoneCtrl.dispose();
    _slotChannel?.unsubscribe();
    super.dispose();
  }

  Future<void> _fetchPendingCancellationFee() async {
    try {
      final fee = await BookingsService().getPendingCancellationFees();
      if (mounted) setState(() => _pendingCancellationFee = fee);
    } catch (_) {}
  }

  static const _monthNames = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  String _formatDate(DateTime d) =>
      '${d.day} ${_monthNames[d.month - 1]} ${d.year}';

  double get _subtotal =>
      ref.read(cartSubtotalProvider);

  double get _discount =>
      _selectedCoupon?.calculateDiscount(_subtotal) ?? 0.0;

  // Union of serviceId + parentNodeId + rootCategoryId for every cart item.
  // Passed to AvailableCouponsSheet and validate_coupon RPC for applicability.
  List<String> get _cartNodeIds {
    final items = ref.read(cartProvider);
    final ids = <String>{};
    for (final item in items) {
      ids.add(item.serviceId);
      if (item.parentNodeId != null) ids.add(item.parentNodeId!);
      if (item.rootCategoryId != null) ids.add(item.rootCategoryId!);
    }
    return ids.toList();
  }

  double get _tax => _taxTotal;

  double get _surge => _surgeTotal;

  int get _availablePoints {
    return ref
            .read(customerLoyaltyProvider)
            .whenOrNull(data: (l) => l.availablePoints) ??
        0;
  }

  int get _loyaltyRedeemPoints {
    if (!_usePoints) return 0;
    final settings = ref
        .read(loyaltySettingsProvider)
        .whenOrNull(data: (s) => s);
    if (settings == null || !settings.isEnabled || !settings.redeemEnabled) {
      return 0;
    }
    if (_availablePoints < settings.minRedeemPoints) return 0;
    final baseTotal = _subtotal + _surge + _tax - _discount;
    final maxDiscount = baseTotal * settings.maxRedeemPercentage / 100;
    return _availablePoints.clamp(0, maxDiscount.floor());
  }

  double get _loyaltyDiscount => _loyaltyRedeemPoints.toDouble();

  double get _grandTotal =>
      (_subtotal + _surge + _preferredVendorFeeAmount + _tax + _serviceChargeTotal + _pendingCancellationFee - _discount - _loyaltyDiscount)
          .clamp(0.0, double.infinity);

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: now,
      firstDate: now,
      lastDate: now.add(const Duration(days: 90)),
      builder: (ctx, child) => Theme(
        data: Theme.of(ctx).copyWith(
          colorScheme: Theme.of(ctx).colorScheme.copyWith(
                primary: AppColors.primary,
              ),
        ),
        child: child!,
      ),
    );
    if (picked != null) {
      ref.invalidate(timeSlotsProvider);
      setState(() {
        _selectedDate = picked;
        _selectedSlot = null;
      });
    }
  }

  // Returns the vendor ID if the cart contains VCS items, null otherwise.
  String? get _vcsVendorId => ref
      .read(cartProvider)
      .where((i) => i.customServiceId != null)
      .map((i) => i.vendorId)
      .firstOrNull;

  Future<void> _pickCoupon() async {
    final result = await showModalBottomSheet<CouponModel>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AvailableCouponsSheet(
        subtotal: _subtotal,
        selectedCoupon: _selectedCoupon,
        cartNodeIds: _cartNodeIds,
        vendorId: _vcsVendorId,
      ),
    );
    if (result != null) {
      setState(() => _selectedCoupon = result);
    }
  }

  Future<String?> _selectPaymentMethod({
    bool isAmc = false,
    bool codAllowed = true,
    bool onlineAllowed = true,
    String? vendorId,
  }) {
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PaymentSelectionSheet(
        isAmc: isAmc,
        codAllowed: codAllowed,
        onlineAllowed: onlineAllowed,
        vendorId: vendorId,
      ),
    );
  }

  Future<void> _placeBooking() async {
    final items = ref.read(cartProvider);
    if (items.isEmpty) return;

    if (_selectedAddress == null) {
      await _showValidationDialog('Address Required', 'Please select a delivery address before proceeding.');
      return;
    }

    // Serviceability check against selected service address.
    final serviceability = await ServiceabilityService()
        .check(_selectedAddress!.latitude, _selectedAddress!.longitude);
    if (!mounted) return;
    if (serviceability != ServiceabilityResult.serviceable) {
      await showServiceAreaUnavailableDialog(context);
      if (!mounted) return;
      return;
    }

    if (_selectedDate == null) {
      await _showValidationDialog('Date Required', 'Please select a service date before proceeding.');
      return;
    }
    if (_selectedSlot == null) {
      await _showValidationDialog('Time Slot Required', 'Please select a time slot before proceeding.');
      return;
    }

    // ── Active-status pre-check (catalog + custom services) ─────────────────
    // Refreshes is_active from the DB for every cart item before proceeding.
    // Inactive items are auto-removed and the customer sees a clear message.
    // Mirrors the backend triggers on booking_items but surfaces the error
    // before any payment or booking write occurs.
    final removedNames = await _validateCartServices(items);
    if (!mounted) return;
    if (removedNames.isNotEmpty) {
      await showServiceUnavailableDialog(context, serviceNames: removedNames);
      return;
    }

    // ── Location availability pre-check ─────────────────────────────────────
    // Runs before opening the payment sheet so the customer never sees a
    // "Booking failed" error for a location-restricted service. Shows the
    // same "Service Not Available in Your Area" dialog used elsewhere in the
    // app; customer dismisses it and stays on the checkout screen.
    final locationError = await _checkLocationAvailability(items);
    if (!mounted) return;
    if (locationError != null) {
      await showServiceAreaUnavailableDialog(context, message: locationError);
      return;
    }

    // ── VCS serving-area pre-check ───────────────────────────────────────────
    // Runs before the payment dialog so the customer never enters the payment
    // flow for a vendor that doesn't serve their selected address.
    try {
      await CheckoutService().validateVcsServingAreas(
        items: items,
        address: _selectedAddress!,
      );
    } on Exception catch (e) {
      if (!mounted) return;
      await _showValidationDialog(
        'Not Available in Your Area',
        e.toString().replaceFirst('Exception: ', ''),
      );
      return;
    }

    // ── Server-side coupon applicability check ───────────────────────────────
    if (_selectedCoupon != null) {
      try {
        await ref
            .read(couponServiceProvider)
            .validateCoupon(
              code: _selectedCoupon!.code,
              subtotal: _subtotal,
              cartNodeIds: _cartNodeIds,
              vendorId: _vcsVendorId,
            );
      } catch (e) {
        if (!mounted) return;
        setState(() => _selectedCoupon = null);
        _showError(e.toString().replaceFirst('Exception: ', ''));
        return;
      }
    }

    // ── Slot lock ─────────────────────────────────────────────────────────────
    // Lock every cart item's slot before opening the payment sheet.
    // VCS locks are vendor-scoped; regular service locks have no vendor.
    // If any item's slot is full, mark it sold-out and abort — do not remove.
    setState(() => _soldOutServiceIds = {});
    if (_selectedSlot != null && _selectedDate != null) {
      final dateStr = _selectedDate!.toIso8601String().substring(0, 10);
      final failedIds = <String>{};

      // VCS item — single vendor-scoped lock
      final vcsItem = items.cast<CartItem?>()
          .firstWhere((i) => i!.isCustomService, orElse: () => null);
      if (vcsItem != null && vcsItem.vendorId != null) {
        try {
          final lockId = await Supabase.instance.client.rpc('lock_slot', params: {
            'p_vendor_id':    vcsItem.vendorId!,
            'p_service_date': dateStr,
            'p_slot_time':    _selectedSlot!.label,
            'p_lock_type':    'checkout',
            'p_service_id':   vcsItem.serviceId,
          });
          if (!mounted) return;
          if (lockId == null) failedIds.add(vcsItem.serviceId);
        } catch (e) {
          debugPrint('[DODO][SlotLock] slot lock error: $e');
          failedIds.add(vcsItem.serviceId);
        }
      }

      // Regular non-AMC items — lock each individually
      for (final item in items.where((i) => !i.isCustomService && !i.isAmc)) {
        try {
          final lockId = await Supabase.instance.client.rpc('lock_slot', params: {
            'p_service_date': dateStr,
            'p_slot_time':    _selectedSlot!.label,
            'p_lock_type':    'checkout',
            'p_service_id':   item.serviceId,
          });
          if (!mounted) return;
          if (lockId == null) failedIds.add(item.serviceId);
        } catch (e) {
          debugPrint('[DODO][SlotLock] slot lock error: $e');
          failedIds.add(item.serviceId);
        }
      }

      if (failedIds.isNotEmpty) {
        ref.invalidate(timeSlotsProvider);
        setState(() {
          _soldOutServiceIds = failedIds;
          _selectedSlot = null;
        });
        _showError('An item from your cart is not available.');
        return;
      }
    }

    // ── Payment method selection ─────────────────────────────────────────────
    // For VCS or preferred-vendor carts, check vendor wallet before showing Cash option.
    final vcsItemForCod = items.cast<CartItem?>()
        .firstWhere((i) => i!.isCustomService, orElse: () => null);
    final effectiveVendorIdForCod =
        vcsItemForCod?.vendorId ?? _selectedPreferredVendorId;
    bool codAllowed = _liveVcsCodAllowed ?? true;
    if (effectiveVendorIdForCod != null) {
      try {
        final result = await Supabase.instance.client.rpc(
          'get_vendor_wallet_cod_allowed',
          params: {'p_vendor_id': effectiveVendorIdForCod},
        );
        if (!mounted) return;
        codAllowed = result as bool? ?? true;
        _liveVcsCodAllowed = codAllowed;
      } catch (_) {}
    } else {
      codAllowed = true;
    }

    // For VCS bookings, check whether online payment is enabled on this platform.
    bool onlineAllowed = true;
    final hasVcsItems = items.any((i) => i.isCustomService && i.vcsPricingType != null);
    if (hasVcsItems) {
      try {
        final row = await Supabase.instance.client
            .from('settings')
            .select('setting_value')
            .eq('setting_key', 'vcs_online_payment_enabled')
            .maybeSingle();
        if (!mounted) return;
        onlineAllowed = (row?['setting_value'] as String? ?? 'true') != 'false';
      } catch (_) {}
    }

    final paymentMethod = await _selectPaymentMethod(
      isAmc: items.any((i) => i.isAmc),
      codAllowed: codAllowed,
      onlineAllowed: onlineAllowed,
      vendorId: effectiveVendorIdForCod,
    );
    debugPrint('[DODO][Razorpay][TRACE] payment selected: paymentMethod=$paymentMethod');
    if (!mounted || paymentMethod == null) {
      debugPrint('[DODO][Razorpay][TRACE] ✗ paymentMethod is null or unmounted — returning early');
      return;
    }

    final redeemPoints = _loyaltyRedeemPoints;

    debugPrint('[DODO][PV Assignment] checkout vendor = $_selectedPreferredVendorId');

    // Safety re-check: verify selected vendor has not become busy since selection.
    if (_selectedPreferredVendorId != null) {
      final safetyDate = _selectedDate!.toIso8601String().substring(0, 10);
      debugPrint('[DODO][PV BUSY] vendor=${_selectedPreferredVendorId}');
      try {
        final isBusy = await ref.read(vendorBusyProvider((
          vendorId: _selectedPreferredVendorId!,
          date: safetyDate,
        )).future);
        debugPrint('[DODO][PV BUSY] isBusy=$isBusy');
        if (!mounted) return;
        if (isBusy) {
          setState(() {
            _selectedPreferredVendorId = null;
            _preferredVendorFeeAmount = 0.0;
          });
          _showError(
            'This vendor is currently busy. Please select another vendor or No Preference.',
          );
          return;
        }
      } catch (e) {
        debugPrint('[DODO][PV BUSY] safety check error: $e — proceeding');
      }
    }

    debugPrint('[DODO][Checkout] _placeBooking starting — inModal=${widget.inModal}');
    setState(() => _placing = true);
    debugPrint('[DODO][Checkout] _placing=true');
    try {
      debugPrint('[DODO][Checkout] → awaiting createCartBooking...');
      final booking = await CheckoutService().createCartBooking(
        items: items,
        address: _selectedAddress!,
        date: _selectedDate!,
        slot: _selectedSlot!,
        couponId: _selectedCoupon?.id,
        discountAmount: _discount + _loyaltyDiscount,
        taxAmount: _tax,
        surgeAmount: _surge,
        surgeName: _displaySurge.isEnabled && _surgeTotal > 0 ? _displaySurge.surgeName : null,
        surgeType: _displaySurge.isEnabled && _surgeTotal > 0 ? _displaySurge.surgeType : null,
        surgeValue: _displaySurge.isEnabled && _surgeTotal > 0 ? _displaySurge.surgeValue : null,
        preferredVendorId: _selectedPreferredVendorId,
        preferredVendorFeeAmount: _preferredVendorFeeAmount > 0 ? _preferredVendorFeeAmount : null,
        paymentMethod: paymentMethod,
        globalAddonsTotal: ref.read(globalAddonsTotalProvider),
        serviceChargeAmount: _serviceChargeTotal,
        bookedForName: _bookedForNameCtrl.text.trim().isEmpty
            ? null
            : _bookedForNameCtrl.text.trim(),
        bookedForPhone: _bookedForPhoneCtrl.text.trim().isEmpty
            ? null
            : _bookedForPhoneCtrl.text.trim(),
      );
      debugPrint('[DODO][Checkout] ✓ createCartBooking returned — id=${booking.id}');

      // ── Razorpay payment ───────────────────────────────────────────────────
      //
      // Failure semantics mirror booking_gate.dart:
      //   launchCheckout throws  → edge fn never responded; no charge possible
      //                            → cancel booking, preserve cart for retry.
      //   result.status='failure'→ definitive SDK failure or modal dismissed
      //                            → cancel booking, preserve cart for retry.
      //   result.status='external_wallet' → payment may still complete in wallet
      //                            → preserve booking AND cart (uncertain outcome).
      //   verifyPayment throws   → SDK said 'success'; customer may be charged
      //                            → preserve booking AND cart; contact support.
      if (paymentMethod == 'online') {
        // ── Checkout ───────────────────────────────────────────────────────────
        late RazorpayCallbackData result;
        try {
          debugPrint('[DODO][Razorpay][TRACE] → launchCheckout(${booking.id})');
          result = await RazorpayService().launchCheckout(booking.id);
        } catch (e) {
          // Edge function never responded — definitely no charge.
          // Cancel the booking; cart stays intact for retry from cart.
          debugPrint('[DODO][Razorpay][TRACE] launchCheckout error — cancelling ${booking.id}: $e');
          try {
            await ref.read(bookingsServiceProvider).cancelBooking(
              booking.id,
              reason: 'payment_failed',
            );
          } catch (_) {}
          CheckoutService().cancelAmcContractForBooking(booking.id);
          if (!mounted) return;
          await showPaymentFailedDialog(
            context,
            onBackToCart: _navigateBackToCart,
          );
          return;
        }

        debugPrint(
          '[DODO][Razorpay][TRACE] result: status=${result.status}'
          '  paymentId=${result.paymentId}  orderId=${result.orderId}'
          '  errorCode=${result.errorCode}  wallet=${result.walletName}',
        );

        if (result.status == 'external_wallet') {
          // Customer redirected to wallet app — payment may still complete.
          // Preserve the booking; cart NOT cleared (payment outcome uncertain).
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(
                'Please complete payment via '
                '${result.walletName ?? 'external wallet'}. Your booking is saved.',
              ),
              backgroundColor: const Color(0xFFEA4335),
              behavior: SnackBarBehavior.floating,
            ));
          }
          return;
        }

        if (result.status != 'success') {
          // Definitive failure or dismissal — cancel the booking.
          // clearCart() only runs on the success path below, so cart is preserved.
          debugPrint('[DODO][Razorpay][TRACE] payment failed/dismissed — cancelling ${booking.id}');
          try {
            await ref.read(bookingsServiceProvider).cancelBooking(
              booking.id,
              reason: 'payment_failed',
            );
          } catch (_) {}
          CheckoutService().cancelAmcContractForBooking(booking.id);
          if (!mounted) return;
          await showPaymentFailedDialog(
            context,
            onBackToCart: _navigateBackToCart,
          );
          return;
        }

        // ── HMAC verification ──────────────────────────────────────────────────
        debugPrint('[DODO][Razorpay][TRACE] → verifyPayment(${booking.id})');
        try {
          await RazorpayService().verifyPayment(
            bookingId: booking.id,
            paymentId: result.paymentId!,
            orderId: result.orderId!,
            signature: result.signature!,
          );
          debugPrint('[DODO][Razorpay][TRACE] ✓ verifyPayment succeeded');
        } catch (e) {
          // SDK said 'success' — customer may have been charged.
          // Do NOT cancel. Preserve the booking AND the cart.
          debugPrint('[DODO][Razorpay][TRACE] verifyPayment error: $e');
          if (mounted) {
            showDialog<void>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('Verification Failed'),
                content: const Text(
                  'Payment verification failed. Your booking has been saved.\n\n'
                  'If you were charged, please contact support with your booking ID.',
                ),
                actions: [FilledButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('OK'))],
              ),
            );
          }
          return;
        }
        // Customer notification for online payment — fire-and-forget; must not block success path.
        CheckoutService().sendBookingConfirmedNotification(booking.id);
        // Promote PV/VCS booking to 'assigned', send vendor/customer PV notifications,
        // and send AMC renewal notifications — all deferred to after payment is verified.
        CheckoutService().finalizeOnlineBookingAfterPayment(booking.id);
        if (!mounted) return;
      }

      ref.invalidate(myBookingsProvider);
      ref.invalidate(timeSlotsProvider);

      // Record loyalty redemption after booking is confirmed
      if (redeemPoints > 0) {
        debugPrint('[DODO][Checkout] → awaiting recordRedemption($redeemPoints pts)...');
        try {
          await LoyaltyService().recordRedemption(
            bookingId: booking.id,
            points: redeemPoints,
          );
          debugPrint('[DODO][Checkout] ✓ recordRedemption done');
          ref.invalidate(customerLoyaltyProvider);
          ref.invalidate(loyaltyTransactionsProvider);
        } catch (e) {
          debugPrint('[DODO][Checkout] Loyalty redemption record failed (non-fatal): $e');
        }
      }

      // Mark any outstanding COD cancellation fees as collected
      if (_pendingCancellationFee > 0) {
        try {
          await BookingsService().markCancellationFeesCollected();
          debugPrint('[DODO][Checkout] ✓ cancellation fees marked collected');
        } catch (e) {
          debugPrint('[DODO][Checkout] cancellation fee collection mark failed (non-fatal): $e');
        }
      }

      debugPrint('[DODO][Checkout] → clearCart()');
      ref.read(cartProvider.notifier).clearCart();
      debugPrint('[DODO][Checkout] ✓ clearCart done');

      debugPrint('[DODO][Checkout] mounted=$mounted (pre-dialog check)');
      if (!mounted) {
        debugPrint('[DODO][Checkout] ✗ unmounted before dialog — returning');
        return;
      }
      if (widget.inModal) {
        // Capture the root navigator before the dialog opens.
        // After popUntil runs inside the callbacks, this NavigatorState and
        // its .context remain valid (the Navigator itself is never popped).
        final navigator = Navigator.of(context);
        debugPrint('[DODO][Checkout] → showBookingSuccessDialog (inModal path)');
        await showBookingSuccessDialog(
          context,
          booking,
          onClose: () {
            debugPrint('[DODO][SuccessDialog] onClose → popUntil(isFirst)');
            navigator.popUntil((route) => route.isFirst);
            debugPrint('[DODO][SuccessDialog] onClose popUntil done');
          },
          onViewBookings: () {
            debugPrint('[DODO][SuccessDialog] onViewBookings → popUntil(isFirst)');
            navigator.popUntil((route) => route.isFirst);
            if (booking.isAmc) {
              navigator.context.push('/amc-plans');
            } else {
              debugPrint('[DODO][SuccessDialog] onViewBookings popUntil done — openMyBookings');
              openMyBookings(navigator.context);
            }
          },
        );
        debugPrint('[DODO][Checkout] ✓ showBookingSuccessDialog awaited/returned');
      } else {
        debugPrint('[DODO][Checkout] → context.go(/booking-success)');
        context.go('/booking-success', extra: booking);
        debugPrint('[DODO][Checkout] ✓ context.go called');
      }
    } catch (e) {
      debugPrint('[DODO][Checkout] ✗ exception: $e');
      if (!mounted) {
        debugPrint('[DODO][Checkout] ✗ unmounted in catch — cannot show error');
        return;
      }
      if (isBookingRestrictionError(e)) {
        await showBookingRestrictedDialog(context);
      } else if (e.toString().contains('slot_taken')) {
        setState(() => _selectedSlot = null);
        _showError('This slot has just been taken. Please select another time slot.');
      } else {
        _showError('Booking failed: $e');
      }
    } finally {
      debugPrint('[DODO][Checkout] finally — mounted=$mounted');
      if (mounted) setState(() => _placing = false);
      debugPrint('[DODO][Checkout] finally done');
    }
  }

  /// Checks whether every item in [items] is still active (both DODO catalog
  /// services and vendor custom services). Removes inactive items from the cart
  /// and returns their display names. Returns an empty list when all are active.
  Future<List<String>> _validateCartServices(List<CartItem> items) async {
    final db = Supabase.instance.client;
    final removed = <String>[];

    // ── Vendor custom services ───────────────────────────────────────────────
    final customItems = items
        .where((i) => i.isCustomService && i.customServiceId != null)
        .toList();
    if (customItems.isNotEmpty) {
      try {
        final ids = customItems.map((i) => i.customServiceId!).toList();
        final rows = await db
            .from('vendor_service_requests')
            .select('id, service_name, is_active')
            .inFilter('id', ids);
        for (final row in rows as List) {
          final r = row as Map<String, dynamic>;
          if (!(r['is_active'] as bool? ?? false)) {
            final name = r['service_name'] as String? ?? 'A service';
            final id = r['id'] as String;
            final cartItem = customItems.firstWhere(
              (i) => i.customServiceId == id,
              orElse: () => customItems.first,
            );
            ref.read(cartProvider.notifier).removeFromCart(cartItem.bookingId);
            removed.add(name);
          }
        }
      } catch (e) {
        debugPrint('[DODO][Checkout] Custom service active check failed (non-fatal): $e');
      }
    }

    // ── DODO catalog services ────────────────────────────────────────────────
    // Uses check_node_availability RPC (no coords) so path-scoped pauses on
    // catalog_node_relationships are caught, not just catalog_nodes status.
    final seen = <String>{};
    for (final item in items.where((i) => !i.isCustomService)) {
      final key = '${item.serviceId}:${item.parentNodeId}';
      if (seen.contains(key)) continue;
      seen.add(key);
      try {
        bool isUnavailable = false;

        final result = await db.rpc('check_node_availability', params: {
          'p_node_id': item.serviceId,
          'p_parent_id': item.parentNodeId,
        });
        if (result is Map) {
          final status =
              (result as Map<String, dynamic>)['status'] as String? ?? 'active';
          if (status != 'active') isUnavailable = true;
        }

        // Fallback when parentNodeId is unknown: the RPC skips relationship
        // edges without a parent — check them directly.
        if (!isUnavailable && item.parentNodeId == null) {
          final relRows = await db
              .from('catalog_node_relationships')
              .select('availability_status')
              .eq('child_id', item.serviceId);
          isUnavailable = (relRows as List).any((r) {
            final s =
                (r as Map<String, dynamic>)['availability_status'] as String? ??
                    'active';
            return s != 'active';
          });
        }

        if (isUnavailable) {
          for (final cartItem in items.where(
            (i) =>
                !i.isCustomService &&
                i.serviceId == item.serviceId &&
                i.parentNodeId == item.parentNodeId,
          )) {
            ref.read(cartProvider.notifier).removeFromCart(cartItem.bookingId);
          }
          removed.add(item.serviceName);
        }
      } catch (e) {
        debugPrint('[DODO][Checkout] Catalog availability check failed (non-fatal): $e');
      }
    }

    return removed;
  }

  /// Returns a customer-facing error string if any cart item is unavailable
  /// at [_selectedAddress], or null if all items are available.
  ///
  /// With coordinates: calls check_node_availability RPC per item using the
  /// full path context (serviceId + parentNodeId) — same check the catalog
  /// modal shows. Falls back silently on RPC errors (checkout enforces it).
  ///
  /// Without coordinates: checks whether any location restriction rows exist
  /// for each service. If so, the customer must pin their address on the map
  /// before we can verify eligibility.
  Future<String?> _checkLocationAvailability(List<CartItem> items) async {
    final address = _selectedAddress!;
    final checked = <String>{};

    if (address.latitude != null && address.longitude != null) {
      final service = CatalogService();
      for (final item in items) {
        if (item.isCustomService) continue;
        if (checked.contains(item.serviceId)) continue;
        checked.add(item.serviceId);
        final result = await service.checkAvailability(
          item.serviceId,
          item.parentNodeId,
          lat: address.latitude,
          lng: address.longitude,
        );
        if (result.status != 'active') {
          return result.message ?? '${item.serviceName} is not available in your area.';
        }
      }
    } else {
      final db = Supabase.instance.client;
      for (final item in items) {
        if (item.isCustomService) continue;
        if (checked.contains(item.serviceId)) continue;
        checked.add(item.serviceId);
        try {
          final rows = await db
              .from('catalog_node_location_restrictions')
              .select('id')
              .eq('node_id', item.serviceId)
              .limit(1);
          if ((rows as List).isNotEmpty) {
            return '${item.serviceName} has location restrictions. '
                'Please update your address with a map pin to confirm availability.';
          }
        } catch (e) {
          debugPrint('[DODO][Checkout] Location pre-check (no-coords) error: $e');
        }
      }
    }

    return null;
  }

  Future<void> _changeAddress() async {
    final result = await Navigator.of(context).push<AddressModel>(
      MaterialPageRoute(
        builder: (_) => const AddressScreen(pickMode: true),
      ),
    );
    if (!mounted) return;
    if (result != null) {
      setState(() {
        _selectedAddress = result;
        _selectedPreferredVendorId = null;
        _preferredVendorFeeAmount = 0.0;
      });
    } else {
      // User may have changed the default without explicitly selecting.
      // Reset so whenData re-picks the current default.
      setState(() => _selectedAddress = null);
    }
    ref.invalidate(addressNotifierProvider);
  }

  // Called by the payment-failed dialog's "Back to Cart" button.
  // Dismisses the checkout screen so the customer lands back on their cart.
  void _navigateBackToCart() {
    if (widget.inModal) {
      Navigator.of(context).pop();
    } else if (context.canPop()) {
      context.pop();
    }
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Text(message),
        backgroundColor: AppColors.error,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 3),
      ));
  }

  Future<void> _showValidationDialog(String title, String message) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          title,
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
        ),
        content: Text(
          message,
          style: const TextStyle(fontSize: 14, height: 1.5),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Auto-pop when every item is removed while the booking flow is inactive.
    // The _placing guard prevents this from firing on the success path where
    // clearCart() is called while _placing == true.
    ref.listen<List<CartItem>>(cartProvider, (previous, next) {
      if (next.isEmpty && !_placing && mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_placing) _navigateBackToCart();
        });
      }
      if (_soldOutServiceIds.isNotEmpty) {
        final remaining = next.map((i) => i.serviceId).toSet();
        if (!_soldOutServiceIds.any(remaining.contains)) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) setState(() => _soldOutServiceIds = {});
          });
        }
      }
    });

    final items = ref.watch(cartProvider);
    final addressAsync = ref.watch(addressNotifierProvider);

    // Resolve tax per cart item so ancestor-scoped configs apply correctly.
    // Each item's own serviceId + parentNodeId is used; amounts are summed.
    debugPrint('[DODO][Checkout][Tax] ── build: ${items.length} cart item(s)');
    var newTaxTotal = 0.0;
    TaxSettingsModel? firstTax;
    for (final item in items) {
      final taxAsync = ref.watch(resolvedTaxProvider((
        serviceId: item.serviceId,
        parentNodeId: item.parentNodeId,
      )));
      debugPrint('[DODO][Checkout][Tax]   item=${item.serviceName}  '
          'parentNodeId=${item.parentNodeId}  '
          'resolved=${taxAsync.valueOrNull?.taxValue}%');
      final taxSettings = taxAsync.valueOrNull ?? TaxSettingsModel.defaults;
      newTaxTotal += taxSettings.computeTax(item.totalPrice);
      if (taxAsync.hasValue) firstTax ??= taxSettings;
    }
    if (items.isEmpty) {
      firstTax = ref.watch(taxSettingsProvider).valueOrNull ?? TaxSettingsModel.defaults;
    }
    _taxTotal = newTaxTotal;
    _displayTax = firstTax ?? TaxSettingsModel.defaults;

    // Resolve surge fee per cart item so ancestor-scoped configs apply correctly.
    var newSurgeTotal = 0.0;
    SurgeFeeModel? firstSurge;
    for (final item in items) {
      final surgeAsync = ref.watch(resolvedSurgeFeeProvider((
        serviceId: item.serviceId,
        parentNodeId: item.parentNodeId,
        customServiceId: item.customServiceId,
      )));
      final surgeSettings = surgeAsync.valueOrNull ?? SurgeFeeModel.defaults;
      final surgeAmount = surgeSettings.computeSurge(item.totalPrice);
      newSurgeTotal += surgeAmount;
      if (surgeAsync.hasValue) firstSurge ??= surgeSettings;
    }
    if (items.isEmpty) {
      firstSurge = ref.watch(surgeFeeSettingsProvider).valueOrNull ?? SurgeFeeModel.defaults;
    }
    _surgeTotal = newSurgeTotal;
    _displaySurge = firstSurge ?? SurgeFeeModel.defaults;

    // Resolve service charge total; keep previous value while RPC is in flight
    // so the grand total doesn't flash to 0 on every quantity change.
    final scAsync = ref.watch(serviceChargeTotalProvider);
    _serviceChargeTotal = scAsync.when(
      data: (v) => v,
      loading: () => _serviceChargeTotal,
      error: (_, __) => _serviceChargeTotal,
    );

    // Resolve loyalty earn points per cart item using scoped catalog config.
    final globalLoyalty =
        ref.watch(loyaltySettingsProvider).valueOrNull ?? LoyaltySettingsModel.defaults;
    var earnedPoints = 0;
    if (globalLoyalty.isEnabled && globalLoyalty.earnEnabled) {
      for (final item in items) {
        final loyaltyAsync = ref.watch(resolvedLoyaltyConfigProvider((
          serviceId: item.serviceId,
          parentNodeId: item.parentNodeId,
          customServiceId: item.customServiceId,
        )));
        final cfg = loyaltyAsync.valueOrNull;
        earnedPoints += computeLoyaltyPoints(cfg, globalLoyalty, item.totalPrice);
      }
    }
    debugPrint('[DODO][Checkout][Tax] totalTax=$_taxTotal  rate=${_displayTax.taxValue}%');
    final dateStr =
        _selectedDate?.toIso8601String().substring(0, 10);
    final serviceId =
        items.isNotEmpty ? items.first.serviceId : '';
    final parentNodeId =
        items.isNotEmpty ? items.first.parentNodeId : null;
    final distinctVcsIds = items
        .where((i) => i.isCustomService)
        .map((i) => i.customServiceId ?? i.serviceId)
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    final customServiceId = distinctVcsIds.length > 1
        ? distinctVcsIds.join(',')
        : (items.isNotEmpty ? items.first.customServiceId : null);
    final vendorId =
        items.isNotEmpty ? items.first.vendorId : null;
    debugPrint('[DODO][Checkout][Slots] timeSlotsProvider key: '
        'date=$dateStr  serviceId=$serviceId  parentNodeId=$parentNodeId  vendorId=$vendorId  customServiceId=$customServiceId');
    final slotsAsync = dateStr != null
        ? ref.watch(timeSlotsProvider((date: dateStr, serviceId: serviceId, parentNodeId: parentNodeId, vendorId: vendorId, customServiceId: customServiceId)))
        : null;

    // Pre-select default address; revert to default if selected address was deleted
    addressAsync.whenData((list) {
      if (list.isEmpty) return;
      final stillValid = _selectedAddress != null &&
          list.any((a) => a.id == _selectedAddress!.id);
      if (!stillValid) {
        final def = list.firstWhere((a) => a.isDefault, orElse: () => list.first);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _selectedAddress = def);
        });
      }
    });

    // ── Shared list content ─────────────────────────────────────────────────
    final listChildren = <Widget>[
      // Sold-out banner — shown when a slot was full at checkout attempt
      if (_soldOutServiceIds.isNotEmpty)
        Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.red.shade50,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.red.shade200, width: 0.8),
          ),
          child: Row(
            children: [
              Icon(Icons.error_outline_rounded,
                  color: Colors.red.shade700, size: 16),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'A service just got sold out and is not available from your cart.',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: Colors.red.shade700,
                      ),
                ),
              ),
            ],
          ),
        ),

      // Order Summary — collapsible with quantity controls
      _OrderSummarySection(
          items: items, soldOutServiceIds: _soldOutServiceIds),
      const SizedBox(height: 16),

      // Address
      _SectionCard(
        title: 'Service Address',
        child: addressAsync.when(
          loading: () => const Center(
              child: Padding(
            padding: EdgeInsets.all(16),
            child: CircularProgressIndicator(strokeWidth: 2),
          )),
          error: (e, _) => _ErrorRow(
            message: 'Could not load addresses',
            onRetry: () => ref.invalidate(addressNotifierProvider),
          ),
          data: (list) {
            if (list.isEmpty) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'No saved addresses.',
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall
                          ?.copyWith(color: AppColors.textSecondary),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _changeAddress,
                      icon: const Icon(Icons.add_rounded, size: 16),
                      label: const Text('Add Address'),
                    ),
                  ],
                ),
              );
            }
            final addr = _selectedAddress != null &&
                    list.any((a) => a.id == _selectedAddress!.id)
                ? _selectedAddress!
                : list.firstWhere((a) => a.isDefault, orElse: () => list.first);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _AddressRadioTile(
                  address: addr,
                  selected: true,
                  onTap: () {},
                ),
                TextButton.icon(
                  onPressed: _changeAddress,
                  icon: const Icon(Icons.swap_horiz_rounded, size: 16),
                  label: const Text('Change Address'),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    foregroundColor: AppColors.primary,
                    textStyle: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w600),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ],
            );
          },
        ),
      ),
      const SizedBox(height: 16),

      // Date
      _SectionCard(
        title: 'Service Date',
        child: Clickable(
          onTap: _pickDate,
          child: Container(
            padding: const EdgeInsets.symmetric(
                horizontal: 14, vertical: 13),
            decoration: BoxDecoration(
              border: Border.all(
                color: _selectedDate != null
                    ? AppColors.primary
                    : AppColors.border,
                width: _selectedDate != null ? 1.5 : 1,
              ),
              borderRadius: BorderRadius.circular(10),
              color: _selectedDate != null
                  ? AppColors.primary.withAlpha(10)
                  : AppColors.surfaceVariant,
            ),
            child: Row(
              children: [
                Icon(
                  Icons.calendar_today_rounded,
                  size: 18,
                  color: _selectedDate != null
                      ? AppColors.primary
                      : AppColors.textHint,
                ),
                const SizedBox(width: 10),
                Text(
                  _selectedDate != null
                      ? _formatDate(_selectedDate!)
                      : 'Select a date',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: _selectedDate != null
                            ? AppColors.textPrimary
                            : AppColors.textHint,
                        fontWeight: _selectedDate != null
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                ),
                const Spacer(),
                const Icon(Icons.chevron_right_rounded,
                    size: 18, color: AppColors.textHint),
              ],
            ),
          ),
        ),
      ),
      const SizedBox(height: 16),

      // Time Slot
      _SectionCard(
        title: 'Time Slot',
        child: _selectedDate == null
            ? Text(
                'Select a date first.',
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: AppColors.textHint),
              )
            : slotsAsync!.when(
                loading: () => const Center(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
                error: (e, _) => e is AvailabilityBlockedException
                    ? _BlockedRow(reason: e.reason)
                    : _ErrorRow(
                        message: 'Could not load time slots',
                        onRetry: () => ref.invalidate(
                          timeSlotsProvider((date: dateStr!, serviceId: serviceId, parentNodeId: parentNodeId, vendorId: vendorId, customServiceId: customServiceId)),
                        ),
                      ),
                data: (slots) => _SlotGrid(
                  slots: slots,
                  selected: _selectedSlot,
                  onSelect: (s) =>
                      setState(() => _selectedSlot = s),
                ),
              ),
      ),
      const SizedBox(height: 16),

      // Coupon
      _SectionCard(
        title: 'Coupon',
        child: _selectedCoupon == null
            ? OutlinedButton.icon(
                onPressed: _pickCoupon,
                icon: const Icon(Icons.local_offer_outlined, size: 16),
                label: const Text('Apply Coupon'),
                style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(44)),
              )
            : _AppliedCouponRow(
                coupon: _selectedCoupon!,
                subtotal: _subtotal,
                onRemove: () =>
                    setState(() => _selectedCoupon = null),
                onChange: _pickCoupon,
              ),
      ),
      const SizedBox(height: 16),

      // Booking for someone else
      _SectionCard(
        title: 'Booking for someone else',
        trailing: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: AppColors.primary.withAlpha(20),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            'Optional',
            style: TextStyle(
              fontSize: 11,
              color: AppColors.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: _bookedForNameCtrl,
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(
                  labelText: 'Name',
                  hintText: 'Full name',
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10)),
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 12),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _bookedForPhoneCtrl,
                keyboardType: TextInputType.phone,
                decoration: InputDecoration(
                  labelText: 'Phone',
                  hintText: '10-digit number',
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10)),
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 12),
                  isDense: true,
                ),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),

      // Loyalty Points
      _LoyaltySection(
        usePoints: _usePoints,
        onToggle: (v) => setState(() => _usePoints = v),
        redeemPoints: _loyaltyRedeemPoints,
        availablePoints: _availablePoints,
      ),
      const SizedBox(height: 16),

      // Cancellation Policy (only shown when at least one policy is enabled)
      const _CancellationPolicySection(),
      const SizedBox(height: 16),

      // Preferred Vendor
      if (items.isNotEmpty && (_selectedAddress?.hasCoordinates ?? false)) ...[
        _PreferredVendorSection(
          serviceId: items.first.serviceId,
          parentNodeId: items.first.parentNodeId,
          lat: _selectedAddress!.latitude!,
          lng: _selectedAddress!.longitude!,
          selectedVendorId: _selectedPreferredVendorId,
          date: _selectedDate,
          onSelect: (vendorId, fee) {
            debugPrint('[DODO][PV Assignment] selected vendor = $vendorId');
            setState(() {
              _selectedPreferredVendorId = vendorId;
              _preferredVendorFeeAmount = fee;
            });
            _refreshVcsCodAllowed();
          },
        ),
        const SizedBox(height: 16),
      ],

      // Price Summary
      _SectionCard(
        title: 'Price Summary',
        child: _PriceSummary(
          subtotal: _subtotal,
          discount: _discount,
          loyaltyDiscount: _loyaltyDiscount,
          surge: _surge,
          preferredVendorFee: _preferredVendorFeeAmount,
          serviceCharge: _serviceChargeTotal,
          tax: _tax,
          grandTotal: _grandTotal,
          surgeLabel: _displaySurge.displayLabel,
          showSurgeLine: _displaySurge.isEnabled && _surge > 0,
          taxLabel: _displayTax.displayLabel,
          showTaxLine: _displayTax.isEnabled &&
              _displayTax.applyOnServices &&
              _displayTax.displaySeparately,
          earnedPoints: earnedPoints,
          pendingCancellationFee: _pendingCancellationFee,
        ),
      ),
    ];

    // Resolve minimum-order state (same logic as _CheckoutBar in cart_screen.dart).
    final globalMin =
        ref.watch(globalMinOrderAmountProvider).valueOrNull ?? 100.0;
    final checkItems =
        items.where((i) => !i.isAmc && !i.isCustomService).toList();
    double? effectiveFailingMin;
    for (final item in checkItems) {
      final effectiveMin = item.minimumOrderAmount ?? globalMin;
      if (effectiveMin > 0 && _subtotal < effectiveMin) {
        effectiveFailingMin = effectiveMin;
        break;
      }
    }
    final hasMinimumCard = effectiveFailingMin != null ||
        checkItems.any((i) => (i.minimumOrderAmount ?? 0) > 0);
    final minOrderMet = effectiveFailingMin == null;

    final placeBar = _PlaceBookingBar(
      grandTotal: _grandTotal,
      loading: _placing,
      enabled: !_placing && items.isNotEmpty && minOrderMet,
      onPressed: _placeBooking,
      showMinOrderCard: hasMinimumCard,
      effectiveFailingMin: effectiveFailingMin,
      subtotal: _subtotal,
    );

    // ── Modal layout: Column with bounded Expanded + sticky footer ───────────
    // Avoids embedding Scaffold inside PageSheet, which produces zero-size
    // RenderBox errors during hit-testing (box.dart / shifted_box.dart).
    if (widget.inModal) {
      return Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              children: listChildren,
            ),
          ),
          placeBar,
        ],
      );
    }

    // ── Full-screen layout: standard Scaffold ────────────────────────────────
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Checkout'),
        backgroundColor: AppColors.surface,
        foregroundColor: AppColors.textPrimary,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(0.8),
          child: Container(height: 0.8, color: AppColors.divider),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [...listChildren, const SizedBox(height: 100)],
      ),
      bottomNavigationBar: placeBar,
    );
  }
}

// ── Section Card ──────────────────────────────────────────────────────────────

class _SectionCard extends StatelessWidget {
  final String title;
  final Widget child;
  final Widget? trailing;

  const _SectionCard({
    required this.title,
    required this.child,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border, width: 0.8),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(6),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(title,
                    style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              ),
              if (trailing != null) trailing!,
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }
}

// ── Order Summary — collapsible with cart controls ────────────────────────────

class _OrderSummarySection extends ConsumerStatefulWidget {
  final List<CartItem> items;
  final Set<String> soldOutServiceIds;
  const _OrderSummarySection(
      {required this.items, this.soldOutServiceIds = const {}});

  @override
  ConsumerState<_OrderSummarySection> createState() =>
      _OrderSummarySectionState();
}

class _OrderSummarySectionState
    extends ConsumerState<_OrderSummarySection> {
  bool _expanded = true;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final items = widget.items;
    final totalQty = items.fold<int>(0, (s, i) => s + i.quantity);
    final subtotal = ref.watch(cartSubtotalProvider);

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border, width: 0.8),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(6),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ── Clickable header ──────────────────────────────────────────────
          InkWell(
            borderRadius: _expanded
                ? const BorderRadius.vertical(top: Radius.circular(16))
                : BorderRadius.circular(16),
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
              child: Row(
                children: [
                  Text(
                    'Order Summary',
                    style: tt.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppColors.primary.withAlpha(15),
                      borderRadius: BorderRadius.circular(100),
                    ),
                    child: Text(
                      '$totalQty',
                      style: tt.labelSmall?.copyWith(
                        color: AppColors.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '₹${subtotal.toInt()}',
                    style: tt.labelMedium?.copyWith(
                      color: AppColors.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 6),
                  AnimatedRotation(
                    turns: _expanded ? 0.5 : 0.0,
                    duration: const Duration(milliseconds: 200),
                    child: const Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 18,
                      color: AppColors.textHint,
                    ),
                  ),
                ],
              ),
            ),
          ),

          // ── Expandable items ──────────────────────────────────────────────
          if (_expanded) ...[
            const Divider(
                color: AppColors.divider, height: 0, thickness: 0.8),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Column(
                children:
                    items.map((item) => _CheckoutItemTile(
                          item: item,
                          soldOut: widget.soldOutServiceIds.contains(item.serviceId),
                        )).toList(),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ── Checkout item tile (quantity controls + remove + add-on breakdown) ───────

class _CheckoutItemTile extends ConsumerWidget {
  final CartItem item;
  final bool soldOut;
  const _CheckoutItemTile({required this.item, this.soldOut = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tt = Theme.of(context).textTheme;
    final notifier = ref.read(cartProvider.notifier);
    final addonsTotal =
        item.addons.fold(0.0, (s, a) => s + a.addonPrice);
    final basePrice = item.unitPrice - addonsTotal;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _CheckoutThumbnail(imageUrl: item.imageUrl),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // ── Main line: name / subtext / stepper / total ───────────
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Text(
                                  item.serviceName,
                                  style: tt.bodySmall?.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: soldOut
                                        ? AppColors.textSecondary
                                        : null,
                                  ),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (soldOut) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: Colors.red.shade100,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    'Sold Out',
                                    style: tt.labelSmall?.copyWith(
                                      color: Colors.red.shade700,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 9,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          if (item.isAmc)
                            const _CheckoutAmcLabel()
                          else ...[
                            if (item.selectedAttributeLabel != null)
                              Text(
                                'For: ${item.selectedAttributeLabel}',
                                style: tt.labelSmall?.copyWith(
                                    color: AppColors.textSecondary),
                              ),
                            Text(
                              item.addons.isEmpty
                                  ? '₹${item.unitPrice.toInt()} per unit'
                                  : '₹${basePrice.toInt()} base',
                              style: tt.labelSmall?.copyWith(
                                  color: AppColors.textSecondary),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    _CheckoutQtyStepper(
                      quantity: item.quantity,
                      onDecrement: () => notifier.updateQuantity(
                          item.bookingId, item.quantity - 1),
                      onIncrement: () => notifier.updateQuantity(
                          item.bookingId, item.quantity + 1),
                    ),
                    const SizedBox(width: 10),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          '₹${item.totalPrice.toInt()}',
                          style: tt.labelMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: AppColors.primary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () =>
                              notifier.removeFromCart(item.bookingId),
                          child: const Padding(
                            padding: EdgeInsets.all(2),
                            child: Icon(Icons.close_rounded,
                                size: 15, color: AppColors.textHint),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),

                // ── Add-on breakdown (mirrors cart screen expanded view) ──
                if (item.addons.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  ...item.addons.map((a) => _CheckoutAddonRow(addon: a)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CheckoutAddonRow extends StatelessWidget {
  final SelectedAddon addon;
  const _CheckoutAddonRow({required this.addon});

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '+ ${addon.addonName}',
              style: tt.labelSmall
                  ?.copyWith(color: AppColors.textSecondary),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Text(
            '₹${addon.addonPrice.toInt()}',
            style: tt.labelSmall
                ?.copyWith(color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }
}

class _CheckoutThumbnail extends StatelessWidget {
  final String? imageUrl;
  const _CheckoutThumbnail({this.imageUrl});

  @override
  Widget build(BuildContext context) {
    if (imageUrl != null && imageUrl!.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.network(
          imageUrl!,
          width: 48,
          height: 48,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => _placeholder(),
        ),
      );
    }
    return _placeholder();
  }

  Widget _placeholder() => Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          color: AppColors.primaryLight,
          borderRadius: BorderRadius.circular(8),
        ),
        child: const Icon(
          Icons.home_repair_service_rounded,
          size: 22,
          color: AppColors.primary,
        ),
      );
}

class _CheckoutAmcLabel extends StatelessWidget {
  const _CheckoutAmcLabel();

  @override
  Widget build(BuildContext context) {
    return Text(
      'AMC',
      style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: const Color(0xFF3182CE),
            fontWeight: FontWeight.w700,
          ),
    );
  }
}

class _CheckoutQtyStepper extends StatelessWidget {
  final int quantity;
  final VoidCallback onDecrement;
  final VoidCallback onIncrement;

  const _CheckoutQtyStepper({
    required this.quantity,
    required this.onDecrement,
    required this.onIncrement,
  });

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _CheckoutQtyBtn(icon: Icons.remove_rounded, onTap: onDecrement),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(
              '$quantity',
              style: tt.labelMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          _CheckoutQtyBtn(icon: Icons.add_rounded, onTap: onIncrement),
        ],
      ),
    );
  }
}

class _CheckoutQtyBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  const _CheckoutQtyBtn({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        child: Icon(icon, size: 14, color: AppColors.primary),
      ),
    );
  }
}

// ── Address radio tile ────────────────────────────────────────────────────────

class _AddressRadioTile extends StatelessWidget {
  final AddressModel address;
  final bool selected;
  final VoidCallback onTap;

  const _AddressRadioTile({
    required this.address,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return Clickable(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color:
                selected ? AppColors.primary : AppColors.border,
            width: selected ? 1.5 : 1,
          ),
          color: selected
              ? AppColors.primary.withAlpha(10)
              : AppColors.surface,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_off_rounded,
              size: 20,
              color: selected
                  ? AppColors.primary
                  : AppColors.textHint,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        address.label,
                        style: tt.labelMedium?.copyWith(
                            fontWeight: FontWeight.w700),
                      ),
                      if (address.isDefault) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppColors.primary.withAlpha(20),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            'Default',
                            style: tt.labelSmall?.copyWith(
                              color: AppColors.primary,
                              fontSize: 10,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    address.fullAddress,
                    style: tt.bodySmall
                        ?.copyWith(color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Slot grid ─────────────────────────────────────────────────────────────────

class _SlotGrid extends StatelessWidget {
  final List<TimeSlotModel> slots;
  final TimeSlotModel? selected;
  final ValueChanged<TimeSlotModel> onSelect;

  const _SlotGrid({
    required this.slots,
    required this.selected,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;

    if (slots.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            const Icon(Icons.schedule_outlined,
                size: 16, color: AppColors.textHint),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'No time slots available for this date. Try selecting a different date.',
                style: tt.bodySmall?.copyWith(color: AppColors.textSecondary),
              ),
            ),
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = constraints.maxWidth >= 460 ? 4 : constraints.maxWidth >= 300 ? 3 : 2;
        return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
            crossAxisSpacing: 8,
            mainAxisSpacing: 8,
            childAspectRatio: (constraints.maxWidth - (cols - 1) * 8) / cols / 44,
          ),
          itemCount: slots.length,
          itemBuilder: (_, i) => TimeSlotCard(
            slot: slots[i],
            isSelected: selected?.id == slots[i].id,
            onTap: slots[i].isAvailable ? () => onSelect(slots[i]) : null,
          ),
        );
      },
    );
  }
}

// ── Applied coupon row ────────────────────────────────────────────────────────

class _AppliedCouponRow extends StatelessWidget {
  final CouponModel coupon;
  final double subtotal;
  final VoidCallback onRemove;
  final VoidCallback onChange;

  const _AppliedCouponRow({
    required this.coupon,
    required this.subtotal,
    required this.onRemove,
    required this.onChange,
  });

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final discount = coupon.calculateDiscount(subtotal);
    return Row(
      children: [
        Container(
          padding:
              const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: AppColors.primary,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            coupon.code,
            style: tt.labelMedium?.copyWith(
              color: Colors.white,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            'Save ₹${discount.toStringAsFixed(0)}',
            style: tt.bodySmall?.copyWith(
              color: AppColors.success,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        TextButton(
          onPressed: onChange,
          style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8)),
          child: const Text('Change'),
        ),
        Clickable(
          onTap: onRemove,
          child: const Icon(Icons.close_rounded,
              size: 18, color: AppColors.textHint),
        ),
      ],
    );
  }
}

// ── Loyalty section ───────────────────────────────────────────────────────────

class _LoyaltySection extends ConsumerWidget {
  final bool usePoints;
  final ValueChanged<bool> onToggle;
  final int redeemPoints;
  final int availablePoints;

  const _LoyaltySection({
    required this.usePoints,
    required this.onToggle,
    required this.redeemPoints,
    required this.availablePoints,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settingsAsync = ref.watch(loyaltySettingsProvider);

    return settingsAsync.when(
      loading: () => const SizedBox.shrink(),
      error: (_, _) => const SizedBox.shrink(),
      data: (settings) {
        if (!settings.isEnabled || !settings.redeemEnabled) {
          return const SizedBox.shrink();
        }
        if (availablePoints == 0) return const SizedBox.shrink();

        final canRedeem = availablePoints >= settings.minRedeemPoints;

        return _SectionCard(
          title: 'Loyalty Points',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.stars_rounded,
                      size: 16, color: Color(0xFFFFD700)),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '$availablePoints pts available',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: AppColors.textPrimary,
                            fontWeight: FontWeight.w500,
                          ),
                    ),
                  ),
                  Switch(
                    value: usePoints && canRedeem,
                    onChanged: canRedeem ? onToggle : null,
                    activeColor: AppColors.primary,
                  ),
                ],
              ),
              if (!canRedeem) ...[
                const SizedBox(height: 4),
                Text(
                  'Need ${settings.minRedeemPoints} pts minimum to redeem.',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: AppColors.textHint,
                      ),
                ),
              ] else if (usePoints && redeemPoints > 0) ...[
                const SizedBox(height: 6),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFD700).withAlpha(20),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: const Color(0xFFFFD700).withAlpha(80),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.check_circle_outline_rounded,
                          size: 14, color: Color(0xFFFFD700)),
                      const SizedBox(width: 6),
                      Text(
                        'Saving ₹$redeemPoints using $redeemPoints pts',
                        style:
                            Theme.of(context).textTheme.labelSmall?.copyWith(
                                  color: const Color(0xFFB8860B),
                                  fontWeight: FontWeight.w600,
                                ),
                      ),
                    ],
                  ),
                ),
                if (redeemPoints < availablePoints) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Max ${settings.maxRedeemPercentage.toStringAsFixed(0)}% of order value - ${availablePoints - redeemPoints} pts carry forward',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: AppColors.textHint,
                        ),
                  ),
                ],
              ],
            ],
          ),
        );
      },
    );
  }
}


// ── Preferred Vendor Section ──────────────────────────────────────────────────

class _PreferredVendorSection extends ConsumerWidget {
  final String serviceId;
  final String? parentNodeId;
  final double lat;
  final double lng;
  final String? selectedVendorId;
  final DateTime? date;
  final void Function(String? vendorId, double fee) onSelect;

  const _PreferredVendorSection({
    required this.serviceId,
    required this.parentNodeId,
    required this.lat,
    required this.lng,
    required this.selectedVendorId,
    required this.onSelect,
    this.date,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vendorsAsync = ref.watch(
      preferredVendorsForServiceProvider((
        serviceId: serviceId,
        parentNodeId: parentNodeId,
        lat: lat,
        lng: lng,
      )),
    );

    final dateStr = date != null
        ? '${date!.year}-${date!.month.toString().padLeft(2, '0')}-${date!.day.toString().padLeft(2, '0')}'
        : null;

    return vendorsAsync.when(
      loading: () => const SizedBox.shrink(),
      error: (_, _) => const SizedBox.shrink(),
      data: (vendors) {
        if (vendors.isEmpty) return const SizedBox.shrink();
        return _SectionCard(
          title: 'Preferred Vendors',
          child: SizedBox(
            height: 140,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(bottom: 4),
              itemCount: vendors.length + 1,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (_, i) {
                if (i == 0) {
                  return _VendorCard(
                    label: 'No Preference',
                    sublabel: 'Any available vendor',
                    feeLabel: null,
                    selected: selectedVendorId == null,
                    onTap: () => onSelect(null, 0.0),
                  );
                }
                final v = vendors[i - 1];
                return _VendorCard(
                  label: v.businessName,
                  sublabel: v.rating != null
                      ? '★ ${v.rating!.toStringAsFixed(1)}'
                      : null,
                  feeLabel: v.preferredVendorFee > 0
                      ? '+₹${v.preferredVendorFee.toInt()}'
                      : null,
                  selected: selectedVendorId == v.id,
                  onTap: () => onSelect(v.id, v.preferredVendorFee),
                  vendorId: v.id,
                  date: dateStr,
                );
              },
            ),
          ),
        );
      },
    );
  }
}

class _VendorCard extends ConsumerWidget {
  final String label;
  final String? sublabel;
  final String? feeLabel;
  final bool selected;
  final VoidCallback onTap;
  final String? vendorId;
  final String? date;

  const _VendorCard({
    required this.label,
    required this.selected,
    required this.onTap,
    this.sublabel,
    this.feeLabel,
    this.vendorId,
    this.date,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tt = Theme.of(context).textTheme;

    bool? isBusyValue;
    if (vendorId != null && date != null) {
      isBusyValue = ref
          .watch(vendorBusyProvider((vendorId: vendorId!, date: date!)))
          .valueOrNull;
    }
    final bool isBusy = isBusyValue ?? false;
    final bool effectiveSelected = selected && !isBusy;

    return Clickable(
      onTap: isBusy ? null : onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: 130,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: effectiveSelected ? AppColors.primary : AppColors.border,
            width: effectiveSelected ? 1.5 : 1,
          ),
          color: effectiveSelected
              ? AppColors.primary.withAlpha(10)
              : AppColors.surface,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              effectiveSelected
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_off_rounded,
              size: 14,
              color: effectiveSelected ? AppColors.primary : AppColors.textHint,
            ),
            const SizedBox(height: 6),
            Text(
              label,
              style: tt.labelMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: effectiveSelected
                    ? AppColors.primary
                    : AppColors.textPrimary,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            if (sublabel != null) ...[
              const SizedBox(height: 2),
              Text(
                sublabel!,
                style: tt.labelSmall?.copyWith(color: AppColors.textSecondary),
              ),
            ],
            const SizedBox(height: 6),
            if (vendorId != null && date != null && isBusyValue != null) ...[
              const SizedBox(height: 4),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 5,
                    height: 5,
                    decoration: BoxDecoration(
                      color: isBusy ? AppColors.error : AppColors.success,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      isBusy ? 'Currently Busy' : 'Available',
                      style: TextStyle(
                        fontSize: 9,
                        color: isBusy ? AppColors.error : AppColors.success,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.1,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ],
            if (feeLabel != null) ...[
              const SizedBox(height: 4),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: AppColors.primary.withAlpha(15),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  feeLabel!,
                  style: tt.labelSmall?.copyWith(
                    color: AppColors.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ── Price summary ─────────────────────────────────────────────────────────────

class _PriceSummary extends StatelessWidget {
  final double subtotal;
  final double discount;
  final double loyaltyDiscount;
  final double surge;
  final double preferredVendorFee;
  final double serviceCharge;
  final double tax;
  final double grandTotal;
  final String surgeLabel;
  final bool showSurgeLine;
  final String taxLabel;
  final bool showTaxLine;
  final int earnedPoints;
  final double pendingCancellationFee;

  const _PriceSummary({
    required this.subtotal,
    required this.discount,
    required this.loyaltyDiscount,
    required this.surge,
    this.preferredVendorFee = 0.0,
    this.serviceCharge = 0.0,
    required this.tax,
    required this.grandTotal,
    this.surgeLabel = 'Surge Fee',
    this.showSurgeLine = false,
    this.taxLabel = 'GST (18%)',
    this.showTaxLine = true,
    this.earnedPoints = 0,
    this.pendingCancellationFee = 0.0,
  });

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return Column(
      children: [
        _Row(label: 'Subtotal', value: '₹${subtotal.toInt()}', tt: tt),
        if (discount > 0) ...[
          const SizedBox(height: 8),
          _Row(
            label: 'Coupon Discount',
            value: '- ₹${discount.toStringAsFixed(0)}',
            tt: tt,
            valueColor: AppColors.success,
          ),
        ],
        if (loyaltyDiscount > 0) ...[
          const SizedBox(height: 8),
          _Row(
            label: 'Loyalty Points',
            value: '- ₹${loyaltyDiscount.toInt()}',
            tt: tt,
            valueColor: const Color(0xFFFFD700),
          ),
        ],
        if (showSurgeLine && surge > 0) ...[
          const SizedBox(height: 8),
          _Row(label: surgeLabel, value: '₹${surge.toInt()}', tt: tt),
        ],
        if (preferredVendorFee > 0) ...[
          const SizedBox(height: 8),
          _Row(
            label: 'Preferred Vendor Fee',
            value: '₹${preferredVendorFee.toInt()}',
            tt: tt,
          ),
        ],
        if (serviceCharge > 0) ...[
          const SizedBox(height: 8),
          _Row(label: 'Service Charge', value: '₹${serviceCharge.toInt()}', tt: tt),
        ],
        if (showTaxLine && tax > 0) ...[
          const SizedBox(height: 8),
          _Row(label: taxLabel, value: '₹${tax.toInt()}', tt: tt),
        ],
        if (pendingCancellationFee > 0) ...[
          const SizedBox(height: 8),
          _Row(
            label: 'Outstanding Cancellation Fee',
            value: '₹${pendingCancellationFee.toInt()}',
            tt: tt,
            valueColor: AppColors.error,
          ),
        ],
        if (earnedPoints > 0) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFFFD700).withAlpha(20),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: const Color(0xFFFFD700).withAlpha(80),
                width: 0.8,
              ),
            ),
            child: Row(
              children: [
                const Icon(Icons.stars_rounded,
                    size: 15, color: Color(0xFFFFD700)),
                const SizedBox(width: 6),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Earn $earnedPoints loyalty points (₹$earnedPoints)',
                        style: tt.bodySmall?.copyWith(
                          color: const Color(0xFFB8860B),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        'Added to your wallet after booking.',
                        style: tt.labelSmall?.copyWith(
                          color: const Color(0xFFB8860B).withAlpha(180),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: Divider(color: AppColors.divider, height: 0),
        ),
        _Row(
          label: 'Total',
          value: '₹${grandTotal.toInt()}',
          tt: tt,
          bold: true,
        ),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  final String label;
  final String value;
  final TextTheme tt;
  final bool bold;
  final Color? valueColor;

  const _Row({
    required this.label,
    required this.value,
    required this.tt,
    this.bold = false,
    this.valueColor,
  });

  @override
  Widget build(BuildContext context) {
    final base = bold
        ? tt.titleSmall?.copyWith(fontWeight: FontWeight.w700)
        : tt.bodySmall?.copyWith(color: AppColors.textSecondary);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: base),
        Text(
          value,
          style: base?.copyWith(
            color: valueColor ?? (bold ? AppColors.primary : null),
          ),
        ),
      ],
    );
  }
}

// ── Availability blocked row ──────────────────────────────────────────────────

class _BlockedRow extends StatelessWidget {
  const _BlockedRow({this.reason});
  final String? reason;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.event_busy_rounded, size: 16, color: AppColors.error),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Vendor unavailable on this date.',
                  style: tt.bodySmall?.copyWith(
                    color: AppColors.error,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (reason != null && reason!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(reason!, style: tt.bodySmall?.copyWith(color: AppColors.textSecondary)),
                ],
                const SizedBox(height: 2),
                Text(
                  'Please select a different date.',
                  style: tt.bodySmall?.copyWith(color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Error row ─────────────────────────────────────────────────────────────────

class _ErrorRow extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _ErrorRow({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const Icon(Icons.error_outline_rounded,
            size: 16, color: AppColors.error),
        const SizedBox(width: 8),
        Expanded(
          child: Text(message,
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: AppColors.error)),
        ),
        TextButton(onPressed: onRetry, child: const Text('Retry')),
      ],
    );
  }
}

// ── Sticky place booking bar ──────────────────────────────────────────────────

class _PlaceBookingBar extends StatelessWidget {
  final double grandTotal;
  final bool loading;
  final bool enabled;
  final VoidCallback onPressed;
  final bool showMinOrderCard;
  final double? effectiveFailingMin;
  final double subtotal;

  const _PlaceBookingBar({
    required this.grandTotal,
    required this.loading,
    required this.enabled,
    required this.onPressed,
    this.showMinOrderCard = false,
    this.effectiveFailingMin,
    this.subtotal = 0,
  });

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return Container(
      padding: EdgeInsets.fromLTRB(
        20,
        12,
        20,
        12 + MediaQuery.of(context).padding.bottom,
      ),
      decoration: BoxDecoration(
        color: AppColors.surface,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(18),
            blurRadius: 12,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showMinOrderCard) ...[
            MinOrderCard(
              effectiveMinimum: effectiveFailingMin,
              currentTotal: subtotal,
            ),
            const SizedBox(height: 10),
          ],
          Row(
            children: [
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '₹${grandTotal.toInt()}',
                    style: tt.headlineSmall?.copyWith(
                      color: AppColors.primary,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Text(
                    'incl. taxes',
                    style: tt.labelSmall?.copyWith(color: AppColors.textHint),
                  ),
                ],
              ),
              const SizedBox(width: 16),
              Expanded(
                child: FilledButton(
                  onPressed: enabled ? onPressed : null,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                  ),
                  child: loading
                      ? const SizedBox(
                          height: 20,
                          width: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Text(
                          effectiveFailingMin != null
                              ? 'Minimum Order Not Met'
                              : 'Place Booking',
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w700),
                        ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}


// ── Cancellation Policy Section ───────────────────────────────────────────────

class _CancellationPolicySlab {
  final int fromMinutes;
  final int? toMinutes;
  final double feeAmount;
  const _CancellationPolicySlab(
      {required this.fromMinutes, this.toMinutes, required this.feeAmount});

  String get rangeLabel {
    String fmt(int m) {
      final h = m / 60.0;
      return h == h.truncateToDouble()
          ? '${h.toInt()}h'
          : '${h.toStringAsFixed(1)}h';
    }
    return toMinutes == null
        ? '${fmt(fromMinutes)}+'
        : '${fmt(fromMinutes)} – ${fmt(toMinutes!)}';
  }
}

class _CancellationPolicyInfo {
  final String label;
  final List<_CancellationPolicySlab> slabs;
  const _CancellationPolicyInfo({required this.label, required this.slabs});
}

final _cancellationPoliciesProvider =
    FutureProvider.autoDispose<List<_CancellationPolicyInfo>>((ref) async {
  final client = Supabase.instance.client;
  final rows = await client
      .from('cancellation_policies')
      .select(
          'label, policy_type, cancellation_policy_slabs(from_minutes, to_minutes, fee_amount, sort_order)')
      .eq('is_enabled', true)
      .order('policy_type');

  return (rows as List).map((row) {
    final slabRows = List<Map<String, dynamic>>.from(
        row['cancellation_policy_slabs'] as List? ?? []);
    slabRows.sort((a, b) {
      final so = ((a['sort_order'] as num?) ?? 0)
          .compareTo(((b['sort_order'] as num?) ?? 0));
      if (so != 0) return so;
      return ((a['from_minutes'] as num?) ?? 0)
          .compareTo(((b['from_minutes'] as num?) ?? 0));
    });
    return _CancellationPolicyInfo(
      label: row['label'] as String? ?? '',
      slabs: slabRows
          .map((s) => _CancellationPolicySlab(
                fromMinutes: (s['from_minutes'] as num?)?.toInt() ?? 0,
                toMinutes: (s['to_minutes'] as num?)?.toInt(),
                feeAmount: (s['fee_amount'] as num?)?.toDouble() ?? 0,
              ))
          .toList(),
    );
  }).toList();
});

class _CancellationPolicySection extends ConsumerStatefulWidget {
  const _CancellationPolicySection();

  @override
  ConsumerState<_CancellationPolicySection> createState() =>
      _CancellationPolicySectionState();
}

class _CancellationPolicySectionState
    extends ConsumerState<_CancellationPolicySection>
    with SingleTickerProviderStateMixin {
  bool _expanded = false;
  late final AnimationController _animCtrl;
  late final Animation<double> _chevronTurns;

  @override
  void initState() {
    super.initState();
    _animCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    );
    _chevronTurns = Tween<double>(begin: 0.0, end: 0.5).animate(
      CurvedAnimation(parent: _animCtrl, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _animCtrl.dispose();
    super.dispose();
  }

  void _toggle() {
    setState(() => _expanded = !_expanded);
    if (_expanded) {
      _animCtrl.forward();
    } else {
      _animCtrl.reverse();
    }
  }

  static String _durationLabel(int minutes) {
    if (minutes <= 0) return '0 minutes';
    if (minutes < 60) return '$minutes minute${minutes == 1 ? '' : 's'}';
    final h = minutes ~/ 60;
    final m = minutes % 60;
    if (m == 0) return h == 1 ? '1 hour' : '$h hours';
    return '${h}h ${m}m';
  }

  static String _afterLabel(int fromMinutes) {
    if (fromMinutes <= 0) return 'Immediately';
    if (fromMinutes < 60) {
      return 'After $fromMinutes minute${fromMinutes == 1 ? '' : 's'}';
    }
    final h = fromMinutes ~/ 60;
    final m = fromMinutes % 60;
    if (m == 0) return 'After ${h == 1 ? '1 Hour' : '$h Hours'}';
    return 'After ${h}h ${m}m';
  }

  @override
  Widget build(BuildContext context) {
    final policiesAsync = ref.watch(_cancellationPoliciesProvider);
    return policiesAsync.when(
      loading: () => const SizedBox.shrink(),
      error: (_, __) => const SizedBox.shrink(),
      data: (policies) {
        final active = policies.where((p) => p.slabs.isNotEmpty).toList();
        if (active.isEmpty) return const SizedBox.shrink();

        final tt = Theme.of(context).textTheme;

        return Container(
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.border, width: 0.8),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withAlpha(6),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // ── Collapsed header ─────────────────────────────────────────
              InkWell(
                onTap: _toggle,
                borderRadius: BorderRadius.circular(16),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 14),
                  child: Row(
                    children: [
                      const Icon(Icons.shield_outlined,
                          size: 18, color: AppColors.textSecondary),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Cancellation Policy',
                          style: tt.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                      RotationTransition(
                        turns: _chevronTurns,
                        child: const Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 20,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // ── Expandable content ───────────────────────────────────────
              AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeInOut,
                child: _expanded
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Divider(height: 1, color: AppColors.border),
                          Padding(
                            padding:
                                const EdgeInsets.fromLTRB(16, 12, 16, 16),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: _buildSlabRows(active, tt),
                            ),
                          ),
                        ],
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        );
      },
    );
  }

  List<Widget> _buildSlabRows(
      List<_CancellationPolicyInfo> policies, TextTheme tt) {
    final rows = <Widget>[];
    for (final policy in policies) {
      for (final slab in policy.slabs) {
        if (rows.isNotEmpty) {
          rows.add(const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Divider(height: 1, color: AppColors.border),
          ));
        }
        final isFree = slab.feeAmount == 0;
        final isFullAmount = slab.feeAmount == -1;
        final title = isFree
            ? 'Free Cancellation'
            : _afterLabel(slab.fromMinutes);
        final subtitle = isFree
            ? slab.toMinutes != null
                ? 'Cancel up to ${_durationLabel(slab.toMinutes!)} before the booking starts for a full refund.'
                : 'Free cancellation at any time before the booking starts.'
            : isFullAmount
                ? 'No refund will be given. The full booking amount will be charged.'
                : 'A cancellation fee of ₹${slab.feeAmount.toStringAsFixed(0)} may apply.';
        rows.add(_CancellationSlabRow(
          isFree: isFree,
          title: title,
          subtitle: subtitle,
          tt: tt,
        ));
      }
    }
    return rows;
  }
}

class _CancellationSlabRow extends StatelessWidget {
  final bool isFree;
  final String title;
  final String subtitle;
  final TextTheme tt;

  const _CancellationSlabRow({
    required this.isFree,
    required this.title,
    required this.subtitle,
    required this.tt,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(
            isFree
                ? Icons.check_circle_rounded
                : Icons.info_rounded,
            size: 18,
            color: isFree
                ? const Color(0xFF16A34A)
                : const Color(0xFF2563EB),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: tt.bodySmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: tt.bodySmall?.copyWith(
                  color: AppColors.textSecondary,
                  fontWeight: FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
