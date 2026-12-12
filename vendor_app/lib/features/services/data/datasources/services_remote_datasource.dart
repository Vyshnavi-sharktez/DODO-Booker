import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

class ServicesRemoteDatasource {
  const ServicesRemoteDatasource(this._client);
  final SupabaseClient _client;

  /// Fetches the vendor's assigned services joined with their full catalog entry.
  ///
  /// Step 1 — vendor_services rows for this vendor.
  /// Step 2 — full catalog_nodes_view rows for those service IDs (same query
  ///           the Admin panel uses: .select() with no column restriction).
  /// Step 3 — merge: each vendor row gets a 'catalog' key holding the raw
  ///           view row so AssignedService.fromMap can read it directly.
  Future<List<Map<String, dynamic>>> fetchVendorServices(
    String vendorId,
  ) async {
    final vsData = await _client
        .from('vendor_services')
        .select('id, vendor_id, service_id, is_active, created_at')
        .eq('vendor_id', vendorId)
        .order('created_at', ascending: false);

    final rows = List<Map<String, dynamic>>.from(vsData as List);
    if (rows.isEmpty) return rows;

    final serviceIds =
        rows.map((r) => r['service_id'] as String).toSet().toList();

    final nodeData = await _client
        .from('catalog_nodes_view')
        .select()
        .inFilter('id', serviceIds);

    final nodesById = <String, Map<String, dynamic>>{
      for (final n in (nodeData as List))
        (n as Map<String, dynamic>)['id'] as String: n,
    };

    return rows.map((row) {
      final node = nodesById[row['service_id'] as String] ??
          const <String, dynamic>{};
      return {...row, 'catalog': node};
    }).toList();
  }

  /// All active catalog nodes a vendor can register against:
  ///   • is_bookable = true  — specific bookable leaf services
  ///   • is_bookable = false AND children_count > 0  — parent/category nodes
  ///     that cover all bookable descendants when registered
  ///
  /// Non-bookable nodes with no active children are excluded (nothing to cover).
  Future<bool> _isCatalogActive() async {
    try {
      final row = await _client
          .from('settings')
          .select('setting_value')
          .eq('setting_key', 'catalog_active')
          .maybeSingle();
      return (row?['setting_value'] as String?) != 'false';
    } catch (_) {
      return true;
    }
  }

  Future<List<Map<String, dynamic>>> fetchCatalogServices() async {
    if (!await _isCatalogActive()) return [];
    final data = await _client
        .from('catalog_nodes_view')
        .select()
        .eq('is_active', true)
        .or('is_bookable.eq.true,children_count.gt.0')
        .order('sort_order', ascending: true)
        .order('name');
    return List<Map<String, dynamic>>.from(data as List);
  }

  /// Returns ALL active catalog nodes (bookable or not) with [name] and
  /// [parent_name]. Fetching bookable nodes too ensures dual-role nodes (e.g.
  /// "EV Repair", "Refrigerator Services" — bookable AND parents of other
  /// bookable nodes) appear in the parentOf map and resolve to the correct root.
  Future<List<Map<String, dynamic>>> fetchCatalogTree() async {
    if (!await _isCatalogActive()) return [];
    final data = await _client
        .from('catalog_nodes_view')
        .select('name, parent_name')
        .eq('is_active', true);
    return List<Map<String, dynamic>>.from(data as List);
  }

  /// Top-8 active, bookable services for the search trending section.
  Future<List<Map<String, dynamic>>> fetchTrendingServices() async {
    if (!await _isCatalogActive()) return [];
    final data = await _client
        .from('catalog_nodes_view')
        .select()
        .eq('is_active', true)
        .eq('is_bookable', true)
        .order('sort_order', ascending: true)
        .order('name')
        .limit(8);
    return List<Map<String, dynamic>>.from(data as List);
  }

  /// All bookable DODO catalog services for the clone sheet.
  /// Bypasses the global catalog_active toggle — always returns data.
  Future<List<Map<String, dynamic>>> fetchDodoServicesForClone() async {
    final data = await _client.rpc('get_dodo_services_for_clone');
    return List<Map<String, dynamic>>.from(data as List);
  }

  /// Full catalog tree (all active nodes, bookable and non-bookable) for
  /// hierarchical navigation in the vendor app.
  Future<List<Map<String, dynamic>>> fetchCatalogTreeForVendor() async {
    final data = await _client.rpc('get_catalog_tree_for_vendor');
    return List<Map<String, dynamic>>.from(data as List);
  }

  /// UUIDs of catalog nodes already cloned by this vendor.
  Future<Set<String>> fetchVendorClonedSourceIds(String vendorId) async {
    final data = await _client.rpc(
      'get_vendor_cloned_source_ids',
      params: {'p_vendor_id': vendorId},
    );
    return {
      for (final row in (data as List))
        (row as Map<String, dynamic>)['source_id'] as String,
    };
  }

  /// Finds a vendor category by name (case-insensitive) or creates it.
  /// Handles global category linking automatically.
  Future<String?> findOrCreateVendorCategory(
    String vendorId,
    String name, {
    String? iconUrl,
    bool isPlaceholder = false,
  }) async {
    final data = await _client.rpc(
      'find_or_create_vendor_category',
      params: {
        'p_vendor_id': vendorId,
        'p_name': name,
        if (iconUrl != null) 'p_icon_url': iconUrl,
        if (isPlaceholder) 'p_is_placeholder': true,
      },
    );
    final rows = data as List;
    if (rows.isEmpty) return null;
    return (rows.first as Map<String, dynamic>)['category_id'] as String?;
  }

  /// Checks if a global VCS category with the given name exists and whether
  /// [vendorId] has already joined it.
  /// Returns {id, name, already_joined} or null if no match.
  Future<Map<String, dynamic>?> checkVcsGlobalCategory(String name, String vendorId) async {
    final data = await _client.rpc(
      'check_vcs_global_category',
      params: {'p_name': name, 'p_vendor_id': vendorId},
    );
    final rows = data as List;
    if (rows.isEmpty) return null;
    return Map<String, dynamic>.from(rows.first as Map);
  }

  /// Clones a DODO catalog node into the vendor's custom services.
  Future<void> cloneDodoService(
    String vendorId,
    String catalogNodeId, {
    String? vendorCategoryId,
  }) async {
    await _client.rpc(
      'clone_dodo_service_to_vendor',
      params: {
        'p_vendor_id': vendorId,
        'p_catalog_node_id': catalogNodeId,
        if (vendorCategoryId != null) 'p_vendor_category_id': vendorCategoryId,
      },
    );
  }

  Future<void> notifyAdminServiceSubmission(
    String vendorId,
    String categoryName,
    List<String> serviceNames,
  ) async {
    await _client.rpc('notify_admin_service_submission', params: {
      'p_vendor_id': vendorId,
      'p_category_name': categoryName,
      'p_service_names': serviceNames,
    });
  }

  Future<void> notifyAdminServiceDeletionSubmission(
    String vendorId,
    String categoryName,
    List<String> serviceNames,
  ) async {
    await _client.rpc('notify_admin_service_deletion_submission', params: {
      'p_vendor_id': vendorId,
      'p_category_name': categoryName,
      'p_service_names': serviceNames,
    });
  }

  Future<List<Map<String, dynamic>>> fetchServiceFaqs(String serviceId) async {
    final data = await _client
        .from('service_faqs')
        .select('id, question, answer')
        .eq('service_id', serviceId)
        .order('sort_order', ascending: true);
    return List<Map<String, dynamic>>.from(data as List);
  }

  Future<void> assignServices(
    String vendorId,
    List<String> serviceIds,
  ) async {
    if (serviceIds.isEmpty) return;
    // ignoreDuplicates → ON CONFLICT DO NOTHING, making this idempotent.
    // Safe whether or not a unique constraint on (vendor_id, service_id) exists.
    await _client.from('vendor_services').upsert(
          serviceIds
              .map(
                (id) => {
                  'vendor_id': vendorId,
                  'service_id': id,
                  'is_active': true,
                },
              )
              .toList(),
          ignoreDuplicates: true,
        );
  }

  Future<void> toggleService(String vendorServiceId, bool isActive) async {
    await _client
        .from('vendor_services')
        .update({'is_active': isActive})
        .eq('id', vendorServiceId);
  }

  Future<void> removeVendorService(String vendorServiceId) async {
    await _client
        .from('vendor_services')
        .delete()
        .eq('id', vendorServiceId);
  }

  Future<List<Map<String, dynamic>>> fetchMyServiceRequests(
    String vendorId,
  ) async {
    final data = await _client
        .from('vendor_service_requests')
        .select(
          'id, service_name, description, price, active_price, new_price, '
          'image_url, status, rejection_reason, request_type, '
          'parent_request_id, is_active, created_at, '
          'vendor_category_id, pricing_type, price_per_minute, duration_minutes, '
          'discount_type, discount_value, availability_status, request_data',
        )
        .eq('vendor_id', vendorId)
        .order('created_at', ascending: false);
    return List<Map<String, dynamic>>.from(data as List);
  }

  Future<Map<String, dynamic>?> fetchServiceRequestById(String requestId) async {
    return await _client
        .from('vendor_service_requests')
        .select('id, service_name, description, price, image_url, status, rejection_reason, created_at')
        .eq('id', requestId)
        .maybeSingle();
  }

  Future<String?> uploadServiceRequestImage({
    required String vendorId,
    required Uint8List bytes,
    required String mimeType,
  }) async {
    final path =
        '$vendorId/${DateTime.now().millisecondsSinceEpoch}.jpg';
    await _client.storage.from('vendor-requests').uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(contentType: mimeType, upsert: false),
        );
    return _client.storage.from('vendor-requests').getPublicUrl(path);
  }

  /// Returns true if any other vendor already has an active root service
  /// (request_type='new_service', parent_request_id IS NULL) with the same
  /// name (case-insensitive). Used to surface the "reuse root" dialog before
  /// creating a duplicate root entry.
  Future<bool> rootServiceNameExists(String name, String excludeVendorId) async {
    final data = await _client
        .from('vendor_service_requests')
        .select('id')
        .ilike('service_name', name.trim())
        .eq('request_type', 'new_service')
        .isFilter('parent_request_id', null)
        .neq('vendor_id', excludeVendorId)
        .not('status', 'in', '(deleted,rejected)')
        .limit(1);
    return (data as List).isNotEmpty;
  }

  Future<String> submitServiceRequest({
    required String vendorId,
    required String serviceName,
    String? description,
    double? price,
    String? imageUrl,
    bool warrantyEnabled = false,
    int? warrantyDays,
    String? warrantyCovers,
    String? warrantyExclusions,
    List<Map<String, dynamic>> includedItems = const [],
    List<Map<String, dynamic>> excludedItems = const [],
    List<Map<String, String>> beforeAfterPairs = const [],
    String? vendorCategoryId,
    String? vendorNodeId,
    String? sourceCatalogNodeId,
    String pricingType = 'fixed',
    double? pricePerMinute,
    int? durationMinutes,
    String discountType = 'none',
    double discountValue = 0,
    double? minimumOrderAmount,
  }) async {
    final activePrice = price == null
        ? null
        : discountType == 'percentage' && discountValue > 0
            ? price * (1.0 - discountValue / 100.0)
            : discountType == 'fixed' && discountValue > 0
                ? (price - discountValue).clamp(0.0, double.infinity)
                : price;
    final row = await _client.from('vendor_service_requests').insert({
      'vendor_id': vendorId,
      'service_name': serviceName,
      'status': 'pending',
      'is_active': false,
      if (description != null && description.isNotEmpty)
        'description': description,
      'price': price,
      'active_price': activePrice,
      'image_url': imageUrl,
      'warranty_enabled': warrantyEnabled,
      if (warrantyEnabled && warrantyDays != null) 'warranty_days': warrantyDays,
      if (warrantyEnabled && warrantyCovers != null && warrantyCovers.isNotEmpty)
        'warranty_covers': warrantyCovers,
      if (warrantyEnabled &&
          warrantyExclusions != null &&
          warrantyExclusions.isNotEmpty)
        'warranty_exclusions': warrantyExclusions,
      if (includedItems.isNotEmpty) 'included_items': includedItems,
      if (excludedItems.isNotEmpty) 'excluded_items': excludedItems,
      if (beforeAfterPairs.isNotEmpty) 'before_after_pairs': beforeAfterPairs,
      if (vendorCategoryId != null) 'vendor_category_id': vendorCategoryId,
      if (vendorNodeId != null) 'vendor_node_id': vendorNodeId,
      if (sourceCatalogNodeId != null) 'source_catalog_node_id': sourceCatalogNodeId,
      'pricing_type': pricingType,
      if (pricingType == 'minutes_based' && pricePerMinute != null)
        'price_per_minute': pricePerMinute,
      if (pricingType == 'minutes_based' && durationMinutes != null)
        'duration_minutes': durationMinutes,
      'discount_type': discountType,
      if (discountType != 'none') 'discount_value': discountValue,
      if (minimumOrderAmount != null && minimumOrderAmount > 0)
        'minimum_order_amount': minimumOrderAmount,
    }).select('id').single();
    return row['id'] as String;
  }

  // ── Vendor catalog node CRUD (multi-level hierarchy) ────────────────────────

  Future<List<Map<String, dynamic>>> fetchVendorCatalogTree(
      String vendorId) async {
    final data = await _client.rpc('get_vendor_catalog_tree',
        params: {'p_vendor_id': vendorId});
    return List<Map<String, dynamic>>.from(data as List);
  }

  /// Returns the first root-level `vendor_catalog_nodes` row owned by a
  /// different vendor whose name case-insensitively matches [name], or null.
  Future<Map<String, dynamic>?> findCrossVendorRootByName(
      String vendorId, String name) async {
    final data = await _client
        .from('vendor_catalog_nodes')
        .select('id, name')
        .isFilter('parent_id', null)
        .neq('vendor_id', vendorId)
        .ilike('name', name)
        .limit(1);
    final list = data as List;
    if (list.isEmpty) return null;
    return Map<String, dynamic>.from(list.first as Map);
  }

  Future<String> upsertVendorCatalogNode({
    required String vendorId,
    required String name,
    String? parentId,
    String? id,
    String? catalogParentId,
    String? globalCategoryId,
  }) async {
    final result = await _client.rpc('upsert_vendor_catalog_node', params: {
      'p_vendor_id': vendorId,
      'p_name': name.trim(),
      if (parentId != null) 'p_parent_id': parentId,
      if (id != null) 'p_id': id,
      if (catalogParentId != null) 'p_catalog_parent_id': catalogParentId,
      if (globalCategoryId != null) 'p_global_category_id': globalCategoryId,
    });
    return result as String;
  }

  Future<void> deleteVendorCatalogNode({
    required String vendorId,
    required String nodeId,
  }) async {
    await _client.rpc('delete_vendor_catalog_node', params: {
      'p_vendor_id': vendorId,
      'p_node_id': nodeId,
    });
  }

  // ── Vendor-owned category CRUD ───────────────────────────────────────────────

  Future<List<Map<String, dynamic>>> fetchMyVendorCategories() async {
    final data = await _client.rpc('get_my_vendor_categories');
    return List<Map<String, dynamic>>.from(data as List);
  }

  Future<String> createVendorCategory({
    required String vendorId,
    required String name,
    String? iconUrl,
  }) async {
    // vendor_categories.global_category_id is NOT NULL after migration:
    // route through the RPC which handles global category creation/linking.
    final id = await findOrCreateVendorCategory(vendorId, name, iconUrl: iconUrl);
    if (id == null) throw Exception('Failed to create vendor category');
    return id;
  }

  Future<void> updateVendorCategory({
    required String id,
    required String name,
    String? iconUrl,
  }) async {
    await _client.from('vendor_categories').update({
      'name': name.trim(),
      'icon_url': iconUrl,
    }).eq('id', id);
  }

  Future<void> deleteVendorCategory(String id, {String? vendorId}) async {
    var query = _client.from('vendor_categories').delete().eq('id', id);
    if (vendorId != null && vendorId.isNotEmpty) {
      query = query.eq('vendor_id', vendorId);
    }
    await query;
  }

  /// Counts all unresolved service and request associations for [categoryId]
  /// directly in the backend. Includes approved (`completed`, active or inactive),
  /// `pending`, `needs_catalog`, `pending_deletion`, and any pending child
  /// modification/deletion requests. Only terminal rows (`deleted`, `rejected`)
  /// are excluded.
  Future<int> countServicesInCategory(
    String categoryId, {
    String? vendorId,
  }) async {
    var query = _client
        .from('vendor_service_requests')
        .select('id, status')
        .eq('vendor_category_id', categoryId);
    if (vendorId != null && vendorId.isNotEmpty) {
      query = query.eq('vendor_id', vendorId);
    }
    final data = await query.not('status', 'in', '(deleted,rejected)');
    final directRows = data as List;
    if (directRows.isNotEmpty) {
      return directRows.length;
    }

    // Also verify there are no pending child requests (price_change,
    // delete_service, edit_service, config_change, etc.) whose parent service
    // belongs to this category.
    var allForCatQuery = _client
        .from('vendor_service_requests')
        .select('id')
        .eq('vendor_category_id', categoryId);
    if (vendorId != null && vendorId.isNotEmpty) {
      allForCatQuery = allForCatQuery.eq('vendor_id', vendorId);
    }
    final allCatServices = await allForCatQuery;
    final parentIds = (allCatServices as List)
        .map((r) => (r as Map<String, dynamic>)['id'] as String?)
        .whereType<String>()
        .toList();
    if (parentIds.isEmpty) return 0;

    var childQuery = _client
        .from('vendor_service_requests')
        .select('id')
        .inFilter('parent_request_id', parentIds)
        .not('status', 'in', '(deleted,rejected,completed)');
    if (vendorId != null && vendorId.isNotEmpty) {
      childQuery = childQuery.eq('vendor_id', vendorId);
    }
    final pendingChildren = await childQuery;
    return (pendingChildren as List).length;
  }

  Future<String?> uploadCategoryIcon({
    required String vendorId,
    required Uint8List bytes,
    required String mimeType,
  }) async {
    final path = '$vendorId/cat_${DateTime.now().millisecondsSinceEpoch}.jpg';
    await _client.storage.from('vendor-requests').uploadBinary(
      path,
      bytes,
      fileOptions: FileOptions(contentType: mimeType, upsert: false),
    );
    return _client.storage.from('vendor-requests').getPublicUrl(path);
  }

  Future<void> saveMaxBookingsConfig(String requestId, int maxBookings) async {
    await _client.from('catalog_node_configs').insert({
      'module': 'scheduling',
      'custom_service_id': requestId,
      'config': {
        'is_enabled': true,
        'max_bookings_per_slot': maxBookings,
        'working_days': <int>[],
        'slots': <String>[],
      },
      'is_enabled': true,
    });
  }

  Future<int> fetchMaxBookingsForService(String requestId) async {
    final data = await _client
        .from('catalog_node_configs')
        .select('config')
        .eq('custom_service_id', requestId)
        .eq('module', 'scheduling')
        .maybeSingle();
    if (data == null) return 1;
    final config = data['config'] as Map<String, dynamic>?;
    return (config?['max_bookings_per_slot'] as num?)?.toInt() ?? 1;
  }

  Future<void> upsertMaxBookingsConfig(String requestId, int maxBookings) async {
    final existing = await _client
        .from('catalog_node_configs')
        .select('id, config')
        .eq('custom_service_id', requestId)
        .eq('module', 'scheduling')
        .maybeSingle();
    if (existing != null) {
      // Merge only max_bookings_per_slot — preserves working_days, slots, and
      // other fields set via the admin approval flow.
      final merged = Map<String, dynamic>.from(
          (existing['config'] as Map?)?.cast<String, dynamic>() ?? {});
      merged['max_bookings_per_slot'] = maxBookings;
      merged['is_enabled'] = true;
      await _client
          .from('catalog_node_configs')
          .update({'config': merged, 'is_enabled': true})
          .eq('custom_service_id', requestId)
          .eq('module', 'scheduling');
    } else {
      await saveMaxBookingsConfig(requestId, maxBookings);
    }
  }

  Future<void> insertServiceAttributes(
    String requestId,
    List<Map<String, dynamic>> attrs,
  ) async {
    for (final attr in attrs) {
      final attrRow = await _client
          .from('service_attributes')
          .insert({
            'custom_service_id': requestId,
            'name': attr['name'] as String,
            'field_type': 'dropdown',
            'is_required': false,
          })
          .select('id')
          .single();
      await _client.from('service_attribute_options').insert({
        'attribute_id': attrRow['id'],
        'option_name': attr['name'] as String,
        'price_adjustment': attr['price'] as double,
        'sort_order': 0,
        'discount_type': attr['discount_type'] as String,
        'discount_value': attr['discount_value'] as double,
      });
    }
  }

  Future<void> toggleCustomServiceActive(String requestId, {required bool isActive}) async {
    await _client.rpc('toggle_custom_service_active', params: {
      'p_request_id': requestId,
      'p_is_active': isActive,
    });
  }

  Future<void> deleteServiceRequest(String requestId, String vendorId) async {
    await _client.rpc('delete_vendor_service_request', params: {
      'p_request_id': requestId,
      'p_vendor_id': vendorId,
    });
  }

  Future<void> submitSlotConfigRequest({
    required String vendorId,
    required String parentRequestId,
    required String serviceName,
    required int oldMaxBookings,
    required int newMaxBookings,
    double? currentPrice,
  }) async {
    await _client.from('vendor_service_requests').insert({
      'vendor_id': vendorId,
      'service_name': serviceName,
      'request_type': 'slot_config',
      'parent_request_id': parentRequestId,
      if (currentPrice != null) 'price': currentPrice,
      'request_data': {
        'old_max_bookings': oldMaxBookings,
        'new_max_bookings': newMaxBookings,
      },
    });
  }

  Future<void> submitAttrPriceChangeRequest({
    required String vendorId,
    required String parentRequestId,
    required String serviceName,
    required String optionId,
    required String optionName,
    required double currentPrice,
    required double newPrice,
  }) async {
    await _client.from('vendor_service_requests').insert({
      'vendor_id': vendorId,
      'service_name': serviceName,
      'request_type': 'attr_price_change',
      'parent_request_id': parentRequestId,
      'price': currentPrice,
      'request_data': {
        'option_id': optionId,
        'option_name': optionName,
        'new_price': newPrice,
      },
    });
  }

  Future<void> submitPriceChangeRequest({
    required String vendorId,
    required String parentRequestId,
    required String serviceName,
    required double newPrice,
    double? currentPrice,
    String? newServiceName,
    String? imageUrl,
  }) async {
    await _client.from('vendor_service_requests').insert({
      'vendor_id': vendorId,
      'service_name': serviceName,
      'request_type': 'price_change',
      'parent_request_id': parentRequestId,
      'new_price': newPrice,
      'price': ?currentPrice,
      'new_service_name': ?newServiceName,
      if (imageUrl != null && imageUrl.isNotEmpty) 'image_url': imageUrl,
    });
  }

  Future<void> updateServiceRequestImage({
    required String requestId,
    required String imageUrl,
  }) async {
    await _client
        .from('vendor_service_requests')
        .update({
          'image_url': imageUrl,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        })
        .eq('id', requestId);
  }

  /// Submits a delete_service child request for admin approval via RPC.
  /// Keeps the original new_service row untouched until admin accepts.
  Future<void> requestDeletion({
    required String requestId,
    required String vendorId,
    bool suppressNotification = false,
  }) async {
    await _client.rpc('vendor_request_deletion', params: {
      'p_request_id': requestId,
      'p_vendor_id': vendorId,
      'p_suppress_notification': suppressNotification,
    });
  }

  /// Submits a new delete_service request row for admin approval via RPC.
  /// Keeps the original new_service row untouched until admin accepts.
  Future<void> submitDeleteServiceRequest({
    required String vendorId,
    required String parentRequestId,
    required String serviceName,
    double? price,
    bool suppressNotification = false,
  }) async {
    await requestDeletion(
      requestId: parentRequestId,
      vendorId: vendorId,
      suppressNotification: suppressNotification,
    );
  }

  /// Directly updates availability_status and optional unavailability_message
  /// on a vendor_service_requests row. Operational toggle — no admin approval needed.
  Future<void> updateAvailabilityStatus({
    required String requestId,
    required String status, // 'active' | 'temporarily_unavailable' | 'hidden'
    String? message,
  }) async {
    final existing = await _client
        .from('vendor_service_requests')
        .select('request_data')
        .eq('id', requestId)
        .maybeSingle();
    final data = Map<String, dynamic>.from(
        (existing?['request_data'] as Map?)?.cast<String, dynamic>() ?? {});
    if (message != null && message.trim().isNotEmpty) {
      data['unavailability_message'] = message.trim();
    } else {
      data.remove('unavailability_message');
    }
    await _client.from('vendor_service_requests').update({
      'availability_status': status,
      'request_data': data,
    }).eq('id', requestId);
  }

  /// Fetches the current availability status and message for a single service request.
  Future<({String status, String? message})> fetchServiceAvailability(
      String requestId) async {
    final row = await _client
        .from('vendor_service_requests')
        .select('availability_status, request_data')
        .eq('id', requestId)
        .maybeSingle();
    final status = (row?['availability_status'] as String?) ?? 'active';
    final data = (row?['request_data'] as Map?)?.cast<String, dynamic>();
    final message = data?['unavailability_message'] as String?;
    return (status: status, message: message);
  }

  /// Fetches disabled area IDs for a service request.
  Future<List<String>> fetchServiceLocationRestrictions(
      String requestId) async {
    final row = await _client
        .from('vendor_service_requests')
        .select('request_data')
        .eq('id', requestId)
        .maybeSingle();
    final data = (row?['request_data'] as Map?)?.cast<String, dynamic>();
    final raw = data?['disabled_area_ids'] as List<dynamic>? ?? const [];
    return raw.map((e) => e.toString()).toList();
  }

  /// Saves disabled area IDs for a service request.
  Future<void> saveServiceLocationRestrictions({
    required String requestId,
    required List<String> disabledAreaIds,
  }) async {
    final existing = await _client
        .from('vendor_service_requests')
        .select('request_data')
        .eq('id', requestId)
        .maybeSingle();
    final data = Map<String, dynamic>.from(
        (existing?['request_data'] as Map?)?.cast<String, dynamic>() ?? {});
    if (disabledAreaIds.isNotEmpty) {
      data['disabled_area_ids'] = disabledAreaIds;
    } else {
      data.remove('disabled_area_ids');
    }
    await _client.from('vendor_service_requests').update({
      'request_data': data,
    }).eq('id', requestId);
  }

  /// Updates availability status and message across multiple service request IDs
  /// (e.g. all services inside a category / subcategory node).
  Future<void> updateBatchAvailabilityStatus({
    required List<String> requestIds,
    required String status,
    String? message,
  }) async {
    for (final id in requestIds) {
      await updateAvailabilityStatus(
        requestId: id,
        status: status,
        message: message,
      );
    }
  }

  /// Saves location restrictions across multiple service request IDs.
  Future<void> saveBatchLocationRestrictions({
    required List<String> requestIds,
    required List<String> disabledAreaIds,
  }) async {
    for (final id in requestIds) {
      await saveServiceLocationRestrictions(
        requestId: id,
        disabledAreaIds: disabledAreaIds,
      );
    }
  }

  // ── Vendor-specific sort order persistence ──────────────────────────────────

  /// Persists the ordered list of vendor-owned subcategory node IDs (0-based)
  /// directly onto `vendor_catalog_nodes.sort_order`, scoped to [vendorId].
  Future<void> saveVendorCatalogNodesOrder({
    required String vendorId,
    required List<String> orderedNodeIds,
  }) async {
    for (int i = 0; i < orderedNodeIds.length; i++) {
      await _client
          .from('vendor_catalog_nodes')
          .update({'sort_order': i})
          .eq('id', orderedNodeIds[i])
          .eq('vendor_id', vendorId);
    }
  }

  /// Persists the ordered list of service request IDs (0-based) into
  /// `request_data['sort_order']` on each `vendor_service_requests` row.
  Future<void> saveServicesOrder({
    required List<String> orderedRequestIds,
  }) async {
    if (orderedRequestIds.isEmpty) return;
    final rows = await _client
        .from('vendor_service_requests')
        .select('id, request_data')
        .inFilter('id', orderedRequestIds);
    final dataById = <String, Map<String, dynamic>>{
      for (final r in (rows as List))
        (r as Map<String, dynamic>)['id'] as String: Map<String, dynamic>.from(
            (r['request_data'] as Map?)?.cast<String, dynamic>() ?? {}),
    };
    for (int i = 0; i < orderedRequestIds.length; i++) {
      final id = orderedRequestIds[i];
      final data = dataById[id] ?? <String, dynamic>{};
      data['sort_order'] = i;
      await _client
          .from('vendor_service_requests')
          .update({'request_data': data})
          .eq('id', id);
    }
  }

  /// Persists the ordered list of subcategory node IDs inside a DODO-clone tree.
  /// For vendor-owned nodes (`vendor_catalog_nodes`), updates `sort_order` directly.
  /// Also stores `node_sort_orders` map in `request_data` of [affectedServiceIds]
  /// so DODO-cloned subcategory folders preserve their vendor-specific order.
  Future<void> saveCatSubcategoriesOrder({
    required String vendorId,
    required List<({String id, bool isVendorNode})> orderedNodes,
    required List<String> affectedServiceIds,
  }) async {
    for (int i = 0; i < orderedNodes.length; i++) {
      final n = orderedNodes[i];
      if (n.isVendorNode) {
        await _client
            .from('vendor_catalog_nodes')
            .update({'sort_order': i})
            .eq('id', n.id)
            .eq('vendor_id', vendorId);
      }
    }
    if (affectedServiceIds.isEmpty) return;
    final rows = await _client
        .from('vendor_service_requests')
        .select('id, request_data')
        .inFilter('id', affectedServiceIds);
    for (final r in (rows as List)) {
      final row = r as Map<String, dynamic>;
      final id = row['id'] as String;
      final data = Map<String, dynamic>.from(
          (row['request_data'] as Map?)?.cast<String, dynamic>() ?? {});
      final nodeMap = Map<String, dynamic>.from(
          (data['node_sort_orders'] as Map?)?.cast<String, dynamic>() ?? {});
      for (int i = 0; i < orderedNodes.length; i++) {
        nodeMap[orderedNodes[i].id] = i;
      }
      data['node_sort_orders'] = nodeMap;
      await _client
          .from('vendor_service_requests')
          .update({'request_data': data})
          .eq('id', id);
    }
  }

  /// Directly updates the discount on a vendor_service_requests row.
  /// Discount is vendor-controlled — no admin approval needed.
  Future<void> updateServiceDiscount({
    required String requestId,
    required String discountType,
    required double discountValue,
  }) async {
    await _client.from('vendor_service_requests').update({
      'discount_type': discountType,
      'discount_value': discountType == 'none' ? 0 : discountValue,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }).eq('id', requestId);
  }

  /// Submits (or upserts) a pending config_change request for one config module.
  /// One pending request is kept per (parent_service_id, module) pair.
  Future<void> submitConfigChangeRequest({
    required String vendorId,
    required String parentRequestId,
    required String serviceName,
    required String module,
    required Map<String, dynamic> config,
  }) async {
    final existing = await _client
        .from('vendor_service_requests')
        .select('id')
        .eq('parent_request_id', parentRequestId)
        .eq('request_type', 'config_change')
        .eq('status', 'pending')
        .filter('request_data->>module', 'eq', module)
        .maybeSingle();

    if (existing != null) {
      await _client.from('vendor_service_requests').update({
        'request_data': {'module': module, 'config': config},
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('id', existing['id'] as String);
    } else {
      await _client.from('vendor_service_requests').insert({
        'vendor_id': vendorId,
        'service_name': serviceName,
        'request_type': 'config_change',
        'parent_request_id': parentRequestId,
        'status': 'pending',
        'request_data': {'module': module, 'config': config},
      });
    }
  }

  /// Returns the pending config_change request_data for a module, or null if none.
  Future<Map<String, dynamic>?> fetchPendingConfigChange({
    required String parentRequestId,
    required String module,
  }) async {
    final row = await _client
        .from('vendor_service_requests')
        .select('request_data')
        .eq('parent_request_id', parentRequestId)
        .eq('request_type', 'config_change')
        .eq('status', 'pending')
        .filter('request_data->>module', 'eq', module)
        .maybeSingle();
    if (row == null) return null;
    return (row['request_data'] as Map?)?.cast<String, dynamic>();
  }

  /// Submits a pending disable_request for a service.
  /// Only one pending disable_request is kept per service.
  Future<void> submitDisableRequest({
    required String vendorId,
    required String parentRequestId,
    required String serviceName,
    required bool targetActive,
  }) async {
    final existing = await _client
        .from('vendor_service_requests')
        .select('id')
        .eq('parent_request_id', parentRequestId)
        .eq('request_type', 'disable_request')
        .eq('status', 'pending')
        .maybeSingle();

    if (existing != null) {
      await _client.from('vendor_service_requests').update({
        'request_data': {'target_active': targetActive},
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('id', existing['id'] as String);
    } else {
      await _client.from('vendor_service_requests').insert({
        'vendor_id': vendorId,
        'service_name': serviceName,
        'request_type': 'disable_request',
        'parent_request_id': parentRequestId,
        'status': 'pending',
        'request_data': {'target_active': targetActive},
      });
    }
  }

  /// Submits a calendar_override request for admin approval.
  Future<void> submitCalendarOverrideRequest({
    required String vendorId,
    required String serviceName,
    required String startDate,
    required String endDate,
    required bool isFullDay,
    required bool isAvailable,
    String? reason,
  }) async {
    await _client.from('vendor_service_requests').insert({
      'vendor_id': vendorId,
      'service_name': serviceName,
      'request_type': 'calendar_override',
      'status': 'pending',
      'request_data': {
        'start_date': startDate,
        'end_date': endDate,
        'is_full_day': isFullDay,
        'is_available': isAvailable,
        if (reason != null && reason.isNotEmpty) 'reason': reason,
      },
    });
  }

  /// Returns all pending calendar_override requests for a vendor.
  Future<List<Map<String, dynamic>>> fetchCalendarOverrideRequests(
      String vendorId) async {
    final rows = await _client
        .from('vendor_service_requests')
        .select('id, status, request_data, rejection_reason, created_at')
        .eq('vendor_id', vendorId)
        .eq('request_type', 'calendar_override')
        .order('created_at', ascending: false);
    return (rows as List).cast<Map<String, dynamic>>();
  }
}
