import 'package:supabase_flutter/supabase_flutter.dart';
import '../domain/models/vendor_service_request.dart';

class VendorServiceRequestsRepository {
  const VendorServiceRequestsRepository(this._supabase);
  final SupabaseClient _supabase;

  static const _columns =
      'id, vendor_id, service_name, description, price, active_price, new_price, new_service_name, '
      'image_url, status, rejection_reason, request_type, parent_request_id, '
      'is_active, warranty_enabled, warranty_days, warranty_covers, warranty_exclusions, '
      'included_items, excluded_items, before_after_pairs, '
      'pricing_type, discount_type, discount_value, vendor_category_id, source_catalog_node_id, '
      'vendor_node_id, availability_status, '
      'mode_id, instahelp_resource_id, request_data, '
      'created_at, updated_at, vendors(id, business_name, vendor_tiers(id, name)), '
      'vendor_categories(id, name), vendor_catalog_nodes(id, name)';

  Future<List<VendorServiceRequest>> fetchAll() async {
    final data = await _supabase
        .from('vendor_service_requests')
        .select(_columns)
        .order('created_at', ascending: false);
    return (data as List)
        .map((r) => VendorServiceRequest.fromMap(r as Map<String, dynamic>))
        .toList();
  }

  Future<VendorServiceRequest?> fetchById(String id) async {
    final data = await _supabase
        .from('vendor_service_requests')
        .select(_columns)
        .eq('id', id)
        .maybeSingle();
    if (data == null) return null;
    return VendorServiceRequest.fromMap(data);
  }

  Future<List<VendorServiceRequest>> fetchByVendor(String vendorId) async {
    final data = await _supabase
        .from('vendor_service_requests')
        .select(_columns)
        .eq('vendor_id', vendorId)
        .order('created_at', ascending: false);
    return (data as List)
        .map((r) => VendorServiceRequest.fromMap(r as Map<String, dynamic>))
        .toList();
  }

  Future<void> accept(String id) async {
    await _supabase.rpc('admin_accept_service_request', params: {
      'p_request_id': id,
    });
  }

  Future<void> acceptInstaHelp(String id) async {
    await _supabase.rpc('admin_accept_instahelp_request', params: {
      'p_request_id': id,
    });
  }

  Future<void> acceptSlotConfig(String id) async {
    await _supabase
        .from('vendor_service_requests')
        .update({'status': 'completed'}).eq('id', id);
  }

  Future<void> acceptConfigChange(String id) async {
    await _supabase.rpc('admin_accept_config_change', params: {
      'p_request_id': id,
    });
  }

  Future<void> acceptDisableRequest(String id) async {
    await _supabase.rpc('admin_accept_disable_request', params: {
      'p_request_id': id,
    });
  }

  Future<void> acceptCalendarOverride(String id) async {
    await _supabase.rpc('admin_accept_calendar_override', params: {
      'p_request_id': id,
    });
  }

  Future<void> acceptVcsAmcPlan(String id) async {
    await _supabase.rpc('admin_accept_vcs_amc_plan', params: {
      'p_request_id': id,
    });
  }

  Future<void> acceptVcsAmcPlanEdit(String id) async {
    await _supabase.rpc('admin_accept_vcs_amc_plan_edit', params: {
      'p_request_id': id,
    });
  }

  Future<void> acceptVcsAmcPlanDelete(String id) async {
    await _supabase.rpc('admin_accept_vcs_amc_plan_delete', params: {
      'p_request_id': id,
    });
  }

  Future<void> acceptAttrPriceChange(String id) async {
    await _supabase.rpc('admin_accept_attr_price_change', params: {
      'p_request_id': id,
    });
  }

  Future<void> rejectVcsAmcPlan(String id, {required String reason}) async {
    await _supabase.rpc('admin_reject_vcs_amc_plan', params: {
      'p_request_id': id,
      'p_reason': reason.trim(),
    });
  }

  Future<void> complete(String id) async {
    await _supabase
        .from('vendor_service_requests')
        .update({'status': 'completed', 'is_active': true}).eq('id', id);
  }

  Future<void> reject(String id, {required String reason}) async {
    await _supabase.rpc('admin_reject_service_request', params: {
      'p_request_id': id,
      'p_reason': reason.trim(),
    });
  }

  Future<void> updateCustomService(
    String id, {
    required String serviceName,
    String? description,
    required double activePrice,
    String? imageUrl,
  }) async {
    await _supabase.from('vendor_service_requests').update({
      'service_name': serviceName,
      'description': description,
      'active_price': activePrice,
      'image_url': imageUrl,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }).eq('id', id);
  }

  Future<void> toggleActive(String id, {required bool isActive}) async {
    await _supabase.rpc('toggle_custom_service_active', params: {
      'p_request_id': id,
      'p_is_active': isActive,
    });
  }

  Future<List<Map<String, dynamic>>> fetchReviewsForCustomService(
      String customServiceId) async {
    // Step 1: find all booking IDs that include this custom service.
    final items = await _supabase
        .from('booking_items')
        .select('booking_id')
        .eq('custom_service_id', customServiceId);
    final bookingIds =
        (items as List).map((r) => r['booking_id'] as String).toList();
    if (bookingIds.isEmpty) return [];

    // Step 2: fetch reviews for those bookings, joining customer name.
    final reviews = await _supabase
        .from('customer_reviews')
        .select('id, rating, review_text, created_at, customer_id, booking_id, customers(full_name, phone)')
        .inFilter('booking_id', bookingIds)
        .order('created_at', ascending: false);
    return List<Map<String, dynamic>>.from(reviews as List);
  }

  Future<List<Map<String, dynamic>>> fetchDodoCloneGroups({
    String? status,
  }) async {
    final data = await _supabase.rpc('get_dodo_clone_groups',
        params: status != null ? {'p_status': status} : {});
    return List<Map<String, dynamic>>.from(data as List);
  }

  Future<void> approveDodoCloneCategory(
      String vendorId, String? vendorCategoryId,
      {String? requestType}) async {
    await _supabase.rpc('approve_dodo_clone_category', params: {
      'p_vendor_id': vendorId,
      'p_vendor_category_id': vendorCategoryId,
      if (requestType != null) 'p_request_type': requestType,
    });
  }

  Future<void> rejectDodoCloneCategory(
      String vendorId, String? vendorCategoryId,
      {String reason = '', String? requestType}) async {
    await _supabase.rpc('reject_dodo_clone_category', params: {
      'p_vendor_id': vendorId,
      'p_vendor_category_id': vendorCategoryId,
      'p_reason': reason,
      if (requestType != null) 'p_request_type': requestType,
    });
  }
}
