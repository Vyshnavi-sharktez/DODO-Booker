import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../models/addon_model.dart';
import '../../../models/service_attribute_model.dart';
import '../../home/services/home_providers.dart';
import '../../vendor_custom_service/models/vendor_custom_service_model.dart';
import '../models/vcs_category_model.dart';
import '../models/vcs_vendor_model.dart';

/// Lightweight catalog node used to derive ancestor hierarchy in the customer app.
class VcsTreeNode {
  const VcsTreeNode({
    required this.id,
    required this.name,
    this.parentId,
    this.catalogParentId,
    this.imageUrl,
    this.sortOrder = 0,
  });
  final String id;
  final String name;
  final String? parentId;
  final String? catalogParentId;
  final String? imageUrl;
  final int sortOrder;
}

/// Vendor-owned catalog node tree for a specific vendor.
/// Used by vendor_detail_screen when a service has vendor_node_id set.
final vendorNodeTreeProvider =
    FutureProvider.family<Map<String, VcsTreeNode>, String>((ref, vendorId) async {
  final data = await Supabase.instance.client
      .rpc('get_vendor_catalog_tree', params: {'p_vendor_id': vendorId});
  return {
    for (final row in (data as List))
      (row['id'] as String): VcsTreeNode(
        id: row['id'] as String,
        name: row['name'] as String,
        parentId: row['parent_id'] as String?,
        catalogParentId: row['catalog_parent_id'] as String?,
        sortOrder: (row['sort_order'] as num?)?.toInt() ?? 0,
      ),
  };
});

/// Full catalog tree as id→node map. Used by vendor detail screen to group
/// services under their DODO catalog hierarchy.
final vcsCatalogTreeProvider = FutureProvider<Map<String, VcsTreeNode>>(
  (ref) async {
    final data = await Supabase.instance.client.rpc('get_catalog_tree_for_vendor');
    return {
      for (final row in (data as List))
        (row['id'] as String): VcsTreeNode(
          id: row['id'] as String,
          name: row['name'] as String,
          parentId: row['parent_id'] as String?,
          imageUrl: row['image_url'] as String?,
          sortOrder: (row['sort_order'] as num?)?.toInt() ?? 0,
        ),
    };
  },
);

// ── Category tiles — realtime: re-fetches RPC on any vendor_service_requests change ──

final vcsCategoriesProvider =
    StreamProvider<List<VcsCategoryModel>>((ref) {
  final location = ref.watch(selectedLocationProvider);
  final client = Supabase.instance.client;
  final controller = StreamController<List<VcsCategoryModel>>();

  Future<void> fetch() async {
    try {
      final data = await client.rpc(
        'get_vcs_categories',
        params: {
          if (location != null) 'p_lat': location.lat,
          if (location != null) 'p_lng': location.lng,
          if (location != null) 'p_radius_km': location.radiusKm,
        },
      );
      if (!controller.isClosed) {
        controller.add((data as List)
            .map((e) => VcsCategoryModel.fromMap(e as Map<String, dynamic>))
            .toList());
      }
    } catch (e, st) {
      // ignore: avoid_print
      print('[vcsCategoriesProvider] fetch error: $e\n$st');
      if (!controller.isClosed) controller.add([]);
    }
  }

  fetch();

  final channel = client
      .channel('vcs-categories-watch')
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'vendor_service_requests',
        callback: (_) => fetch(),
      )
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'vendor_catalog_nodes',
        callback: (_) => fetch(),
      )
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'vendor_categories',
        callback: (_) => fetch(),
      )
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'vcs_global_categories',
        callback: (_) => fetch(),
      )
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'catalog_nodes',
        callback: (_) => fetch(),
      )
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'vendor_serving_area_assignments',
        callback: (_) => fetch(),
      )
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'service_availability_areas',
        callback: (_) => fetch(),
      )
      .onPostgresChanges(
        event: PostgresChangeEvent.update,
        schema: 'public',
        table: 'vendors',
        callback: (_) => fetch(),
      )
      .subscribe();

  ref.onDispose(() {
    controller.close();
    client.removeChannel(channel);
  });

  return controller.stream;
});

// ── Vendor list for a category — realtime: re-fetches on vendor_service_requests change ──

final vcsVendorsProvider = StreamProvider.family<List<VcsVendorModel>, String>(
  (ref, categoryId) {
    final location = ref.watch(selectedLocationProvider);
    final client = Supabase.instance.client;
    final controller = StreamController<List<VcsVendorModel>>();

    Future<void> fetch() async {
      try {
        final data = await client.rpc(
          'get_vcs_vendors',
          params: {
            'p_category_id': categoryId,
            if (location != null) 'p_lat': location.lat,
            if (location != null) 'p_lng': location.lng,
            if (location != null) 'p_radius_km': location.radiusKm,
          },
        );
        final seenIds = <String>{};
        if (!controller.isClosed) {
          controller.add((data as List)
              .map((e) => VcsVendorModel.fromMap(e as Map<String, dynamic>))
              .where((v) => seenIds.add(v.id))
              .toList());
        }
      } catch (_) {
        if (!controller.isClosed) controller.add([]);
      }
    }

    fetch();

    final channel = client
        .channel('vcs-vendors-$categoryId')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'vendor_service_requests',
          callback: (_) => fetch(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'vendor_catalog_nodes',
          callback: (_) => fetch(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'vendor_categories',
          callback: (_) => fetch(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'vendor_serving_area_assignments',
          callback: (_) => fetch(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'service_availability_areas',
          callback: (_) => fetch(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'vendors',
          callback: (_) => fetch(),
        )
        .subscribe();

    ref.onDispose(() {
      controller.close();
      client.removeChannel(channel);
    });

    return controller.stream;
  },
);

// ── All vendors that have custom services — realtime: re-fetches on vendor_service_requests change ──

final allVcsVendorsProvider = StreamProvider<List<VcsVendorModel>>(
  (ref) {
    final location = ref.watch(selectedLocationProvider);
    final client = Supabase.instance.client;
    final controller = StreamController<List<VcsVendorModel>>();

    Future<void> fetch() async {
      try {
        // 1. Try calling get_vcs_vendors with p_category_id = null.
        try {
          final directData = await client.rpc(
            'get_vcs_vendors',
            params: {
              'p_category_id': null,
              if (location != null) 'p_lat': location.lat,
              if (location != null) 'p_lng': location.lng,
              if (location != null) 'p_radius_km': location.radiusKm,
            },
          );
          final directList = (directData as List)
              .map((e) => VcsVendorModel.fromMap(e as Map<String, dynamic>))
              .toList();
          if (directList.isNotEmpty) {
            if (!controller.isClosed) controller.add(directList);
            return;
          }
        } catch (_) {
          // Fallback below if RPC requires non-null p_category_id
        }

        // 2. Fallback: aggregate across all categories.
        final catData = await client.rpc('get_vcs_categories');
        final categories = (catData as List)
            .map((e) => VcsCategoryModel.fromMap(e as Map<String, dynamic>))
            .toList();

        if (categories.isEmpty) {
          if (!controller.isClosed) controller.add([]);
          return;
        }

        final perCategoryLists = await Future.wait(
          categories.map((cat) async {
            final data = await client.rpc(
              'get_vcs_vendors',
              params: {
                'p_category_id': cat.id,
                if (location != null) 'p_lat': location.lat,
                if (location != null) 'p_lng': location.lng,
                if (location != null) 'p_radius_km': location.radiusKm,
              },
            );
            return (data as List)
                .map((e) => VcsVendorModel.fromMap(e as Map<String, dynamic>))
                .toList();
          }),
        );

        final Map<String, VcsVendorModel> merged = {};
        for (final list in perCategoryLists) {
          for (final v in list) {
            final existing = merged[v.id];
            if (existing == null) {
              merged[v.id] = v;
            } else {
              merged[v.id] = VcsVendorModel(
                id: existing.id,
                businessName: existing.businessName,
                rating: existing.rating ?? v.rating,
                profileImageUrl: existing.profileImageUrl ?? v.profileImageUrl,
                isOnline: existing.isOnline || v.isOnline,
                serviceCount: existing.serviceCount + v.serviceCount,
                city: existing.city ?? v.city,
                totalReviews: existing.totalReviews > 0
                    ? existing.totalReviews
                    : v.totalReviews,
              );
            }
          }
        }

        final result = merged.values.toList()
          ..sort((a, b) {
            final rA = a.rating ?? -1;
            final rB = b.rating ?? -1;
            final cmp = rB.compareTo(rA);
            if (cmp != 0) return cmp;
            return a.businessName.toLowerCase().compareTo(
                  b.businessName.toLowerCase(),
                );
          });
        if (!controller.isClosed) controller.add(result);
      } catch (_) {
        if (!controller.isClosed) controller.add([]);
      }
    }

    fetch();

    final channel = client
        .channel('vcs-all-vendors-watch')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'vendor_service_requests',
          callback: (_) => fetch(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'vendor_catalog_nodes',
          callback: (_) => fetch(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'vendor_categories',
          callback: (_) => fetch(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'vendor_serving_area_assignments',
          callback: (_) => fetch(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'service_availability_areas',
          callback: (_) => fetch(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'vendors',
          callback: (_) => fetch(),
        )
        .subscribe();

    ref.onDispose(() {
      controller.close();
      client.removeChannel(channel);
    });

    return controller.stream;
  },
);

// ── Services for vendor detail — realtime: re-fetches on vendor_service_requests change ──

final vendorVcsProvider = StreamProvider.family<
    List<VendorCustomServiceModel>, ({String vendorId, String? categoryId})>(
  (ref, args) {
    final client = Supabase.instance.client;
    final controller = StreamController<List<VendorCustomServiceModel>>();

    Future<void> fetch() async {
      try {
        final data = await client.rpc(
          'get_vendor_vcs',
          params: {
            'p_vendor_id': args.vendorId,
            if (args.categoryId != null) 'p_category_id': args.categoryId,
          },
        );
        final rawList = (data as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        if (rawList.isNotEmpty) {
          try {
            final ids = rawList.map((m) => m['id'] as String).toList();
            final reqRows = await client
                .from('vendor_service_requests')
                .select('id, request_data')
                .inFilter('id', ids);
            final reqMap = <String, Map<String, dynamic>>{
              for (final r in (reqRows as List))
                (r as Map<String, dynamic>)['id'] as String:
                    (r['request_data'] as Map?)?.cast<String, dynamic>() ??
                        const {},
            };
            for (final m in rawList) {
              final rd = reqMap[m['id'] as String];
              if (rd != null) {
                if (rd['sort_order'] is num) {
                  m['sort_order'] = (rd['sort_order'] as num).toInt();
                }
                if (rd['node_sort_orders'] is Map) {
                  m['node_sort_orders'] = rd['node_sort_orders'];
                }
              }
            }
          } catch (e) {
            // ignore: avoid_print
            print('[vendorVcsProvider] sort_order merge error for ${args.vendorId}: $e');
          }
        }
        if (!controller.isClosed) {
          controller.add(rawList
              .map((e) => VendorCustomServiceModel.fromMap(e))
              .toList());
        }
      } catch (e, st) {
        // ignore: avoid_print
        print('[vendorVcsProvider] error for vendor ${args.vendorId}: $e\n$st');
        if (!controller.isClosed) controller.add([]);
      }
    }

    fetch();

    final channelKey =
        'vendor-vcs-${args.vendorId}-${args.categoryId ?? "all"}';
    final channel = client
        .channel(channelKey)
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'vendor_service_requests',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'vendor_id',
            value: args.vendorId,
          ),
          callback: (_) {
            ref.invalidate(vendorNodeTreeProvider(args.vendorId));
            fetch();
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'vendor_catalog_nodes',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'vendor_id',
            value: args.vendorId,
          ),
          callback: (_) {
            ref.invalidate(vendorNodeTreeProvider(args.vendorId));
            fetch();
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'vendor_categories',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'vendor_id',
            value: args.vendorId,
          ),
          callback: (_) {
            ref.invalidate(vendorNodeTreeProvider(args.vendorId));
            fetch();
          },
        )
        .subscribe();

    ref.onDispose(() {
      controller.close();
      client.removeChannel(channel);
    });

    return controller.stream;
  },
);

// ── Category Filter Data (Services root categories, Discounts & Price Range) ─

class VcsServiceFilterEntry {
  const VcsServiceFilterEntry({
    required this.serviceId,
    required this.vendorId,
    this.rootCategoryName,
    required this.effectivePrice,
    this.originalPrice,
    required this.discountPercent,
  });

  final String serviceId;
  final String vendorId;
  final String? rootCategoryName;
  final double effectivePrice;
  final double? originalPrice;
  final double discountPercent;

  bool get hasDiscount =>
      originalPrice != null &&
      originalPrice! > 0 &&
      originalPrice! > effectivePrice &&
      discountPercent > 0;
}

class VcsCategoryFilterData {
  const VcsCategoryFilterData({
    required this.rootCategoriesMap,
    required this.vendorEntries,
    this.minPrice,
    this.maxPrice,
  });

  /// `Map<rootCategoryName, Set<vendorId>>`
  final Map<String, Set<String>> rootCategoriesMap;

  /// `Map<vendorId, List<VcsServiceFilterEntry>>`
  final Map<String, List<VcsServiceFilterEntry>> vendorEntries;

  /// Minimum effective service price across all vendors in this category
  final double? minPrice;

  /// Maximum effective service price across all vendors in this category
  final double? maxPrice;
}

final vcsCategoryFilterDataProvider =
    FutureProvider.family<VcsCategoryFilterData, String>(
  (ref, categoryId) async {
    final vendors = await ref.watch(vcsVendorsProvider(categoryId).future);
    if (vendors.isEmpty) {
      return const VcsCategoryFilterData(
        rootCategoriesMap: <String, Set<String>>{},
        vendorEntries: <String, List<VcsServiceFilterEntry>>{},
      );
    }

    final servicesPerVendor = await Future.wait(
      vendors.map(
        (v) => ref.watch(
          vendorVcsProvider((vendorId: v.id, categoryId: null)).future,
        ),
      ),
    );

    // Collect service IDs that have duration/variant attribute options
    final serviceIdsWithOptions = <String>{};
    for (final services in servicesPerVendor) {
      for (final s in services) {
        if (s.optionsCount > 0) {
          serviceIdsWithOptions.add(s.id);
        }
      }
    }

    final optionsByServiceId = <String, List<ServiceAttributeOptionModel>>{};
    if (serviceIdsWithOptions.isNotEmpty) {
      try {
        final attrRows = await Supabase.instance.client
            .from('service_attributes')
            .select(
              'custom_service_id, service_attribute_options(id, attribute_id, option_name, price_adjustment, discount_type, discount_value)',
            )
            .inFilter('custom_service_id', serviceIdsWithOptions.toList());
        for (final row in (attrRows as List)) {
          final map = row as Map<String, dynamic>;
          final customServiceId = map['custom_service_id']?.toString();
          if (customServiceId == null) continue;
          final rawOpts =
              map['service_attribute_options'] as List<dynamic>? ?? const [];
          for (final o in rawOpts) {
            final opt =
                ServiceAttributeOptionModel.fromJson(o as Map<String, dynamic>);
            optionsByServiceId.putIfAbsent(customServiceId, () => []).add(opt);
          }
        }
      } catch (e) {
        // ignore: avoid_print
        print('[vcsCategoryFilterDataProvider] attribute query error: $e');
      }
    }

    final canonicalNames = <String, String>{};
    final rootCategoriesRaw = <String, Set<String>>{};
    final vendorEntries = <String, List<VcsServiceFilterEntry>>{};
    double? minPrice;
    double? maxPrice;

    void recordPrice(double price) {
      if (price < 0 || price.isNaN || price.isInfinite) return;
      minPrice = minPrice == null ? price : math.min(minPrice!, price);
      maxPrice = maxPrice == null ? price : math.max(maxPrice!, price);
    }

    for (var i = 0; i < vendors.length; i++) {
      final vendorId = vendors[i].id;
      final services = servicesPerVendor[i];
      final entries = <VcsServiceFilterEntry>[];

      for (final s in services) {
        String? displayCat;
        // Always use the vendor_categories root name for filter chips so
        // subcategory node names (e.g. "testsubclean") don't appear separately.
        final rawCat = (s.vendorRootCategoryName ?? s.categoryName)?.trim();
        if (rawCat != null && rawCat.isNotEmpty) {
          final norm = rawCat.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
          displayCat = canonicalNames.putIfAbsent(norm, () => rawCat);
          rootCategoriesRaw
              .putIfAbsent(displayCat, () => <String>{})
              .add(vendorId);
        }

        final opts = optionsByServiceId[s.id];
        if (opts != null && opts.isNotEmpty) {
          for (final opt in opts) {
            final orig = opt.priceAdjustment;
            final isDisc = opt.discountType != 'none' &&
                opt.discountValue > 0 &&
                orig > 0 &&
                orig > opt.finalPrice;
            final eff = isDisc ? opt.finalPrice : orig;
            final discPct = isDisc ? ((orig - eff) / orig) * 100.0 : 0.0;
            entries.add(
              VcsServiceFilterEntry(
                serviceId: s.id,
                vendorId: vendorId,
                rootCategoryName: displayCat,
                effectivePrice: eff,
                originalPrice: isDisc ? orig : null,
                discountPercent: discPct,
              ),
            );
            recordPrice(eff);
          }
        } else {
          final eff = s.activePrice;
          final orig = s.basePrice;
          final isDisc = s.discountType != 'none' &&
              orig != null &&
              orig > 0 &&
              orig > eff;
          final discPct = isDisc ? ((orig - eff) / orig) * 100.0 : 0.0;
          entries.add(
            VcsServiceFilterEntry(
              serviceId: s.id,
              vendorId: vendorId,
              rootCategoryName: displayCat,
              effectivePrice: eff,
              originalPrice: isDisc ? orig : null,
              discountPercent: discPct,
            ),
          );
          recordPrice(eff);
        }
      }

      vendorEntries[vendorId] = entries;
    }

    final sortedKeys = rootCategoriesRaw.keys.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

    final rootCategoriesMap = <String, Set<String>>{
      for (final k in sortedKeys) k: rootCategoriesRaw[k]!,
    };

    return VcsCategoryFilterData(
      rootCategoriesMap: rootCategoriesMap,
      vendorEntries: vendorEntries,
      minPrice: minPrice?.floorToDouble(),
      maxPrice: maxPrice?.ceilToDouble(),
    );
  },
);

// ── Shared root categories per vendor for a category ("Services" filter) ──────
// Returns Map<rootCategoryName, Set<vendorId>> for sidebar filter checkboxes.

final vcsVendorServiceNamesProvider =
    FutureProvider.family<Map<String, Set<String>>, String>(
  (ref, categoryId) async {
    final filterData =
        await ref.watch(vcsCategoryFilterDataProvider(categoryId).future);
    return filterData.rootCategoriesMap;
  },
);

// ── All categories for a vendor (derived from vendorVcsProvider) ──────────────

final vendorVcsCategoryListProvider = FutureProvider.family<
    List<({String id, String name})>, String>(
  (ref, vendorId) async {
    final services = await ref
        .watch(vendorVcsProvider((vendorId: vendorId, categoryId: null)).future);
    final seen = <String>{};
    final cats = <({String id, String name})>[];
    for (final s in services) {
      if (s.vendorCategoryId != null && seen.add(s.vendorCategoryId!)) {
        cats.add((id: s.vendorCategoryId!, name: s.categoryName ?? s.vendorCategoryId!));
      }
    }
    return cats;
  },
);

// ── Add-ons for a VCS service — realtime ──────────────────────────────────────

final vendorServiceAddonsProvider =
    StreamProvider.autoDispose.family<List<AddOnModel>, String>(
  (ref, serviceId) {
    final client = Supabase.instance.client;
    final controller = StreamController<List<AddOnModel>>();

    Future<void> fetch() async {
      try {
        final data = await client
            .from('vendor_service_addons')
            .select()
            .eq('custom_service_id', serviceId)
            .eq('is_active', true)
            .order('sort_order');
        if (!controller.isClosed) {
          controller.add((data as List)
              .map((e) => AddOnModel.fromJson({
                    ...(e as Map<String, dynamic>),
                    'is_global': false,
                    'discount_type': (e['discount_type'] as String?) ?? 'none',
                    'discount_value': (e['discount_value'] as num?)?.toDouble() ?? 0.0,
                  }))
              .toList());
        }
      } catch (_) {
        if (!controller.isClosed) controller.add([]);
      }
    }

    fetch();

    final channel = client
        .channel('vcs-addons-$serviceId')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'vendor_service_addons',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'custom_service_id',
            value: serviceId,
          ),
          callback: (_) => fetch(),
        )
        .subscribe();

    ref.onDispose(() {
      controller.close();
      client.removeChannel(channel);
    });

    return controller.stream;
  },
);

// ── Selected VCS addon IDs per service (UI state, autoDispose) ────────────────

final vcsSelectedAddonIdsProvider =
    StateProvider.autoDispose.family<Set<String>, String>(
  (ref, serviceId) => {},
);

// ── Vendor business name fallback by vendorId ─────────────────────────────────

final vendorBusinessNameProvider =
    FutureProvider.autoDispose.family<String, String>((ref, vendorId) async {
  final data = await Supabase.instance.client
      .from('vendors')
      .select('business_name')
      .eq('id', vendorId)
      .maybeSingle();
  return (data?['business_name'] as String?) ?? '';
});
