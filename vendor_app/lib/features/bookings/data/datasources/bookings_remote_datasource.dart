import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class BookingsRemoteDatasource {
  const BookingsRemoteDatasource(this._client);
  final SupabaseClient _client;

  static const _select = '''
    id, booking_number, customer_id, vendor_id, dodo_team_id,
    assignment_type, service_date, scheduled_time, booking_source, service_started_at,
    status, subtotal, discount_amount, total_amount, service_charge_amount,
    address, notes, created_at, rejection_reason, rejected_at,
    completion_otp, otp_verified_at, payment_method,
    cod_cash_collected, cod_not_collected_reason, cod_confirmed_at,
    is_amc, amc_plan_name, amc_recurrence_interval, amc_contract_id,
    dispatch_status, current_dispatch_tier_priority, dispatch_started_at, last_dispatch_attempt_at,
    booked_for_name, booked_for_phone,
    customers(full_name, phone),
    booking_items(
      service_id,
      service_name,
      attribute_label,
      quantity,
      unit_price,
      total_price,
      catalog_nodes!booking_items_service_id_catalog_fkey(id, name)
    ),
    instahelp_bookings(duration_minutes)
  ''';

  Future<List<Map<String, dynamic>>> fetchVendorBookings(
    String vendorId,
  ) async {
    int timeout = 60;
    try {
      final settings = await _client
          .from('dispatch_settings')
          .select('tier_timeout_seconds')
          .limit(1)
          .maybeSingle();
      if (settings != null && settings['tier_timeout_seconds'] != null) {
        timeout = settings['tier_timeout_seconds'] as int;
      }
    } catch (_) {}

    final data = await _client
        .from('bookings')
        .select(_select)
        .eq('vendor_id', vendorId)
        .neq('status', 'warranty_pending_approval')
        .order('created_at', ascending: false);

    final list = List<Map<String, dynamic>>.from(data as List);
    for (final row in list) {
      row['tier_timeout_seconds'] = timeout;
    }
    return list;
  }

  Future<List<Map<String, dynamic>>> fetchDodoTeamBookings(
    String dodoTeamId,
  ) async {
    // Exclude assigned_to_dodo_team: DODO Team only sees bookings once
    // the admin has started the service (in_progress and beyond).
    final data = await _client
        .from('bookings')
        .select(_select)
        .eq('dodo_team_id', dodoTeamId)
        .neq('status', 'assigned_to_dodo_team')
        .order('created_at', ascending: false);
    return List<Map<String, dynamic>>.from(data as List);
  }

  Future<Map<String, dynamic>?> fetchBookingById(String bookingId) async {
    debugPrint('[NOTIF][Vendor] fetchBookingById — id=$bookingId');
    final result = await _client
        .from('bookings')
        .select(_select)
        .eq('id', bookingId)
        .maybeSingle();
    debugPrint('[NOTIF][Vendor] Supabase result — ${result == null ? "null (no row)" : "found id=${result['id']}"}');
    return result;
  }

  Future<void> updateBookingStatus(
    String bookingId,
    String newStatus,
  ) async {
    final payload = <String, dynamic>{'status': newStatus};
    if (newStatus.toLowerCase() == 'accepted') {
      payload['dispatch_status'] = 'accepted';
    }
    if (newStatus.toLowerCase() == 'in_progress') {
      payload['service_started_at'] = DateTime.now().toUtc().toIso8601String();
    }

    await _client
        .from('bookings')
        .update(payload)
        .eq('id', bookingId);

    if (newStatus.toLowerCase() == 'completed') {
      try {
        final nowIso = DateTime.now().toIso8601String();
        await _client
            .from('service_warranties')
            .update({
              'status': 'Resolved',
              'updated_at': nowIso,
            })
            .eq('rework_booking_id', bookingId);
        debugPrint('[DODO][VendorDS] Linked service_warranties status synced to Resolved for rework_booking_id="$bookingId"');
      } catch (e) {
        debugPrint('[DODO][VendorDS] Warning: service_warranties status sync failed: $e');
      }
    }
  }

  Future<Map<String, dynamic>> dispatchBookingNextTier(String bookingId) async {
    final response = await _client.rpc('dispatch_booking_next_tier', params: {
      'p_booking_id': bookingId,
    });
    return (response as Map<String, dynamic>?) ?? {};
  }

  // vendor_id is intentionally NOT set to null — the vendor retains ownership
  // so the booking remains visible in their Rejected tab and admin can reassign.
  Future<void> rejectBooking({
    required String bookingId,
    required String rejectionReason,
  }) async {
    await _client.from('bookings').update({
      'status': 'rejected',
      'rejection_reason': rejectionReason,
      'rejected_at': DateTime.now().toIso8601String(),
    }).eq('id', bookingId);
  }

  Future<void> initiateCompletion(String bookingId) async {
    // Preserve an OTP already set at booking creation; only generate as fallback
    // for bookings created before the OTP-at-creation change was deployed.
    final row = await _client
        .from('bookings')
        .select('completion_otp')
        .eq('id', bookingId)
        .single();
    final existingOtp = row['completion_otp'] as String?;

    final payload = <String, dynamic>{'status': 'awaiting_verification'};
    if (existingOtp == null || existingOtp.isEmpty) {
      payload['completion_otp'] =
          (100000 + Random().nextInt(900000)).toString();
    }

    await _client.from('bookings').update(payload).eq('id', bookingId);
  }

  // Verifies the completion OTP.
  // Non-COD: sets status=completed + otp_verified_at on match.
  // COD:     sets otp_verified_at only — status changes after the cash
  //          confirmation dialog via completeCodBookingAfterOtp().
  Future<bool> verifyCompletionOtp(String bookingId, String otp) async {
    debugPrint('[OTP][DS] ══════════ verifyCompletionOtp() START ══════════');
    debugPrint('[OTP][DS] bookingId : $bookingId');
    debugPrint('[OTP][DS] otp passed: "$otp"  len=${otp.length}  codeUnits=${otp.codeUnits}');

    // ── Step 1: Fetch stored OTP, current status, and payment method ──────────
    debugPrint('[OTP][DS] Step 1 → SELECT completion_otp, status, payment_method FROM bookings WHERE id=?');
    final row = await _client
        .from('bookings')
        .select('completion_otp, status, payment_method')
        .eq('id', bookingId)
        .single();

    final stored = row['completion_otp'] as String?;
    final currentStatus = row['status'] as String?;
    final paymentMethod = (row['payment_method'] as String? ?? '').toLowerCase();
    final isCod = paymentMethod == 'cash' || paymentMethod == 'cod';
    debugPrint('[OTP][DS] Step 1 result: completion_otp="$stored"  status="$currentStatus"  isCod=$isCod');
    if (stored != null) {
      debugPrint('[OTP][DS]   stored codeUnits: ${stored.codeUnits}');
      debugPrint('[OTP][DS]   stored.trim()   : "${stored.trim()}"');
    } else {
      debugPrint('[OTP][DS]   ⚠️  completion_otp is NULL in DB — initiation may have failed');
    }

    // ── Step 2: Compare OTPs ──────────────────────────────────────────────────
    final storedTrimmed = stored?.trim() ?? '';
    final enteredTrimmed = otp.trim();
    final match = storedTrimmed == enteredTrimmed;
    debugPrint('[OTP][DS] Step 2 → compare:');
    debugPrint('[OTP][DS]   stored (trimmed) : "$storedTrimmed"');
    debugPrint('[OTP][DS]   entered (trimmed): "$enteredTrimmed"');
    debugPrint('[OTP][DS]   match            : $match');

    if (stored == null || !match) {
      debugPrint('[OTP][DS] Step 2 → MISMATCH or null — returning false');
      return false;
    }
    debugPrint('[OTP][DS] Step 2 → MATCH ✓');

    // ── Step 3: UPDATE + select to detect RLS-silenced 0-row updates ─────────
    // Without .select(), a blocked UPDATE returns HTTP 200 with [] — no error.
    // Adding .select() lets us check whether a row was actually modified.
    //
    // COD bookings: only stamp otp_verified_at. The status transition to
    // 'completed' is deferred until the vendor confirms cash collection via
    // completeCodBookingAfterOtp(), so the booking stays in its current state
    // while the cash confirmation dialog is open.
    final Map<String, dynamic> updatePayload = isCod
        ? {'otp_verified_at': DateTime.now().toUtc().toIso8601String()}
        : {
            'status': 'completed',
            'otp_verified_at': DateTime.now().toUtc().toIso8601String(),
          };

    debugPrint('[OTP][DS] Step 3 → UPDATE bookings SET ${updatePayload.keys.join(', ')} WHERE id=?');
    final updated = await _client
        .from('bookings')
        .update(updatePayload)
        .eq('id', bookingId)
        .select('id, status, otp_verified_at');

    debugPrint('[OTP][DS] Step 3 result: rowsReturned=${updated.length}  data=$updated');

    if (updated.isEmpty) {
      // UPDATE returned 0 rows. Two possible causes:
      //   (a) RLS policy blocks this vendor from updating this booking's status.
      //   (b) The booking id no longer exists (deleted between steps 1 and 3).
      // Check Supabase → Authentication → Policies → bookings table UPDATE policy.
      debugPrint('[OTP][DS] ⚠️  UPDATE affected 0 rows — RLS likely blocking the update');
      debugPrint('[OTP][DS]    Check: Supabase Dashboard → Table Editor → bookings → Policies → UPDATE');
      return false;
    }

    final newStatus = updated.first['status'] as String?;
    debugPrint('[OTP][DS] ✓ UPDATE succeeded — newStatus="$newStatus"');

    // Automatically synchronize linked service_warranties record to 'Resolved'
    try {
      final nowIso = DateTime.now().toIso8601String();
      await _client
          .from('service_warranties')
          .update({
            'status': 'Resolved',
            'updated_at': nowIso,
          })
          .eq('rework_booking_id', bookingId);
      debugPrint('[OTP][DS] ✓ Linked service_warranties updated to Resolved for rework_booking_id="$bookingId"');
    } catch (e) {
      debugPrint('[OTP][DS] Warning: Failed to update linked service_warranties status: $e');
    }

    debugPrint('[OTP][DS] ══════════ verifyCompletionOtp() DONE → true ══════════');
    return true;
  }

  // Called after the vendor confirms collection in the OTP flow.
  // collectionMode: 'cash' → wallet deduction; 'upi_dodo' → vendor payout.
  Future<void> completeCodBookingAfterOtp({
    required String bookingId,
    required String collectionMode,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final payload = <String, dynamic>{
      'status': 'completed',
      'cod_cash_collected': true,
      'cod_confirmed_at': now,
    };
    // If vendor collected via DODO scanner, update payment_method so the
    // commission trigger skips wallet deduction and the booking is eligible
    // for vendor payout settlement.
    if (collectionMode == 'upi_dodo') {
      payload['payment_method'] = 'upi_dodo';
    }
    await _client.from('bookings').update(payload).eq('id', bookingId);
  }

  Future<void> createAdminNotification({
    required String title,
    required String message,
    required String notificationType,
    required String entityId,
  }) async {
    await _client.from('notifications').insert({
      'user_type': 'admin',
      'user_id': 'admin',
      'title': title,
      'message': message,
      'notification_type': notificationType,
      'is_read': false,
      'entity_type': 'booking',
      'entity_id': entityId,
    });
  }

  Future<void> createCustomerNotification({
    required String customerId,
    required String title,
    required String message,
    required String notificationType,
    required String entityId,
  }) async {
    await _client.from('notifications').insert({
      'user_type': 'customer',
      'user_id': customerId,
      'title': title,
      'message': message,
      'notification_type': notificationType,
      'is_read': false,
      'entity_type': 'booking',
      'entity_id': entityId,
    });
  }

  Future<List<String>> fetchWarrantyEvidenceImages(String bookingId) async {
    try {
      final rows = await _client
          .from('booking_images')
          .select('image_url')
          .eq('booking_id', bookingId)
          .or('image_type.eq.warranty_claim,image_type.eq.warranty_claim_evidence');
      return (rows as List).map((r) => r['image_url'] as String).toList();
    } catch (e) {
      debugPrint('[BookingsRemoteDatasource] Error fetching evidence images: $e');
      return [];
    }
  }

  Future<void> confirmCodCashCollection({
    required String bookingId,
  }) async {
    await _client.from('bookings').update({
      'cod_cash_collected': true,
      'cod_confirmed_at': DateTime.now().toUtc().toIso8601String(),
    }).eq('id', bookingId);
  }
}



