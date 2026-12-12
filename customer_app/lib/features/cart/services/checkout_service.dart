import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../models/time_slot_model.dart';
import '../../../models/booking_model.dart';
import '../../../models/address_model.dart';
import '../models/cart_item.dart';
import '../../amc/services/amc_visit_number_service.dart';
import '../../booking/services/coupon_service.dart';
import '../../service_charge/services/service_charge_service.dart';


class CheckoutService {
  static const _phoneKey = 'dodo_auth_phone';
  final _client = Supabase.instance.client;
  final _couponService = CouponService();

  static double _haversineKm(
      double lat1, double lng1, double lat2, double lng2) {
    const r = 6371.0;
    final dLat = (lat2 - lat1) * math.pi / 180.0;
    final dLng = (lng2 - lng1) * math.pi / 180.0;
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1 * math.pi / 180.0) *
            math.cos(lat2 * math.pi / 180.0) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return r * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }

  Future<String> _getCustomerId() async {
    final phone = (await SharedPreferences.getInstance()).getString(_phoneKey);
    if (phone == null) throw Exception('Not authenticated');
    final row = await _client
        .from('customers')
        .select('id')
        .eq('phone', phone)
        .single();
    return row['id'] as String;
  }

  Future<BookingModel> createCartBooking({
    required List<CartItem> items,
    required AddressModel address,
    required DateTime date,
    required TimeSlotModel slot,
    String? couponId,
    double discountAmount = 0.0,
    double taxAmount = 0.0,
    double surgeAmount = 0.0,
    String? surgeName,
    String? surgeType,
    double? surgeValue,
    String? preferredVendorId,
    double? preferredVendorFeeAmount,
    String paymentMethod = 'cash',
    String paymentStatus = 'pending',
    double globalAddonsTotal = 0.0,
    double serviceChargeAmount = 0.0,
    String? bookedForName,
    String? bookedForPhone,
  }) async {
    assert(items.isNotEmpty, 'Cannot create a booking with an empty cart');
    debugPrint('[DODO][Checkout] createCartBooking started — ${items.length} item(s)');
    debugPrint('[DODO][PV Assignment] createBooking preferredVendorId = $preferredVendorId');

    final customerId = await _getCustomerId();
    debugPrint('[DODO][Checkout] customer_id=$customerId');

    final subtotal =
        items.fold(0.0, (sum, i) => sum + i.totalPrice) + globalAddonsTotal;
    final tax = taxAmount;
    final surge = surgeAmount;
    final pvFee = preferredVendorFeeAmount ?? 0.0;
    // Always re-derive SC server-side — never trust the client-passed value.
    final serviceCharge =
        await ServiceChargeService().resolveCartServiceCharge(items);
    final gross = subtotal + surge + pvFee + tax + serviceCharge;
    final totalAmount = (gross - discountAmount).clamp(0.0, double.infinity);
    final serviceDate = date.toIso8601String().substring(0, 10);

    debugPrint('[DODO][Checkout] subtotal=₹$subtotal  surge=₹$surge  tax=₹$tax  discount=₹$discountAmount  total=₹$totalAmount');
    debugPrint('[DODO][Checkout] Address object — id=${address.id}  lat=${address.latitude}  lng=${address.longitude}  full="${address.fullAddress}"');
    debugPrint('[DODO][Checkout] Booking payload — lat=${address.latitude}  lng=${address.longitude}');

    // ── Custom service active-status enforcement ─────────────────────────────
    // Validates every custom service in the cart is still active before any
    // DB write occurs. This mirrors the trigger on booking_items but surfaces
    // a human-readable message instead of a raw Postgres exception.
    final customServiceIds = items
        .where((i) => i.isCustomService && i.customServiceId != null)
        .map((i) => i.customServiceId!)
        .toList();
    if (customServiceIds.isNotEmpty) {
      final rows = await _client
          .from('vendor_service_requests')
          .select('id, service_name, is_active, vendors(is_active)')
          .inFilter('id', customServiceIds);
      for (final row in rows as List) {
        final map = row as Map<String, dynamic>;
        final isActive = map['is_active'] as bool? ?? false;
        final vendorMap = map['vendors'] as Map<String, dynamic>?;
        final vendorIsActive = vendorMap?['is_active'] as bool? ?? true;
        if (!isActive || !vendorIsActive) {
          final name = map['service_name'] as String? ?? 'A service';
          throw Exception(
            '"$name" is no longer available. Please remove it from your cart before checking out.',
          );
        }
      }
    }

    // ── VCS vendor serving-area enforcement ──────────────────────────────────
    await validateVcsServingAreas(items: items, address: address);

    // ── Catalog service active-status enforcement ────────────────────────────
    // Use check_node_availability RPC (no coords) so path-scoped pauses on
    // catalog_node_relationships are caught, not just catalog_nodes status.
    // Fallback: when parentNodeId is null the RPC skips relationship edges —
    // explicitly query catalog_node_relationships to catch path-scoped pauses.
    final checkedAvail = <String>{};
    for (final item in items.where((i) => !i.isCustomService)) {
      final key = '${item.serviceId}:${item.parentNodeId}';
      if (checkedAvail.contains(key)) continue;
      checkedAvail.add(key);

      bool isUnavailable = false;

      final avail = await _client.rpc('check_node_availability', params: {
        'p_node_id': item.serviceId,
        'p_parent_id': item.parentNodeId,
      });
      if (avail is Map) {
        final status =
            (avail as Map<String, dynamic>)['status'] as String? ?? 'active';
        if (status != 'active') isUnavailable = true;
      }

      if (!isUnavailable && item.parentNodeId == null) {
        final relRows = await _client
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
        throw Exception(
          '"${item.serviceName}" is no longer available. Please remove it from your cart before checking out.',
        );
      }
    }

    // ── Location-availability enforcement ────────────────────────────────────
    // Custom service items have no catalog_nodes entry, so location restriction
    // checks are skipped for them — only DODO catalog items are checked.
    final checked = <String>{};
    if (address.latitude == null || address.longitude == null) {
      for (final item in items) {
        if (item.isCustomService) continue;
        if (checked.contains(item.serviceId)) continue;
        checked.add(item.serviceId);
        final rows = await _client
            .from('catalog_node_location_restrictions')
            .select('id')
            .eq('node_id', item.serviceId)
            .limit(1);
        if ((rows as List).isNotEmpty) {
          throw Exception(
            '${item.serviceName}: This service has location restrictions. '
            'Please select an address with valid coordinates to continue.',
          );
        }
      }
    } else {
      for (final item in items) {
        if (item.isCustomService) continue;
        if (checked.contains(item.serviceId)) continue;
        checked.add(item.serviceId);
        try {
          final avail = await _client.rpc('check_node_availability', params: {
            'p_node_id': item.serviceId,
            'p_parent_id': item.parentNodeId,
            'p_lat': address.latitude,
            'p_lng': address.longitude,
          });
          if (avail is Map) {
            final status =
                (avail as Map<String, dynamic>)['status'] as String? ??
                    'active';
            if (status != 'active') {
              final msg =
                  (avail)['message'] as String? ??
                      'Not available in your area.';
              throw Exception('${item.serviceName}: $msg');
            }
          }
        } catch (e) {
          if (e is Exception) rethrow;
          debugPrint(
              '[DODO][Checkout] Location check warning (non-fatal): $e');
        }
      }
    }

    // ── Minimum order amount enforcement ─────────────────────────────────────────
    // Backend is authoritative: validates per-service override ?? global minimum.
    final catalogServiceIds = items
        .where((i) => !i.isAmc && !i.isCustomService)
        .map((i) => i.serviceId)
        .toSet()
        .toList();
    if (catalogServiceIds.isNotEmpty) {
      final result = await _client.rpc('validate_cart_minimum_order', params: {
        'p_service_ids': catalogServiceIds,
        'p_subtotal': subtotal,
      });
      if (result is Map && result['passed'] == false) {
        throw Exception(
          result['message'] as String? ??
              'Minimum order amount not met. Please add more services to continue.',
        );
      }
    }

    // ── AMC contract: reuse existing active contract or create a new one ────
    // Reusing ensures every visit belongs to the same contract lifecycle.
    final amcItem = items.cast<CartItem?>().firstWhere(
          (i) => i!.isAmc,
          orElse: () => null,
        );

    // AMC bookings must be paid online; COD is not permitted.
    if (amcItem != null && (paymentMethod == 'cash' || paymentMethod == 'cod')) {
      throw Exception(
        'Cash on Delivery is not available for AMC bookings. Please select online payment.',
      );
    }

    String? amcContractId;
    int amcVisitNumber = 1;
    if (amcItem != null) {
      final planId = amcItem.amcPlanId;
      // Renewals always create a new contract — never reuse the previous one.
      if (!amcItem.amcIsRenewal && planId != null && planId.isNotEmpty) {
        final existing = await _client
            .from('amc_contracts')
            .select('id, visits_completed, num_visits, status, expires_at')
            .eq('customer_id', customerId)
            .eq('service_id', amcItem.serviceId)
            .eq('amc_plan_id', planId)
            .eq('status', 'active')
            .limit(1);
        final list = existing as List;
        if (list.isNotEmpty) {
          final row = list.first as Map<String, dynamic>;
          final completed = (row['visits_completed'] as num?)?.toInt() ?? 0;
          final total = (row['num_visits'] as num?)?.toInt() ?? 0;
          final expiresAtStr = row['expires_at'] as String?;
          final expiresAt = expiresAtStr != null ? DateTime.tryParse(expiresAtStr) : null;
          final isExpired = expiresAt != null && expiresAt.isBefore(DateTime.now().toUtc());
          if (!isExpired && (total == 0 || completed < total)) {
            amcContractId = row['id'] as String;
            amcVisitNumber = await resolveNextAmcVisitNumber(_client, amcContractId);
            debugPrint('[AMC] Reusing contract id=$amcContractId  visits=$completed/$total → booking visit #$amcVisitNumber');
          }
        }
      }

      if (amcContractId == null) {
        debugPrint('[AMC][Insert] planId=${amcItem.amcPlanId}  planName=${amcItem.amcPlanName}  packageDuration=${amcItem.amcPackageDuration}  serviceInterval=${amcItem.amcServiceInterval}');
        debugPrint('[AMC][Insert] numVisits=${amcItem.amcNumVisits}  pricePerVisit=${amcItem.amcPricePerVisit}  originalTotal=${amcItem.amcOriginalTotal}  discountType=${amcItem.amcDiscountType}  discountValue=${amcItem.amcDiscountValue}  discountAmount=${amcItem.amcDiscountAmount}  finalPrice=${amcItem.amcFinalPrice}');
        final qty = amcItem.amcQuantity;
        final contractRow = await _client.from('amc_contracts').insert({
          'customer_id': customerId,
          'service_id': amcItem.serviceId,
          'service_name': amcItem.serviceName,
          'plan_name': amcItem.amcPlanName ?? amcItem.serviceName,
          'recurrence_interval': amcItem.amcRecurrenceInterval ?? '',
          'price_per_visit': amcItem.amcPricePerVisit ?? amcItem.unitPrice,
          'status': 'active',
          'total_visits': amcItem.amcNumVisits ?? 0,
          'quantity': qty,
          'is_renewal': amcItem.amcIsRenewal,
          if (amcItem.amcPreviousContractId != null)
            'previous_contract_id': amcItem.amcPreviousContractId,
          if (planId != null && planId.isNotEmpty) 'amc_plan_id': planId,
          if (amcItem.amcPackageDuration != null)
            'package_duration': amcItem.amcPackageDuration,
          if (amcItem.amcPackageDurationValue != null)
            'package_duration_value': amcItem.amcPackageDurationValue,
          if (amcItem.amcServiceInterval != null)
            'service_interval': amcItem.amcServiceInterval,
          if (amcItem.amcServiceIntervalValue != null)
            'service_interval_value': amcItem.amcServiceIntervalValue,
          if (amcItem.amcNumVisits != null) 'num_visits': amcItem.amcNumVisits,
          if (amcItem.amcOriginalTotal != null)
            'original_total': (amcItem.amcOriginalTotal ?? 0) * qty,
          'discount_type': amcItem.amcDiscountType,
          'discount_value': amcItem.amcDiscountValue ?? 0,
          if (amcItem.amcDiscountAmount != null)
            'discount_amount': (amcItem.amcDiscountAmount ?? 0) * qty,
          if (amcItem.amcFinalPrice != null)
            'final_price': (amcItem.amcFinalPrice ?? 0) * qty,
        }).select('id').single();
        amcContractId = contractRow['id'] as String;
        debugPrint('[DODO][Checkout][AMC] Created contract id=$amcContractId');

        // For online payments renewal notifications are deferred to after
        // payment verification; finalizeOnlineBookingAfterPayment() sends them.
        if (amcItem.amcIsRenewal && paymentMethod != 'online') {
          final planLabel = amcItem.amcPlanName ?? amcItem.serviceName;
          try {
            await _client.from('notifications').insert({
              'user_type': 'admin',
              'user_id': null,
              'title': 'AMC Membership Renewed',
              'message': 'A customer has renewed their "$planLabel" AMC membership.',
              'notification_type': 'amc_renewed',
              'is_read': false,
              'entity_type': 'amc_contract',
              'entity_id': amcContractId,
            });
          } catch (e) {
            debugPrint('[AMC][Renewal] Warning: admin renewal notification failed (non-fatal): $e');
          }
          try {
            await _client.from('notifications').insert({
              'user_type': 'customer',
              'user_id': customerId,
              'title': 'AMC Membership Renewed',
              'message': 'Your "$planLabel" AMC membership has been renewed successfully.',
              'notification_type': 'amc_renewed',
              'is_read': false,
              'entity_type': 'amc_contract',
              'entity_id': amcContractId,
            });
          } catch (e) {
            debugPrint('[AMC][Renewal] Warning: customer renewal notification failed (non-fatal): $e');
          }
        }
      }
    }

    // ── INSERT bookings row (or UPDATE existing pending AMC visit) ───────────
    // When a preferred vendor is selected, immediately assign the booking as
    // the admin "Confirm Assignment" flow would: status=assigned,
    // assignment_type=External Vendor, vendor_id=preferred vendor.
    // No admin intervention required — booking goes straight to Vendor App.
    //
    // Option B AMC lifecycle: if the DB trigger created an unscheduled pending
    // placeholder for the next visit, UPDATE that row instead of INSERTing.
    final primaryItem = items.isNotEmpty ? items.first : null;
    // Custom service items must be assigned directly to their owning vendor.
    final customServiceVendorId =
        items.cast<CartItem?>().firstWhere((i) => i!.isCustomService, orElse: () => null)?.vendorId;
    final effectiveVendorId = customServiceVendorId ?? preferredVendorId;
    final hasPv = effectiveVendorId != null;

    String? pendingVisitId;
    if (amcContractId != null) {
      final bookable = await _client.rpc(
        'amc_contract_is_bookable',
        params: {'p_contract_id': amcContractId},
      );
      if (bookable != true) {
        throw Exception('AMC contract has expired or is no longer active. Please renew your membership.');
      }
      pendingVisitId = await findUnscheduledAmcVisit(_client, amcContractId);
      if (pendingVisitId != null) {
        debugPrint('[DODO][Checkout][AMC] Found unscheduled visit id=$pendingVisitId — scheduling instead of INSERT');
      }
    }

    // Determine booking source for catalog vendor items (VSR with vcsPricingType set).
    final isCatalogVendorBooking =
        customServiceVendorId != null &&
        items.any((i) => i.isCustomService && i.vcsPricingType != null);

    // Pre-flight validation for catalog vendor bookings: check vendor is active,
    // COD-eligible (if applicable), and subscription-permitted before inserting.
    if (isCatalogVendorBooking) {
      final validation = await _client.rpc(
        'validate_catalog_vendor_for_booking',
        params: {
          'p_vendor_id': customServiceVendorId,
          'p_payment_method': paymentMethod,
        },
      );
      final valid = (validation as Map<String, dynamic>)['valid'] as bool? ?? false;
      if (!valid) {
        final message = (validation)['message'] as String? ??
            'This service provider is currently unavailable. Please try another provider.';
        throw Exception(message);
      }
    }

    final Map<String, dynamic> bookingData;
    if (pendingVisitId != null) {
      await _client.from('bookings').update({
        'service_date': serviceDate,
        'scheduled_time': slot.label,
        'address': address.fullAddress,
        'notes': slot.label,
        'latitude': ?address.latitude,
        'longitude': ?address.longitude,
        'subtotal': subtotal,
        'tax_amount': tax,
        'discount_amount': discountAmount,
        'total_amount': totalAmount,
        'payment_method': paymentMethod,
        'payment_status': paymentStatus,
        'status': (hasPv && paymentMethod != 'online') ? 'assigned' : 'pending',
        if (hasPv && paymentMethod != 'online') 'assignment_type': 'External Vendor',
        'preferred_vendor_id': ?preferredVendorId,
        'vendor_id': ?effectiveVendorId,
        if (pvFee > 0) 'preferred_vendor_fee_amount': pvFee,
        if (serviceCharge > 0) 'service_charge_amount': serviceCharge,
        if (isCatalogVendorBooking) 'booking_source': 'catalog_vendor',
        if (bookedForName?.isNotEmpty ?? false) 'booked_for_name': bookedForName,
        if (bookedForPhone?.isNotEmpty ?? false) 'booked_for_phone': bookedForPhone,
      }).eq('id', pendingVisitId);
      bookingData = Map<String, dynamic>.from(
        await _client.from('bookings').select().eq('id', pendingVisitId).single(),
      );
      debugPrint('[DODO][Checkout][AMC] Scheduled existing pending visit id=$pendingVisitId');
    } else {
      final payload = {
        'customer_id': customerId,
        'service_date': serviceDate,
        'status': (hasPv && paymentMethod != 'online') ? 'assigned' : 'pending',
        if (hasPv && paymentMethod != 'online') 'assignment_type': 'External Vendor',
        'subtotal': subtotal,
        'tax_amount': tax,
        'discount_amount': discountAmount,
        'total_amount': totalAmount,
        'address': address.fullAddress,
        'notes': slot.label,
        'latitude': ?address.latitude,
        'longitude': ?address.longitude,
        'scheduled_time': slot.label,
        // Only set service_id for DODO catalog items (custom service items have no catalog_nodes entry).
        if (primaryItem != null && !primaryItem.isCustomService)
          'service_id': primaryItem.serviceId,
        'payment_method': paymentMethod,
        'payment_status': paymentStatus,
        if (surge > 0 && surgeName != null) 'surge_fee_name': surgeName,
        if (surge > 0 && surgeType != null) 'surge_fee_type': surgeType,
        if (surge > 0 && surgeValue != null) 'surge_fee_value': surgeValue,
        if (serviceCharge > 0) 'service_charge_amount': serviceCharge,
        if (surge > 0) 'surge_fee_amount': surge,
        'preferred_vendor_id': ?preferredVendorId,
        // Set vendor_id so booking skips admin assignment queue (preferred vendor or custom service vendor).
        'vendor_id': ?effectiveVendorId,
        if (pvFee > 0) 'preferred_vendor_fee_amount': pvFee,
        if (isCatalogVendorBooking) 'booking_source': 'catalog_vendor',
        if (amcItem != null) ...{
          'is_amc': true,
          'amc_plan_name': amcItem.amcPlanName ?? amcItem.serviceName,
          'amc_recurrence_interval': amcItem.amcRecurrenceInterval ?? '',
          'amc_contract_id': ?amcContractId,
          'amc_visit_number': amcVisitNumber,
        },
        if (bookedForName?.isNotEmpty ?? false) 'booked_for_name': bookedForName,
        if (bookedForPhone?.isNotEmpty ?? false) 'booked_for_phone': bookedForPhone,
      };
      debugPrint('[DODO][PV Assignment] INSERT preferred_vendor_id = $preferredVendorId');
      debugPrint('[DODO][PV Assignment] INSERT vendor_id = $preferredVendorId');
      debugPrint('BOOKING LAT=${address.latitude}');
      debugPrint('BOOKING LNG=${address.longitude}');
      debugPrint('BOOKING PAYLOAD=$payload');
      bookingData = Map<String, dynamic>.from(
        await _client.from('bookings').insert(payload).select().single(),
      );
      debugPrint('[DODO][Checkout] Booking created: id=${bookingData['id']}');
    }

    final bookingId = bookingData['id'] as String;

    // ── INSERT booking_items (one row per cart item) ──────────────────────────
    // DODO items: service_id = catalog_nodes.id
    // Custom service items: custom_service_id = vendor_service_requests.id, service_id null
    final rows = items
        .map((item) => {
              'booking_id': bookingId,
              if (item.isCustomService)
                'custom_service_id': item.customServiceId
              else
                'service_id': item.serviceId,
              'service_name': item.serviceName,
              'quantity': item.quantity,
              'unit_price': item.unitPrice,
              'total_price': item.totalPrice,
              if (!item.isCustomService && item.parentNodeId != null)
                'catalog_parent_node_id': item.parentNodeId,
              if (item.selectedAttributeLabel != null)
                'attribute_label': item.selectedAttributeLabel,
              if (item.isCustomService && item.vcsPricingType != null)
                'vendor_pricing_snapshot': {
                  'vendor_id': item.vendorId,
                  'pricing_type': item.vcsPricingType,
                  if (item.vcsPricePerMinute != null)
                    'price_per_minute': item.vcsPricePerMinute,
                  if (item.vcsDurationMinutes != null)
                    'duration_minutes': item.vcsDurationMinutes,
                  'service_price': item.unitPrice,
                },
            })
        .toList();
    if (rows.isNotEmpty) {
      try {
        await _client.from('booking_items').insert(rows);
        debugPrint('[DODO][Checkout] ${rows.length} booking_item(s) inserted');
      } catch (e) {
        debugPrint('[DODO][Checkout] Warning: booking_items insert failed: $e');
      }
    }

    // ── Increment coupon used_count ───────────────────────────────────────────
    if (couponId != null) {
      try {
        await _couponService.incrementUsedCount(couponId);
      } catch (e) {
        debugPrint('[DODO][Checkout] Warning: coupon used_count increment failed (non-fatal): $e');
      }
    }

    // ── Admin notification ────────────────────────────────────────────────────
    // The DB trigger fn_notify_admin_new_booking fires on INSERT with status='pending'
    // for non-online payments. For online payments the trigger is intentionally
    // skipped at INSERT time; trg_notify_admin_online_payment_confirmed fires instead
    // when payment_status is updated to 'success' by verify-razorpay-payment.
    //
    // For non-pending bookings (e.g. preferred-vendor bookings inserted as 'assigned')
    // using non-online payment, the trigger does not fire — send it from Dart.
    // Online preferred-vendor bookings are also deferred to post-payment.
    if (bookingData['status'] != 'pending' && paymentMethod != 'online') {
      try {
        await _client.from('notifications').insert({
          'user_type': 'admin',
          'user_id': null,
          'title': 'New Booking Received',
          'message': 'A new booking has been created.',
          'notification_type': 'booking_created',
          'is_read': false,
          'entity_type': 'booking',
          'entity_id': bookingId,
        });
      } catch (e) {
        debugPrint('[DODO][Checkout] Warning: admin notification failed (non-fatal): $e');
      }
    }

    // ── Customer notification (non-online payments) ───────────────────────────
    // Online payments are confirmed later, after Razorpay verifyPayment succeeds.
    // That path calls sendBookingConfirmedNotification() from checkout_screen.dart.
    if (paymentMethod != 'online') {
      try {
        await _client.from('notifications').insert({
          'user_type': 'customer',
          'user_id': customerId,
          'title': 'Booking Confirmed',
          'message': 'Your booking has been placed successfully.',
          'notification_type': 'booking_created',
          'is_read': false,
          'entity_type': 'booking',
          'entity_id': bookingId,
        });
      } catch (e) {
        debugPrint('[DODO][Checkout] Warning: customer booking_confirmed notification failed (non-fatal): $e');
      }
    }

    // ── Preferred Vendor assignment notifications ──────────────────────────────
    // The booking is INSERTed with vendor_id already set, so the DB trigger
    // (trg_notify_customer_vendor_assigned) does not fire — it only fires on
    // UPDATE OF vendor_id. Send the same two notifications Admin sends on
    // "Confirm Assignment" → External Vendor.
    // For online payments these are deferred to finalizeOnlineBookingAfterPayment().
    if (hasPv && paymentMethod != 'online') {
      final bookingNumber =
          bookingData['booking_number']?.toString() ?? bookingId;
      try {
        await _client.from('notifications').insert({
          'user_type': 'vendor',
          'user_id': effectiveVendorId,
          'title': 'New Booking Assigned',
          'message': 'You have been assigned booking #$bookingNumber.',
          'notification_type': 'vendor_assigned',
          'is_read': false,
          'entity_type': 'booking',
          'entity_id': bookingId,
        });
        debugPrint('[DODO][PV Assignment] Vendor notification sent → vendor=$effectiveVendorId booking=$bookingNumber');
      } catch (e) {
        debugPrint('[DODO][PV Assignment] Warning: vendor notification failed (non-fatal): $e');
      }
      try {
        await _client.from('notifications').insert({
          'user_type': 'customer',
          'user_id': customerId,
          'title': 'Provider Assigned',
          'message': 'A service provider has been assigned to your booking.',
          'notification_type': 'vendor_assigned',
          'is_read': false,
          'entity_type': 'booking',
          'entity_id': bookingId,
        });
        debugPrint('[DODO][PV Assignment] Customer vendor_assigned notification sent → customer=$customerId');
      } catch (e) {
        debugPrint('[DODO][PV Assignment] Warning: customer vendor_assigned notification failed (non-fatal): $e');
      }
    }

    debugPrint('[DODO][Checkout] Flow complete — bookingId=$bookingId');

    final firstName = items.first.serviceName;
    final serviceName =
        items.length == 1 ? firstName : '$firstName + ${items.length - 1} more';

    return BookingModel(
      id: bookingId,
      bookingNumber: bookingData['booking_number']?.toString(),
      serviceId: items.first.serviceId,
      serviceName: serviceName,
      addressId: address.id,
      addressLabel: address.fullAddress,
      scheduledDate: date,
      timeSlot: slot.label,
      baseAmount: subtotal,
      taxAmount: tax,
      totalAmount: totalAmount,
      status: (bookingData['status'] as String?) ?? 'pending',
      createdAt: bookingData['created_at'] != null
          ? DateTime.parse(bookingData['created_at'] as String)
          : DateTime.now(),
      isAmc: amcItem != null,
      amcPlanName: amcItem?.amcPlanName,
      amcRecurrenceInterval: amcItem?.amcRecurrenceInterval,
    );
  }

  // ── VCS serving-area validation ───────────────────────────────────────────────

  /// Validates every VCS vendor in [items] against their configured serving areas.
  /// Throws a descriptive [Exception] if any vendor doesn't serve [address].
  /// No-op when no VCS items or vendor has no area assignments (serves everywhere).
  Future<void> validateVcsServingAreas({
    required List<CartItem> items,
    required AddressModel address,
  }) async {
    final vcsItems =
        items.where((i) => i.isCustomService && i.vendorId != null).toList();
    if (vcsItems.isEmpty) return;

    final checked = <String>{};
    for (final item in vcsItems) {
      final vid = item.vendorId!;
      if (checked.contains(vid)) continue;
      checked.add(vid);

      final assignments = await _client
          .from('vendor_serving_area_assignments')
          .select('serving_area_id')
          .eq('vendor_id', vid);
      final areaIds = (assignments as List)
          .map((r) =>
              (r as Map<String, dynamic>)['serving_area_id'] as String?)
          .whereType<String>()
          .toList();

      if (areaIds.isEmpty) continue;

      final areaRows = await _client
          .from('service_availability_areas')
          .select('latitude, longitude, radius_km')
          .inFilter('id', areaIds)
          .eq('is_active', true);
      final areas = (areaRows as List).cast<Map<String, dynamic>>();

      if (areas.isEmpty) continue;

      final name = item.vendorName ?? 'This vendor';

      if (address.latitude == null || address.longitude == null) {
        throw Exception(
          '"$name" has area restrictions. '
          'Please select an address saved via the map pin to continue.',
        );
      }

      final inArea = areas.any((a) {
        final aLat = (a['latitude'] as num?)?.toDouble();
        final aLng = (a['longitude'] as num?)?.toDouble();
        final rKm = (a['radius_km'] as num?)?.toDouble();
        if (aLat == null || aLng == null || rKm == null) return false;
        return _haversineKm(
                address.latitude!, address.longitude!, aLat, aLng) <=
            rKm;
      });

      if (!inArea) {
        throw Exception(
          '"$name" does not service your selected area. '
          'Please choose a different address or vendor.',
        );
      }
    }
  }

  // ── AMC contract utilities ────────────────────────────────────────────────────

  /// Returns the active AMC contract row for [serviceId] + [planId] when one
  /// exists and still has visits remaining. Returns null otherwise.
  /// Used by the checkout screen to enforce the one-active-AMC rule.
  Future<Map<String, dynamic>?> findActiveAmcContract({
    required String serviceId,
    required String? planId,
  }) async {
    if (planId == null || planId.isEmpty) return null;
    final customerId = await _getCustomerId();
    final rows = await _client
        .from('amc_contracts')
        .select('id, service_name, plan_name, visits_completed, num_visits, total_visits')
        .eq('customer_id', customerId)
        .eq('service_id', serviceId)
        .eq('amc_plan_id', planId)
        .eq('status', 'active')
        .limit(1);
    final list = rows as List;
    if (list.isEmpty) return null;
    final row = Map<String, dynamic>.from(list.first as Map);
    final completed = (row['visits_completed'] as num?)?.toInt() ?? 0;
    final total = (row['num_visits'] as num?)?.toInt() ??
        (row['total_visits'] as num?)?.toInt() ?? 0;
    if (total > 0 && completed >= total) return null;
    return row;
  }

  /// Submits a full-membership cancellation request for admin approval.
  /// Sets contract status to 'cancellation_requested' so admin can approve or
  /// reject. No visits are cancelled until the admin approves.
  Future<void> requestMembershipCancellation(
    String contractId, {
    required String reason,
    String? remarks,
  }) async {
    final trimmedRemarks = remarks?.trim();
    final customerId = await _getCustomerId();
    await _client.from('amc_contracts').update({
      'status': 'cancellation_requested',
      'cancellation_reason': reason,
      if (trimmedRemarks != null && trimmedRemarks.isNotEmpty)
        'cancellation_remarks': trimmedRemarks,
      'cancellation_requested_at':
          DateTime.now().toUtc().toIso8601String(),
    }).eq('id', contractId);
    await _client.from('amc_cancellation_requests').insert({
      'contract_id': contractId,
      'customer_id': customerId,
      'reason': reason,
      if (trimmedRemarks != null && trimmedRemarks.isNotEmpty)
        'remarks': trimmedRemarks,
      'status': 'pending',
      'type': 'membership',
    });
  }

  /// Submits a single-visit cancellation request for admin approval.
  /// The AMC contract remains active. Only [bookingId] is cancelled upon approval.
  Future<void> requestVisitCancellation(
    String contractId,
    String bookingId,
  ) async {
    final customerId = await _getCustomerId();
    await _client.from('amc_cancellation_requests').insert({
      'contract_id': contractId,
      'customer_id': customerId,
      'status': 'pending',
      'type': 'visit',
      'booking_id': bookingId,
    });
  }

  /// Cancels [contractId] and any pending unscheduled visit placeholder
  /// (status = 'pending', service_date IS NULL) that the DB trigger created.
  /// Completed visits are not affected.
  Future<void> cancelAmcContract(String contractId) async {
    await _client
        .from('amc_contracts')
        .update({'status': 'cancelled'})
        .eq('id', contractId);
    await _client
        .from('bookings')
        .update({'status': 'cancelled'})
        .eq('amc_contract_id', contractId)
        .eq('status', 'pending')
        .filter('service_date', 'is', null);
    // Also cancel any pending scheduling requests for this contract.
    await _client
        .from('amc_scheduling_requests')
        .update({'status': 'cancelled'})
        .eq('amc_contract_id', contractId)
        .eq('status', 'pending');
  }

  /// Submits a scheduling request for the customer's next AMC visit.
  /// Returns `'requested'` on success or `'already_requested'` if a pending
  /// request already exists. Does NOT touch bookings or assign a vendor.
  Future<String> requestNextVisit(
    String contractId, {
    DateTime? preferredDate,
    String? notes,
  }) async {
    final existing = await _client
        .from('amc_scheduling_requests')
        .select('id')
        .eq('amc_contract_id', contractId)
        .eq('status', 'pending')
        .limit(1);
    if ((existing as List).isNotEmpty) return 'already_requested';

    final customerId = await _getCustomerId();

    await _client.from('amc_scheduling_requests').insert({
      'amc_contract_id': contractId,
      'customer_id': customerId,
      'status': 'pending',
      if (preferredDate != null)
        'preferred_date': preferredDate.toIso8601String().substring(0, 10),
      if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
    });
    return 'requested';
  }

  /// Returns the ID of the active scheduling request for [contractId], or null.
  Future<String?> getActivePendingRequest(String contractId) async {
    final rows = await _client
        .from('amc_scheduling_requests')
        .select('id')
        .eq('amc_contract_id', contractId)
        .eq('status', 'pending')
        .limit(1);
    final list = rows as List;
    if (list.isEmpty) return null;
    return list.first['id'] as String?;
  }

  /// Cancels a pending scheduling request initiated by the customer.
  /// Sets status to 'cancelled_by_customer' — distinct from system cancels so
  /// the admin notification trigger only fires for explicit customer actions.
  /// The .eq('status', 'pending') guard prevents double-cancels if the admin
  /// has already approved or rejected the request.
  Future<void> cancelPendingRequest(String requestId) async {
    await _client
        .from('amc_scheduling_requests')
        .update({'status': 'cancelled_by_customer'})
        .eq('id', requestId)
        .eq('status', 'pending');
  }

  /// Sends the "Booking Confirmed" customer notification for online-payment
  /// bookings, called fire-and-forget from checkout_screen.dart after
  /// Razorpay verifyPayment succeeds.
  Future<void> sendBookingConfirmedNotification(String bookingId) async {
    try {
      final row = await _client
          .from('bookings')
          .select('customer_id')
          .eq('id', bookingId)
          .single();
      final customerId = row['customer_id'] as String;
      await _client.from('notifications').insert({
        'user_type': 'customer',
        'user_id': customerId,
        'title': 'Booking Confirmed',
        'message': 'Your booking has been placed successfully.',
        'notification_type': 'booking_created',
        'is_read': false,
        'entity_type': 'booking',
        'entity_id': bookingId,
      });
    } catch (e) {
      debugPrint('[DODO][Checkout] Warning: customer online booking_confirmed notification failed (non-fatal): $e');
    }
  }

  /// Called after Razorpay verifyPayment succeeds for online bookings.
  /// Promotes PV/VCS bookings to status='assigned' and sends the deferred
  /// vendor + customer PV notifications and AMC renewal notifications.
  Future<void> finalizeOnlineBookingAfterPayment(String bookingId) async {
    try {
      final row = await _client
          .from('bookings')
          .select('id, booking_number, customer_id, vendor_id, is_amc, amc_contract_id')
          .eq('id', bookingId)
          .single();

      final vendorId = row['vendor_id'] as String?;
      final customerId = row['customer_id'] as String;
      final isAmc = row['is_amc'] as bool? ?? false;
      final amcContractId = row['amc_contract_id'] as String?;
      final bookingNumber = row['booking_number']?.toString() ?? bookingId;

      if (vendorId != null) {
        try {
          await _client.from('bookings').update({
            'status': 'assigned',
            'assignment_type': 'External Vendor',
          }).eq('id', bookingId);
        } catch (e) {
          debugPrint('[DODO][Checkout] Warning: status promotion to assigned failed: $e');
        }
        try {
          await _client.from('notifications').insert({
            'user_type': 'vendor',
            'user_id': vendorId,
            'title': 'New Booking Assigned',
            'message': 'You have been assigned booking #$bookingNumber.',
            'notification_type': 'vendor_assigned',
            'is_read': false,
            'entity_type': 'booking',
            'entity_id': bookingId,
          });
        } catch (e) {
          debugPrint('[DODO][PV Assignment] Warning: vendor notification failed: $e');
        }
        try {
          await _client.from('notifications').insert({
            'user_type': 'customer',
            'user_id': customerId,
            'title': 'Provider Assigned',
            'message': 'A service provider has been assigned to your booking.',
            'notification_type': 'vendor_assigned',
            'is_read': false,
            'entity_type': 'booking',
            'entity_id': bookingId,
          });
        } catch (e) {
          debugPrint('[DODO][PV Assignment] Warning: customer vendor_assigned notification failed: $e');
        }
      }

      if (isAmc && amcContractId != null) {
        try {
          final contractRow = await _client
              .from('amc_contracts')
              .select('is_renewal, plan_name')
              .eq('id', amcContractId)
              .maybeSingle();
          if (contractRow != null && (contractRow['is_renewal'] as bool? ?? false)) {
            final planLabel = contractRow['plan_name'] as String? ?? 'AMC';
            try {
              await _client.from('notifications').insert({
                'user_type': 'admin',
                'user_id': null,
                'title': 'AMC Membership Renewed',
                'message': 'A customer has renewed their "$planLabel" AMC membership.',
                'notification_type': 'amc_renewed',
                'is_read': false,
                'entity_type': 'amc_contract',
                'entity_id': amcContractId,
              });
            } catch (e) {
              debugPrint('[AMC][Renewal] Warning: admin renewal notification failed: $e');
            }
            try {
              await _client.from('notifications').insert({
                'user_type': 'customer',
                'user_id': customerId,
                'title': 'AMC Membership Renewed',
                'message': 'Your "$planLabel" AMC membership has been renewed successfully.',
                'notification_type': 'amc_renewed',
                'is_read': false,
                'entity_type': 'amc_contract',
                'entity_id': amcContractId,
              });
            } catch (e) {
              debugPrint('[AMC][Renewal] Warning: customer renewal notification failed: $e');
            }
          }
        } catch (e) {
          debugPrint('[AMC][Renewal] Warning: AMC renewal finalization failed: $e');
        }
      }
    } catch (e) {
      debugPrint('[DODO][Checkout] Warning: finalizeOnlineBookingAfterPayment failed: $e');
    }
  }

  /// Cancels the AMC contract linked to [bookingId] when an online payment
  /// fails or is dismissed. Only cancels if the booking has an amc_contract_id.
  Future<void> cancelAmcContractForBooking(String bookingId) async {
    try {
      final row = await _client
          .from('bookings')
          .select('amc_contract_id')
          .eq('id', bookingId)
          .maybeSingle();
      final contractId = row?['amc_contract_id'] as String?;
      if (contractId != null) {
        await cancelAmcContract(contractId);
        debugPrint('[AMC] Cancelled contract $contractId for failed booking $bookingId');
      }
    } catch (e) {
      debugPrint('[AMC] Warning: cancelAmcContractForBooking failed (non-fatal): $e');
    }
  }
}
