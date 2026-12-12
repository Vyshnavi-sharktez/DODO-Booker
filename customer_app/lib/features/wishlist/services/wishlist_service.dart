import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/wishlist_item_model.dart';
import '../../vendor_custom_service/models/vendor_custom_service_model.dart';

class WishlistService {
  static const _phoneKey = 'dodo_auth_phone';
  final _client = Supabase.instance.client;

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

  Future<Set<String>> fetchWishlistedIds() async {
    final customerId = await _getCustomerId();
    final data = await _client
        .from('wishlists')
        .select('service_id, vcs_service_id')
        .eq('customer_id', customerId);
    final rows = data as List;
    final ids = <String>{};
    for (final r in rows) {
      final sid = r['service_id'] as String?;
      final vid = r['vcs_service_id'] as String?;
      if (sid != null) ids.add(sid);
      if (vid != null) ids.add(vid);
    }
    return ids;
  }

  Future<List<WishlistItemModel>> fetchWishlist() async {
    final customerId = await _getCustomerId();
    debugPrint('[DODO][Wishlist] Loading wishlist for customer_id=$customerId');

    final wishlistRows = (await _client
        .from('wishlists')
        .select('id, customer_id, service_id, node_id, vcs_service_id, vendor_id, vendor_name, item_type, created_at')
        .eq('customer_id', customerId)
        .order('created_at', ascending: false)) as List;

    if (wishlistRows.isEmpty) return [];

    final catalogRows = wishlistRows.where((r) => (r['item_type'] as String? ?? 'catalog') == 'catalog').toList();
    final vcsRows = wishlistRows.where((r) => (r['item_type'] as String?) == 'vcs').toList();

    final items = <WishlistItemModel>[];

    // ── Catalog items ─────────────────────────────────────────────────────────
    if (catalogRows.isNotEmpty) {
      final nodeIds = catalogRows
          .map((r) => ((r as Map)['node_id'] ?? r['service_id']) as String?)
          .where((id) => id != null)
          .cast<String>()
          .toList();

      final nodeRows = nodeIds.isEmpty
          ? <dynamic>[]
          : (await _client.from('catalog_nodes_view').select().inFilter('id', nodeIds)) as List;

      final nodeMap = <String, Map<String, dynamic>>{
        for (final n in nodeRows)
          (n as Map<String, dynamic>)['id'] as String: n,
      };

      for (final r in catalogRows) {
        final row = r as Map<String, dynamic>;
        final id = (row['node_id'] ?? row['service_id']) as String?;
        if (id == null || !nodeMap.containsKey(id)) continue;
        items.add(WishlistItemModel.fromNodeMap(
          id: row['id'] as String,
          customerId: row['customer_id'] as String,
          serviceId: id,
          createdAt: DateTime.parse(row['created_at'] as String),
          nodeData: nodeMap[id]!,
        ));
      }
    }

    // ── VCS items ─────────────────────────────────────────────────────────────
    if (vcsRows.isNotEmpty) {
      final vcsIds = vcsRows
          .map((r) => (r as Map)['vcs_service_id'] as String?)
          .where((id) => id != null)
          .cast<String>()
          .toList();

      if (vcsIds.isNotEmpty) {
        final vcsData = (await _client
            .from('vendor_service_requests')
            .select('*, vendors!inner(business_name, is_online, id)')
            .inFilter('id', vcsIds)
            .eq('status', 'completed')
            .eq('is_active', true)
            .neq('availability_status', 'hidden')) as List;

        final vcsMap = <String, Map<String, dynamic>>{
          for (final v in vcsData) (v as Map<String, dynamic>)['id'] as String: v,
        };

        for (final r in vcsRows) {
          final row = r as Map<String, dynamic>;
          final vcsId = row['vcs_service_id'] as String?;
          if (vcsId == null || !vcsMap.containsKey(vcsId)) continue;

          final vcsRow = vcsMap[vcsId]!;
          final vendorMap = vcsRow['vendors'] as Map<String, dynamic>?;
          final isOnline = vendorMap?['is_online'] as bool? ?? false;
          if (!isOnline) continue; // vendor offline — skip (will be cleaned by trigger too)

          final service = VendorCustomServiceModel.fromMap(vcsRow);
          items.add(WishlistItemModel.fromVcs(
            id: row['id'] as String,
            customerId: row['customer_id'] as String,
            vcsServiceId: vcsId,
            createdAt: DateTime.parse(row['created_at'] as String),
            vendorName: (row['vendor_name'] as String?) ?? service.vendorName,
            vcsService: service,
          ));
        }
      }
    }

    items.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return items;
  }

  Future<void> addToWishlist(String serviceId) async {
    final customerId = await _getCustomerId();
    try {
      await _client.from('wishlists').insert({
        'customer_id': customerId,
        'service_id': serviceId,
        'node_id': serviceId,
        'item_type': 'catalog',
      });
      debugPrint('[DODO][Wishlist] Catalog add success: $serviceId');
    } catch (e) {
      if (e is PostgrestException && e.code == '23505') return;
      rethrow;
    }
  }

  Future<void> addVcsToWishlist(VendorCustomServiceModel service) async {
    final customerId = await _getCustomerId();
    try {
      await _client.from('wishlists').insert({
        'customer_id': customerId,
        'vcs_service_id': service.id,
        'vendor_id': service.vendorId,
        'vendor_name': service.vendorName,
        'item_type': 'vcs',
      });
      debugPrint('[DODO][Wishlist] VCS add success: ${service.id}');
    } catch (e) {
      // 23505 = unique_violation — already wishlisted, ignore
      if (e is PostgrestException && e.code == '23505') return;
      rethrow;
    }
  }

  Future<void> removeFromWishlist(String serviceId) async {
    final customerId = await _getCustomerId();
    // Try catalog first, then VCS
    await _client
        .from('wishlists')
        .delete()
        .eq('customer_id', customerId)
        .or('service_id.eq.$serviceId,vcs_service_id.eq.$serviceId');
    debugPrint('[DODO][Wishlist] Remove success: $serviceId');
  }
}
