import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../models/my_booking_model.dart';
import '../../../models/cancellation_fee_info.dart';

class BookingsService {
  static const _phoneKey = 'dodo_auth_phone';
  final _client = Supabase.instance.client;

  // Explicit column list avoids relying on * to include columns that Supabase
  // RLS or PostgREST might silently omit (e.g. completion_otp).
  // booking_addons is NOT embedded here — PostgREST cannot resolve the join
  // without a recognised FK. Addons are fetched via a separate query.
  // customer_reviews is NOT embedded here. UNIQUE(booking_id) on that table
  // changes PostgREST's relationship inference to one-to-one, which breaks the
  // embedded join in some PostgREST versions. Review presence is batch-fetched
  // separately in _injectReviewFlags(), same pattern as _injectAddons().
  static const _bookingSelect = '''
    id, booking_number, customer_id, vendor_id, dodo_team_id,
    assignment_type, service_date, scheduled_time, status, payment_method, payment_status,
    subtotal, tax_amount, discount_amount, total_amount, service_charge_amount, surge_fee_amount,
    address, notes, created_at,
    completion_otp, otp_verified_at,
    cancelled_by, cancellation_reason,
    cancellation_fee_amount, booking_source,
    is_amc, amc_contract_id, amc_plan_name, amc_recurrence_interval, amc_visit_number,
    booking_items(
      service_id,
      custom_service_id,
      service_name,
      item_name,
      attribute_label,
      quantity,
      unit_price,
      total_price,
      catalog_nodes!booking_items_service_id_catalog_fkey(id, name),
      vendor_service_requests!booking_items_custom_service_id_fkey(id, service_name)
    ),
    instahelp_bookings!booking_id(surge_fee_amount, service_charge_amount, gst_percent, gst_amount)
  ''';

  Future<String> _getCustomerId() async {
    try {
      final phone = (await SharedPreferences.getInstance()).getString(_phoneKey);
      if (phone == null) throw Exception('Not authenticated');
      debugPrint('[DODO][Bookings] Current phone: $phone');
      final row = await _client
          .from('customers')
          .select('id')
          .eq('phone', phone)
          .single();
      final customerId = row['id'] as String;
      debugPrint('[DODO][Bookings] Customer ID: $customerId');
      return customerId;
    } catch (e, st) {
      debugPrint('================ BOOKINGS ERROR ================');
      debugPrint(e.toString());
      debugPrint(st.toString());
      debugPrint('================================================');
      rethrow;
    }
  }

  Future<List<MyBookingModel>> fetchMyBookings() async {
    try {
      final customerId = await _getCustomerId();
      debugPrint('[DODO][Bookings] Querying bookings for customer_id=$customerId');
      debugPrint('[DODO][Bookings] Select clause:\n$_bookingSelect');
      final data = await _client
          .from('bookings')
          .select(_bookingSelect)
          .eq('customer_id', customerId)
          .order('created_at', ascending: false);
      final rows = List<Map<String, dynamic>>.from(data as List);
      debugPrint('[DODO][Bookings] Rows returned: ${rows.length}');

      await _injectAddons(rows);
      await _injectVendorInfo(rows);
      await _injectReviewFlags(rows, customerId);

      final bookings = rows.map(MyBookingModel.fromJson).toList();
      for (final b in bookings) {
        debugPrint('[DODO][Bookings] Service loaded: ${b.serviceName}');
        debugPrint('[DODO][Bookings] Address loaded: ${b.address.city.isNotEmpty ? b.address.city : b.address.line1}');
        debugPrint('[OTP][Customer] list — id=${b.id}  status=${b.status}  otp=${b.completionOtp}');
      }
      return bookings;
    } catch (e, st) {
      debugPrint('================ BOOKINGS ERROR ================');
      debugPrint(e.toString());
      debugPrint(st.toString());
      debugPrint('================================================');
      rethrow;
    }
  }

  Future<MyBookingModel?> fetchBookingById(String id) async {
    debugPrint('[OTP][Customer] fetchBookingById — id=$id');
    final raw = await _client
        .from('bookings')
        .select(_bookingSelect)
        .eq('id', id)
        .maybeSingle();
    if (raw == null) {
      debugPrint('[OTP][Customer] fetchBookingById — no row returned');
      return null;
    }
    final data = Map<String, dynamic>.from(raw);
    // ── OTP trace ────────────────────────────────────────────────────────────
    debugPrint('[OTP][Customer] raw status         = ${data['status']}');
    debugPrint('[OTP][Customer] raw completion_otp = ${data['completion_otp']}');
    debugPrint('[OTP][Customer] raw keys           = ${data.keys.toList()}');

    await _injectAddons([data]);
    await _injectVendorInfo([data]);

    final booking = MyBookingModel.fromJson(data);
    debugPrint('[OTP][Customer] model.status       = ${booking.status}');
    debugPrint('[OTP][Customer] model.completionOtp= ${booking.completionOtp}');
    return booking;
  }

  Future<void> _injectVendorInfo(List<Map<String, dynamic>> rows) async {
    if (rows.isEmpty) return;
    final vendorIds = rows
        .map((r) => r['vendor_id'] as String?)
        .where((id) => id != null && id.isNotEmpty)
        .cast<String>()
        .toSet()
        .toList();
    if (vendorIds.isEmpty) return;
    try {
      final vendorsData = await _client
          .from('vendors')
          .select('id, business_name, phone')
          .inFilter('id', vendorIds);
      final vendorMap = <String, Map<String, dynamic>>{};
      for (final v in vendorsData as List<dynamic>) {
        final m = Map<String, dynamic>.from(v as Map);
        vendorMap[m['id'] as String] = m;
      }
      for (final row in rows) {
        final vid = row['vendor_id'] as String?;
        if (vid != null && vendorMap.containsKey(vid)) {
          row['vendors'] = vendorMap[vid];
        }
      }
    } catch (e) {
      debugPrint('[DODO][Bookings] Warning: vendors fetch failed: $e');
    }
  }

  // Batch-fetches review presence for completed bookings owned by this customer.
  // Injects 'has_review' bool into each row — avoids an embedded PostgREST join
  // whose cardinality changed after UNIQUE(booking_id) was added to
  // customer_reviews, which broke the join in some PostgREST versions.
  Future<void> _injectReviewFlags(
    List<Map<String, dynamic>> rows,
    String customerId,
  ) async {
    if (rows.isEmpty) return;
    final completedIds = rows
        .where((r) => r['status'] == 'completed')
        .map((r) => r['id'] as String)
        .toList();
    // Default all rows to false; only completed bookings can have reviews.
    for (final row in rows) {
      row['has_review'] = false;
    }
    if (completedIds.isEmpty) return;
    try {
      final data = await _client
          .from('customer_reviews')
          .select('booking_id')
          .eq('customer_id', customerId)
          .inFilter('booking_id', completedIds);
      final reviewed = {
        for (final r in data as List<dynamic>)
          (r as Map<String, dynamic>)['booking_id'] as String
      };
      for (final row in rows) {
        if (reviewed.contains(row['id'])) row['has_review'] = true;
      }
      debugPrint('[DODO][Bookings] Review flags: ${reviewed.length} reviewed of ${completedIds.length} completed');
    } catch (e) {
      debugPrint('[DODO][Bookings] Warning: review flags fetch failed (non-fatal): $e');
      // has_review already defaulted to false above — no further action needed.
    }
  }

  // Fetches booking_addons via a plain filter (no PostgREST FK join needed)
  // and injects them into each row map under the key 'booking_addons'.
  Future<void> _injectAddons(List<Map<String, dynamic>> rows) async {
    if (rows.isEmpty) return;
    final ids = rows.map((r) => r['id'] as String).toList();
    try {
      final addonsData = await _client
          .from('booking_addons')
          .select('booking_id, addon_id, addon_name, addon_price')
          .inFilter('booking_id', ids);
      final grouped = <String, List<Map<String, dynamic>>>{};
      for (final a in addonsData as List<dynamic>) {
        final m = Map<String, dynamic>.from(a as Map);
        final bid = m['booking_id'] as String;
        grouped.putIfAbsent(bid, () => []).add(m);
      }
      for (final row in rows) {
        row['booking_addons'] = grouped[row['id']] ?? [];
      }
    } catch (e) {
      debugPrint('[DODO][Bookings] Warning: booking_addons fetch failed: $e');
      for (final row in rows) {
        row.putIfAbsent('booking_addons', () => <Map<String, dynamic>>[]);
      }
    }
  }

  Future<
      ({
        bool isInsideGeofence,
        double? minDistanceMeters,
        double? geofenceRadiusMeters
      })> validateVendorGeofence(String bookingId) async {
    try {
      debugPrint(
          '[DODO][Geofence] Calling validate_vendor_geofence RPC for bookingId=$bookingId');
      final res = await _client.rpc(
        'validate_vendor_geofence',
        params: {'p_booking_id': bookingId},
      );
      debugPrint(
          '[DODO][Geofence] Raw RPC response: $res (${res.runtimeType})');

      Map<String, dynamic>? row;
      if (res is List && res.isNotEmpty) {
        final first = res.first;
        if (first is Map) {
          row = Map<String, dynamic>.from(first);
        }
      } else if (res is Map) {
        row = Map<String, dynamic>.from(res);
      }

      if (row != null) {
        final isInside = row['is_inside_geofence'] == true;
        final minDistance = (row['min_distance_meters'] as num?)?.toDouble();
        final radius = (row['geofence_radius_meters'] as num?)?.toDouble();
        debugPrint(
            '[DODO][Geofence] Geofence result: isInsideGeofence=$isInside, minDistanceMeters=$minDistance, geofenceRadiusMeters=$radius');
        return (
          isInsideGeofence: isInside,
          minDistanceMeters: minDistance,
          geofenceRadiusMeters: radius,
        );
      }
    } catch (e, st) {
      debugPrint('[DODO][Geofence] Validation error: $e\n$st');
    }
    return (
      isInsideGeofence: false,
      minDistanceMeters: null,
      geofenceRadiusMeters: null,
    );
  }

  /// Cancels a booking via the cancel_booking_with_fee RPC which atomically
  /// records the applicable cancellation fee. Returns the fee charged.
  Future<double> cancelBooking(String bookingId, {String? reason, String? remarks}) async {
    debugPrint('[DODO][Booking] Cancel requested for bookingId=$bookingId');
    // Re-link auth_user_id before cancelling. Some customers created via the
    // old dev_auth flow have auth_user_id=null; ensure_customer_linked is a
    // no-op when already linked, and fixes it silently when not.
    try {
      final phone = (await SharedPreferences.getInstance()).getString(_phoneKey);
      if (phone != null) {
        await _client.rpc('ensure_customer_linked', params: {'p_phone': phone});
      }
    } catch (e) {
      debugPrint('[DODO][Booking] Warning: could not re-link customer before cancel: $e');
    }
    final result = await _client.rpc('cancel_booking_with_fee', params: {
      'p_booking_id': bookingId,
      if (reason != null) 'p_reason': reason,
      if (remarks != null) 'p_remarks': remarks,
    });
    final fee = (result as Map<String, dynamic>?)?['cancellation_fee_amount'];
    final feeAmount = (fee as num?)?.toDouble() ?? 0.0;
    debugPrint('[DODO][Booking] Booking cancelled — fee=₹$feeAmount');
    return feeAmount;
  }

  /// Returns the fee and refund context that would apply if cancelled now.
  Future<CancellationFeeInfo> calculateCancellationFee(String bookingId) async {
    final result = await _client.rpc('calculate_cancellation_fee', params: {
      'p_booking_id': bookingId,
    });
    if (result is Map<String, dynamic>) {
      return CancellationFeeInfo.fromJson(result);
    }
    return CancellationFeeInfo.free();
  }

  /// Returns the total uncollected COD cancellation fees for the current customer.
  Future<double> getPendingCancellationFees() async {
    final result = await _client.rpc('get_pending_cancellation_fees');
    final total = (result as Map<String, dynamic>?)?['total_pending_fee'];
    return (total as num?)?.toDouble() ?? 0.0;
  }

  /// Marks all pending COD cancellation fees as collected after a successful booking.
  Future<void> markCancellationFeesCollected() async {
    await _client.rpc('mark_cancellation_fees_collected');
  }
}
