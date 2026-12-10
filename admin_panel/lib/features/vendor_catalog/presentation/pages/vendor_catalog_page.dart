import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../service_availability_areas/data/service_availability_areas_repository.dart';
import '../../../service_availability_areas/domain/models/service_availability_area.dart';
import '../../../vendor_service_requests/data/vendor_service_requests_repository.dart';
import '../../../vendor_service_requests/domain/models/vendor_service_request.dart';
import '../../../vendor_service_requests/presentation/widgets/service_request_detail_dialog.dart';
import '../widgets/admin_create_service_dialog.dart';
import '../widgets/admin_dodo_services_sheet.dart';
import '../widgets/admin_vendor_availability_dialog.dart';
import '../widgets/custom_service_config_dialog.dart';
import '../widgets/custom_service_edit_dialog.dart';

// ── Tree Models ───────────────────────────────────────────────────────────────

class _VcnNode {
  final String id;
  final String name;
  final String? parentId;
  final String? catalogParentId;
  final int sortOrder;
  final bool isShared;

  const _VcnNode({
    required this.id,
    required this.name,
    this.parentId,
    this.catalogParentId,
    this.sortOrder = 0,
    this.isShared = false,
  });
}

class _CatNode {
  _CatNode(
    this.id,
    this.name, {
    this.isVendorNode = false,
    this.sortOrder = 0,
  });
  final String id;
  final String name;
  final bool isVendorNode;
  int sortOrder;
  final Map<String, _CatNode> children = {};
  final List<VendorServiceRequest> services = [];
}

List<({String id, String name})> _catalogPath(
  String? nodeId,
  Map<String, AdminCatalogNode> byId,
) {
  if (nodeId == null) return [];
  final path = <({String id, String name})>[];
  String? cur = nodeId;
  for (int i = 0; i < 20 && cur != null; i++) {
    final n = byId[cur];
    if (n == null) break;
    path.insert(0, (id: n.id, name: n.name));
    cur = n.parentId;
  }
  return path;
}

_CatNode _buildCatalogGroupTree(
  List<VendorServiceRequest> cloneServices,
  List<VendorServiceRequest> vendorNodeServices,
  Map<String, AdminCatalogNode> catalogById,
  List<_VcnNode> dodoLinkedNodes,
) {
  final root = _CatNode('__root__', '__root__');
  final nodeById = <String, _CatNode>{'__root__': root};

  // 1. Place DODO clone services using their catalog_node ancestor path.
  for (final svc in cloneServices) {
    final path = _catalogPath(svc.sourceCatalogNodeId, catalogById);
    var node = root;
    for (final p in path) {
      node = node.children.putIfAbsent(p.id, () {
        final n = _CatNode(p.id, p.name);
        nodeById[p.id] = n;
        return n;
      });
    }
    node.services.add(svc);
  }

  // 2. Inject vendor_catalog_nodes using their parent_id chain.
  final vcnByParent = <String?, List<_VcnNode>>{};
  for (final vcn in dodoLinkedNodes) {
    vcnByParent.putIfAbsent(vcn.parentId, () => []).add(vcn);
  }
  for (final vcn in vcnByParent[null] ?? []) {
    final n = _CatNode(
      vcn.id,
      vcn.name,
      isVendorNode: true,
      sortOrder: vcn.sortOrder,
    );
    if (vcn.catalogParentId != null &&
        nodeById.containsKey(vcn.catalogParentId!)) {
      nodeById[vcn.catalogParentId!]!.children[vcn.id] = n;
    } else {
      root.children[vcn.id] = n;
    }
    nodeById[vcn.id] = n;
  }
  bool changed = true;
  while (changed) {
    changed = false;
    for (final entry in vcnByParent.entries) {
      if (entry.key == null) continue;
      final parent = nodeById[entry.key!];
      if (parent == null) continue;
      for (final vcn in entry.value) {
        if (!nodeById.containsKey(vcn.id)) {
          final n = _CatNode(
            vcn.id,
            vcn.name,
            isVendorNode: true,
            sortOrder: vcn.sortOrder,
          );
          parent.children[vcn.id] = n;
          nodeById[vcn.id] = n;
          changed = true;
        }
      }
    }
  }

  // 3. Place services under their vendor_catalog_node.
  for (final svc in vendorNodeServices) {
    if (svc.vendorNodeId != null) {
      nodeById[svc.vendorNodeId!]?.services.add(svc);
    }
  }

  // 4. Apply persisted DODO-node sort orders and sort services by sortOrder.
  final persistedNodeOrders = <String, int>{};
  for (final svc in [...cloneServices, ...vendorNodeServices]) {
    persistedNodeOrders.addAll(svc.nodeSortOrders);
  }
  for (final n in nodeById.values) {
    if (!n.isVendorNode && persistedNodeOrders.containsKey(n.id)) {
      n.sortOrder = persistedNodeOrders[n.id]!;
    }
    n.services.sort((a, b) {
      final so = a.sortOrder.compareTo(b.sortOrder);
      return so != 0
          ? so
          : a.serviceName.toLowerCase().compareTo(b.serviceName.toLowerCase());
    });
  }

  return root;
}

// ── Providers ─────────────────────────────────────────────────────────────────

final _vendorListProvider =
    FutureProvider<List<Map<String, dynamic>>>((ref) async {
  final data = await Supabase.instance.client
      .from('vendors')
      .select('id, business_name')
      .eq('is_active', true)
      .order('business_name');
  return List<Map<String, dynamic>>.from(data as List);
});

final _selectedVendorIdProvider = StateProvider<String?>((ref) => null);

final _catalogTreeForAdminVendorProvider =
    FutureProvider<List<AdminCatalogNode>>((ref) async {
  final data =
      await Supabase.instance.client.rpc('get_catalog_tree_for_vendor');
  return List<Map<String, dynamic>>.from(data as List)
      .map(AdminCatalogNode.fromMap)
      .toList();
});

final _vendorOwnNodesProvider =
    FutureProvider.autoDispose.family<List<_VcnNode>, String>((ref, vendorId) async {
  if (vendorId.isEmpty) return [];
  final data = await Supabase.instance.client.rpc(
    'get_vendor_catalog_tree',
    params: {'p_vendor_id': vendorId},
  );
  return List<Map<String, dynamic>>.from(data as List)
      .map((r) => _VcnNode(
            id: r['id'] as String,
            name: r['name'] as String,
            parentId: r['parent_id'] as String?,
            catalogParentId: r['catalog_parent_id'] as String?,
            sortOrder: (r['sort_order'] as num?)?.toInt() ?? 0,
            isShared: (r['is_shared'] as bool?) ?? false,
          ))
      .toList();
});

final _vendorCategoriesProvider = FutureProvider.autoDispose
    .family<List<Map<String, dynamic>>, String>((ref, vendorId) async {
  if (vendorId.isEmpty) return [];
  final data = await Supabase.instance.client
      .from('vendor_categories')
      .select('id, name, is_placeholder')
      .eq('vendor_id', vendorId)
      .order('name');
  return List<Map<String, dynamic>>.from(data as List);
});

final _vendorSubscriptionLimitProvider =
    FutureProvider.autoDispose.family<int?, String>((ref, vendorId) async {
  if (vendorId.isEmpty) return null;
  final data = await Supabase.instance.client
      .from('vendor_subscriptions')
      .select(
          'id, status, subscription_permissions, subscription_plans(id, name, permissions)')
      .eq('vendor_id', vendorId)
      .isFilter('catalog_node_id', null)
      .eq('status', 'active')
      .order('created_at', ascending: false)
      .limit(1)
      .maybeSingle();
  if (data == null) return null;
  final snapshotPerms =
      data['subscription_permissions'] as Map<String, dynamic>?;
  final plan = data['subscription_plans'] as Map<String, dynamic>?;
  final perms =
      snapshotPerms ?? (plan?['permissions'] as Map<String, dynamic>?) ?? {};
  final v = perms['max_custom_services'];
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v);
  return null;
});

final _vendorRequestsStreamProvider = StreamProvider.autoDispose
    .family<List<VendorServiceRequest>, String>((ref, vendorId) {
  final client = Supabase.instance.client;
  final repo = VendorServiceRequestsRepository(client);
  final controller = StreamController<List<VendorServiceRequest>>();

  Future<void> fetch() async {
    try {
      final all = await repo.fetchByVendor(vendorId);
      if (!controller.isClosed) controller.add(all);
    } catch (_) {
      if (!controller.isClosed) controller.add([]);
    }
  }

  fetch();

  final channel = client
      .channel('admin-vendor-catalog-$vendorId')
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'vendor_service_requests',
        filter: PostgresChangeFilter(
          type: PostgresChangeFilterType.eq,
          column: 'vendor_id',
          value: vendorId,
        ),
        callback: (_) => fetch(),
      )
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'vendor_catalog_nodes',
        filter: PostgresChangeFilter(
          type: PostgresChangeFilterType.eq,
          column: 'vendor_id',
          value: vendorId,
        ),
        callback: (_) {
          ref.invalidate(_vendorOwnNodesProvider(vendorId));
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
          value: vendorId,
        ),
        callback: (_) {
          ref.invalidate(_vendorCategoriesProvider(vendorId));
          fetch();
        },
      )
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'vendor_subscriptions',
        filter: PostgresChangeFilter(
          type: PostgresChangeFilterType.eq,
          column: 'vendor_id',
          value: vendorId,
        ),
        callback: (_) {
          ref.invalidate(_vendorSubscriptionLimitProvider(vendorId));
        },
      )
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'subscription_plans',
        callback: (_) {
          ref.invalidate(_vendorSubscriptionLimitProvider(vendorId));
        },
      )
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'catalog_nodes',
        callback: (_) {
          ref.invalidate(_catalogTreeForAdminVendorProvider);
          fetch();
        },
      )
      .subscribe();

  ref.onDispose(() {
    controller.close();
    client.removeChannel(channel);
  });

  return controller.stream;
});

// ── Page ──────────────────────────────────────────────────────────────────────

class VendorCatalogPage extends ConsumerStatefulWidget {
  const VendorCatalogPage({super.key});

  @override
  ConsumerState<VendorCatalogPage> createState() => _VendorCatalogPageState();
}

class _VendorCatalogPageState extends ConsumerState<VendorCatalogPage> {
  final _searchCtrl = TextEditingController();
  String _vendorSearch = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vendorsAsync = ref.watch(_vendorListProvider);
    final selectedVendorId = ref.watch(_selectedVendorIdProvider);

    return Scaffold(
      backgroundColor: AppColors.background,
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Left Vendor picker ─────────────────────────────────────────────
          Container(
            width: 260,
            decoration: const BoxDecoration(
              color: AppColors.surface,
              border: Border(right: BorderSide(color: AppColors.border)),
            ),
            child: Column(
              children: [
                const _PanelHeader(title: 'Vendors'),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                  child: TextField(
                    controller: _searchCtrl,
                    decoration: InputDecoration(
                      hintText: 'Search vendors…',
                      prefixIcon: const Icon(Icons.search, size: 18),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: const BorderSide(color: AppColors.border),
                      ),
                    ),
                    onChanged: (v) => setState(() => _vendorSearch = v.trim()),
                  ),
                ),
                Expanded(
                  child: vendorsAsync.when(
                    loading: () =>
                        const Center(child: CircularProgressIndicator()),
                    error: (e, _) => Center(
                      child: Text('Error: $e',
                          style: const TextStyle(
                              color: AppColors.error, fontSize: 13)),
                    ),
                    data: (vendors) {
                      final filtered = _vendorSearch.isEmpty
                          ? vendors
                          : vendors
                              .where((v) => (v['business_name'] as String)
                                  .toLowerCase()
                                  .contains(_vendorSearch.toLowerCase()))
                              .toList();

                      if (filtered.isEmpty) {
                        return const Center(
                          child: Text('No vendors found',
                              style: TextStyle(
                                  color: AppColors.textSecondary,
                                  fontSize: 13)),
                        );
                      }

                      return ListView.builder(
                        itemCount: filtered.length,
                        itemBuilder: (_, i) {
                          final v = filtered[i];
                          final id = v['id'] as String;
                          final name = v['business_name'] as String;
                          final isSelected = id == selectedVendorId;

                          return ColoredBox(
                            color: isSelected
                                ? const Color(0xFF1E3A5F)
                                : Colors.transparent,
                            child: ListTile(
                              dense: true,
                              leading: CircleAvatar(
                                radius: 16,
                                backgroundColor: isSelected
                                    ? Colors.white.withValues(alpha: 0.2)
                                    : AppColors.border,
                                child: Text(
                                  name.isNotEmpty
                                      ? name[0].toUpperCase()
                                      : '?',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: isSelected
                                        ? Colors.white
                                        : AppColors.textSecondary,
                                  ),
                                ),
                              ),
                              title: Text(
                                name,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: isSelected
                                      ? FontWeight.w600
                                      : FontWeight.normal,
                                  color: isSelected
                                      ? Colors.white
                                      : AppColors.textPrimary,
                                ),
                              ),
                              onTap: () => ref
                                  .read(_selectedVendorIdProvider.notifier)
                                  .state = id,
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),

          // ── Center / Right Service Hierarchy Panel ─────────────────────────
          Expanded(
            child: selectedVendorId == null
                ? const _EmptySelection()
                : Builder(builder: (context) {
                    final vendorName = vendorsAsync.valueOrNull
                            ?.firstWhere(
                              (v) => v['id'] == selectedVendorId,
                              orElse: () => {'business_name': ''},
                            )['business_name'] as String? ??
                        '';
                    return _VendorServiceCenterPanel(
                      key: ValueKey(selectedVendorId),
                      vendorId: selectedVendorId,
                      vendorName: vendorName,
                    );
                  }),
          ),
        ],
      ),
    );
  }
}

// ── Center Panel (matches Vendor Panel -> Services -> My Services) ────────────

class _VendorServiceCenterPanel extends ConsumerStatefulWidget {
  const _VendorServiceCenterPanel({
    super.key,
    required this.vendorId,
    required this.vendorName,
  });

  final String vendorId;
  final String vendorName;

  @override
  ConsumerState<_VendorServiceCenterPanel> createState() =>
      _VendorServiceCenterPanelState();
}

class _VendorServiceCenterPanelState
    extends ConsumerState<_VendorServiceCenterPanel> {
  final TextEditingController _customSearchCtrl = TextEditingController();
  String _customSearch = '';

  @override
  void dispose() {
    _customSearchCtrl.dispose();
    super.dispose();
  }

  void _refreshAll() {
    ref.invalidate(_vendorRequestsStreamProvider(widget.vendorId));
    ref.invalidate(_vendorOwnNodesProvider(widget.vendorId));
    ref.invalidate(_vendorCategoriesProvider(widget.vendorId));
    ref.invalidate(_vendorSubscriptionLimitProvider(widget.vendorId));
  }

  Future<void> _openCreateServiceDialog({
    List<String> initialPathNames = const [],
    List<String?> initialPathIds = const [],
    String? sourceCatalogNodeId,
    String? vendorNodeId,
    String? vendorCategoryId,
  }) async {
    final allowed = await checkAndConfirmVendorSubscriptionLimit(
      context,
      vendorId: widget.vendorId,
      targetRootCategoryName:
          initialPathNames.isNotEmpty ? initialPathNames.first : null,
    );
    if (!allowed || !mounted) return;
    AdminCreateServiceDialog.show(
      context,
      vendorId: widget.vendorId,
      vendorName: widget.vendorName,
      initialPathNames: initialPathNames,
      initialPathIds: initialPathIds,
      sourceCatalogNodeId: sourceCatalogNodeId,
      vendorNodeId: vendorNodeId,
      vendorCategoryId: vendorCategoryId,
      limitOverrideConfirmed: true,
      onCreated: _refreshAll,
    );
  }

  void _showAvailableServicesSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => DraggableScrollableSheet(
        initialChildSize: 0.9,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        expand: false,
        builder: (_, __) => AdminDodoServicesPanel(
          vendorId: widget.vendorId,
          onChanged: _refreshAll,
          showCloseButton: true,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final limitAsync =
        ref.watch(_vendorSubscriptionLimitProvider(widget.vendorId));
    final allRequests =
        ref.watch(_vendorRequestsStreamProvider(widget.vendorId)).valueOrNull ??
            [];
    final customCount =
        allRequests.where((r) => r.isActiveCustomService).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Top bar
        Container(
          decoration: BoxDecoration(
            color: AppColors.surface,
            border: Border(
              bottom: BorderSide(
                color: AppColors.border.withValues(alpha: 0.8),
              ),
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              Text(
                customCount > 0 ? 'Services ($customCount)' : 'Services',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
              const Spacer(),
              OutlinedButton.icon(
                onPressed: () => _showAvailableServicesSheet(context),
                icon: const Icon(Icons.library_books_outlined, size: 15),
                label: const Text('Available Services',
                    style: TextStyle(fontSize: 13)),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.primary,
                  side: const BorderSide(color: AppColors.primary),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 200,
                height: 32,
                child: TextField(
                  controller: _customSearchCtrl,
                  onChanged: (v) => setState(() => _customSearch = v),
                  decoration: InputDecoration(
                    hintText: 'Search...',
                    prefixIcon: const Icon(Icons.search_rounded, size: 17),
                    suffixIcon: _customSearch.isNotEmpty
                        ? GestureDetector(
                            onTap: () {
                              _customSearchCtrl.clear();
                              setState(() => _customSearch = '');
                            },
                            child:
                                const Icon(Icons.close_rounded, size: 15),
                          )
                        : null,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                        vertical: 7, horizontal: 10),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: AppColors.border),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: AppColors.border),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),

        // Category limit banner
        _AdminVcsUsageBanner(
          vendorId: widget.vendorId,
          limit: limitAsync.valueOrNull,
        ),

        // Hierarchical Tree
        Expanded(
          child: _AdminVendorHierarchyTree(
            vendorId: widget.vendorId,
            searchQuery: _customSearch.trim(),
            onRefreshAll: _refreshAll,
            onAddService: ({required pathNames, required pathIds}) =>
                _openCreateServiceDialog(
              initialPathNames: pathNames,
              initialPathIds: pathIds,
            ),
            onBrowseAvailableServices: null,
            onAddServiceToCatalogNode: ({
              required sourceCatalogNodeId,
              required vendorNodeId,
              required vendorCategoryId,
              required pathNames,
            }) =>
                _openCreateServiceDialog(
              sourceCatalogNodeId: sourceCatalogNodeId,
              vendorNodeId: vendorNodeId,
              vendorCategoryId: vendorCategoryId,
              initialPathNames: pathNames,
            ),
          ),
        ),
      ],
    );
  }
}

// ── Category Limit Usage Banner ───────────────────────────────────────────────

class _AdminVcsUsageBanner extends ConsumerWidget {
  const _AdminVcsUsageBanner({
    required this.vendorId,
    required this.limit,
  });

  final String vendorId;
  final int? limit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (limit == null) {
      return Container(
        margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: const Color(0xFFFFF3E0),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFFE65100).withValues(alpha: 0.4)),
        ),
        child: const Row(
          children: [
            Icon(Icons.card_membership_outlined, size: 15, color: Color(0xFFE65100)),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'No active subscription — vendor cannot access custom services on the app.',
                style: TextStyle(fontSize: 13, color: Color(0xFFE65100)),
              ),
            ),
          ],
        ),
      );
    }
    final nodes =
        ref.watch(_vendorOwnNodesProvider(vendorId)).valueOrNull ?? [];
    final cats =
        ref.watch(_vendorCategoriesProvider(vendorId)).valueOrNull ?? [];
    final services =
        ref.watch(_vendorRequestsStreamProvider(vendorId)).valueOrNull ?? [];
    final activeCatIds = services
        .where((r) => r.vendorCategoryId != null && r.isActiveCustomService)
        .map((r) => r.vendorCategoryId!)
        .toSet();
    final rootCount =
        nodes.where((n) => n.parentId == null && !n.isShared).length +
            cats
                .where((c) =>
                    ((c['is_placeholder'] as bool?) != true) &&
                    activeCatIds.contains(c['id'] as String))
                .length;

    final remaining = (limit! - rootCount).clamp(0, limit!);
    final atLimit = rootCount >= limit!;
    final nearLimit = !atLimit && remaining <= 1;

    final Color fg;
    final Color bg;
    final IconData icon;
    if (atLimit) {
      fg = AppColors.error;
      bg = const Color(0xFFFDECEA);
      icon = Icons.block_rounded;
    } else if (nearLimit) {
      fg = const Color(0xFFE65100);
      bg = const Color(0xFFFFF3E0);
      icon = Icons.warning_amber_rounded;
    } else {
      fg = const Color(0xFF1D4ED8);
      bg = const Color(0xFFE8F0FE);
      icon = Icons.tune_rounded;
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: fg.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 15, color: fg),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              atLimit
                  ? 'Category limit reached — $rootCount of $limit used'
                  : '$rootCount of $limit categories used · $remaining remaining',
              style: TextStyle(
                fontSize: 13,
                color: fg,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Admin Vendor Hierarchy Tree ───────────────────────────────────────────────

class _AdminVendorHierarchyTree extends ConsumerStatefulWidget {
  const _AdminVendorHierarchyTree({
    required this.vendorId,
    required this.searchQuery,
    required this.onRefreshAll,
    required this.onAddService,
    this.onBrowseAvailableServices,
    this.onAddServiceToCatalogNode,
  });

  final String vendorId;
  final String searchQuery;
  final VoidCallback onRefreshAll;
  final void Function({
    required List<String> pathNames,
    required List<String?> pathIds,
  }) onAddService;
  final VoidCallback? onBrowseAvailableServices;
  final void Function({
    required String? sourceCatalogNodeId,
    required String? vendorNodeId,
    required String? vendorCategoryId,
    required List<String> pathNames,
  })? onAddServiceToCatalogNode;

  @override
  ConsumerState<_AdminVendorHierarchyTree> createState() =>
      _AdminVendorHierarchyTreeState();
}

class _AdminVendorHierarchyTreeState
    extends ConsumerState<_AdminVendorHierarchyTree> {
  final Set<String> _expandedIds = {};
  final Set<String> _expandedCatIds = {};
  final _client = Supabase.instance.client;

  void _toggle(String id) => setState(() {
        if (_expandedIds.contains(id)) {
          _expandedIds.remove(id);
        } else {
          _expandedIds.add(id);
        }
      });

  void _toggleCat(String id) => setState(() {
        if (_expandedCatIds.contains(id)) {
          _expandedCatIds.remove(id);
        } else {
          _expandedCatIds.add(id);
        }
      });

  Future<void> _upsertVendorCatalogNode({
    required String name,
    String? parentId,
    String? id,
    String? catalogParentId,
    String? globalCategoryId,
  }) async {
    await _client.rpc('upsert_vendor_catalog_node', params: {
      'p_vendor_id': widget.vendorId,
      'p_name': name.trim(),
      if (parentId != null) 'p_parent_id': parentId,
      if (id != null) 'p_id': id,
      if (catalogParentId != null) 'p_catalog_parent_id': catalogParentId,
      if (globalCategoryId != null) 'p_global_category_id': globalCategoryId,
    });
  }

  Future<void> _addRootCategory(List<_VcnNode> existingNodes) async {
    final allowed = await checkAndConfirmVendorSubscriptionLimit(
      context,
      vendorId: widget.vendorId,
    );
    if (!allowed || !mounted) return;

    final name = await _promptName(context, title: 'New Root Category');
    if (name == null || !mounted) return;

    // 1. Check if vendor already has a root node with this name.
    _VcnNode? ownDuplicate;
    for (final n in existingNodes) {
      if (n.parentId == null && n.name.toLowerCase() == name.toLowerCase()) {
        ownDuplicate = n;
        break;
      }
    }
    if (ownDuplicate != null) {
      final useExisting = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Category Already Exists',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          content: Text(
            '"${ownDuplicate!.name}" already exists in this vendor\'s catalog.\nDo you want to add a service under it?',
            style: const TextStyle(fontSize: 13.5),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel')),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style: FilledButton.styleFrom(backgroundColor: AppColors.primary),
              child: const Text('Add Service'),
            ),
          ],
        ),
      );
      if (useExisting == true && mounted) {
        widget.onAddService(
          pathNames: [ownDuplicate.name],
          pathIds: [ownDuplicate.id],
        );
      }
      return;
    }

    // 1.5. Check if a global category with this name already exists.
    try {
      final globalData = await _client.rpc(
        'check_vcs_global_category',
        params: {'p_name': name, 'p_vendor_id': widget.vendorId},
      );
      final globalRows = globalData as List;
      if (globalRows.isNotEmpty && mounted) {
        final globalCat = Map<String, dynamic>.from(globalRows.first as Map);
        final alreadyJoined = globalCat['already_joined'] as bool? ?? false;
        if (alreadyJoined) {
          final ownRoot = existingNodes
              .where((n) =>
                  n.parentId == null &&
                  n.name.toLowerCase() == name.toLowerCase())
              .firstOrNull;
          if (ownRoot != null && mounted) {
            widget.onAddService(
                pathNames: [ownRoot.name], pathIds: [ownRoot.id]);
          }
          return;
        }
        await _upsertVendorCatalogNode(
          name: globalCat['name'] as String,
          globalCategoryId: globalCat['id'] as String,
        );
        widget.onRefreshAll();
        return;
      }
    } catch (_) {}

    // 2. Check if this name matches a DODO catalog root category.
    final catalogNodes = await ref
        .read(_catalogTreeForAdminVendorProvider.future)
        .catchError((_) => <AdminCatalogNode>[]);
    if (!mounted) return;
    final nameLower = name.toLowerCase();
    AdminCatalogNode? dodoDuplicate;
    for (final n in catalogNodes) {
      if (n.parentId != null) continue;
      final catLower = n.name.toLowerCase();
      if (catLower == nameLower ||
          catLower.contains(nameLower) ||
          nameLower.contains(catLower)) {
        dodoDuplicate = n;
        break;
      }
    }
    if (dodoDuplicate != null && mounted) {
      final dodoName = dodoDuplicate.name;
      final browse = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Available in DODO Services',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          content: Text(
            '"$dodoName" is already offered on DODO.\n'
            'You can add it directly from Available Services instead of creating a duplicate.',
            style: const TextStyle(fontSize: 13.5),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel')),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style: FilledButton.styleFrom(backgroundColor: AppColors.primary),
              child: const Text('Browse Available Services'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (browse == true) {
        widget.onBrowseAvailableServices?.call();
      }
      return;
    }

    await _upsertVendorCatalogNode(name: name);
    widget.onRefreshAll();
  }

  Future<void> _addChild(String parentId) async {
    final name = await _promptName(context, title: 'New Sub-Category');
    if (name == null || !mounted) return;
    await _upsertVendorCatalogNode(name: name, parentId: parentId);
    widget.onRefreshAll();
    setState(() => _expandedIds.add(parentId));
  }

  Future<void> _rename(_VcnNode node) async {
    final name = await _promptName(
      context,
      title: 'Rename Category',
      initial: node.name,
    );
    if (name == null || !mounted) return;
    await _upsertVendorCatalogNode(name: name, id: node.id);
    widget.onRefreshAll();
  }

  Future<void> _delete(_VcnNode node) async {
    final allNodes =
        ref.read(_vendorOwnNodesProvider(widget.vendorId)).valueOrNull ?? [];
    final allRequests =
        ref.read(_vendorRequestsStreamProvider(widget.vendorId)).valueOrNull ??
            [];

    final byParent = <String?, List<_VcnNode>>{};
    for (final n in allNodes) {
      byParent.putIfAbsent(n.parentId, () => []).add(n);
    }

    final affectedNodeIds = <String>{node.id};
    final queue = [node.id];
    while (queue.isNotEmpty) {
      final cur = queue.removeLast();
      for (final child in byParent[cur] ?? []) {
        if (affectedNodeIds.add(child.id)) queue.add(child.id);
      }
    }

    final subcategoryCount = affectedNodeIds.length - 1;
    final serviceCount = allRequests
        .where((r) =>
            r.isActiveCustomService &&
            r.vendorNodeId != null &&
            affectedNodeIds.contains(r.vendorNodeId))
        .length;

    final isRoot = node.parentId == null;
    final parts = <String>[];
    if (isRoot && subcategoryCount > 0) {
      parts.add(
          '$subcategoryCount subcategor${subcategoryCount == 1 ? 'y' : 'ies'}');
    }
    if (serviceCount > 0) {
      parts.add('$serviceCount service${serviceCount == 1 ? '' : 's'}');
    }
    final impactLine = parts.isEmpty
        ? 'This cannot be undone.'
        : 'This will also permanently delete ${parts.join(' and ')}. This cannot be undone.';

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          isRoot ? 'Delete Root Category?' : 'Delete Subcategory?',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        content: Text(
          'Delete "${node.name}"? $impactLine',
          style: const TextStyle(fontSize: 13.5),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child:
                const Text('Delete', style: TextStyle(color: AppColors.error)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _client.rpc('delete_vendor_catalog_node', params: {
      'p_vendor_id': widget.vendorId,
      'p_node_id': node.id,
    });
    widget.onRefreshAll();
  }

  List<({String name, String? id})> _buildPath(
      String nodeId, Map<String, _VcnNode> byId) {
    final path = <({String name, String? id})>[];
    String? cur = nodeId;
    for (int i = 0; i < 20 && cur != null; i++) {
      final n = byId[cur];
      if (n == null) break;
      path.insert(0, (name: n.name, id: n.id));
      cur = n.parentId;
    }
    return path;
  }

  Future<int> _countServicesInCategory(String categoryId) async {
    final data = await _client
        .from('vendor_service_requests')
        .select('id, status')
        .eq('vendor_category_id', categoryId)
        .eq('vendor_id', widget.vendorId)
        .not('status', 'in', '(deleted,rejected)');
    final directRows = data as List;
    if (directRows.isNotEmpty) return directRows.length;

    final allCatServices = await _client
        .from('vendor_service_requests')
        .select('id')
        .eq('vendor_category_id', categoryId)
        .eq('vendor_id', widget.vendorId);
    final parentIds = (allCatServices as List)
        .map((r) => (r as Map<String, dynamic>)['id'] as String?)
        .whereType<String>()
        .toList();
    if (parentIds.isEmpty) return 0;

    final pendingChildren = await _client
        .from('vendor_service_requests')
        .select('id')
        .eq('vendor_id', widget.vendorId)
        .inFilter('parent_request_id', parentIds)
        .not('status', 'in', '(deleted,rejected,completed)');
    return (pendingChildren as List).length;
  }

  Future<void> _deleteService(VendorServiceRequest svc) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text(
          'Delete Service?',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        content: Text(
          'Delete "${svc.serviceName}" from this vendor\'s catalog?',
          style: const TextStyle(fontSize: 13.5),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text(
              'Delete',
              style: TextStyle(color: AppColors.error),
            ),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _client.rpc('admin_delete_vendor_service_request', params: {
        'p_request_id': svc.id,
        'p_vendor_id': widget.vendorId,
      });
      final catId = svc.vendorCategoryId;
      if (catId != null) {
        try {
          final remaining = await _countServicesInCategory(catId);
          if (remaining == 0) {
            await _client
                .from('vendor_categories')
                .delete()
                .eq('id', catId)
                .eq('vendor_id', widget.vendorId);
          }
        } catch (_) {}
      }
      if (mounted) widget.onRefreshAll();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Error deleting service: $e'),
              backgroundColor: AppColors.error),
        );
      }
    }
  }

  Future<void> _editService(VendorServiceRequest svc) async {
    if (!mounted) return;
    await CustomServiceEditDialog.show(
      context,
      service: svc,
      onSaved: widget.onRefreshAll,
    );
  }

  // ── Availability helpers ───────────────────────────────────────────────────

  Future<({String status, String? message})> _fetchServiceAvailability(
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

  Future<List<String>> _fetchServiceLocationRestrictions(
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

  Future<void> _updateAvailabilityStatus({
    required String requestId,
    required String status,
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

  Future<void> _saveServiceLocationRestrictions({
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

  Future<List<ServiceAvailabilityArea>> _fetchActiveAreas() async {
    final all = await ServiceAvailabilityAreasRepository(_client).fetchAll();
    return all.where((a) => a.isActive).toList();
  }

  Future<void> _openServiceAvailabilityDialog(VendorServiceRequest svc) async {
    if (!mounted) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => AdminVendorAvailabilityDialog(
        itemName: svc.serviceName,
        isCategoryNode: false,
        fetchCurrentState: () => _fetchServiceAvailability(svc.id),
        fetchAreas: _fetchActiveAreas,
        fetchLocationRestrictions: () =>
            _fetchServiceLocationRestrictions(svc.id),
        onSave: (status, message) => _updateAvailabilityStatus(
          requestId: svc.id,
          status: status,
          message: message,
        ),
        onSaveLocationRestrictions: (areaIds) =>
            _saveServiceLocationRestrictions(
          requestId: svc.id,
          disabledAreaIds: areaIds,
        ),
      ),
    );
    if (saved == true && mounted) {
      widget.onRefreshAll();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Availability updated.')),
      );
    }
  }

  Future<void> _openGroupAvailabilityDialog({
    required String nodeName,
    required List<VendorServiceRequest> services,
  }) async {
    if (!mounted) return;
    if (services.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'Add at least one service under this category to configure availability.'),
        ),
      );
      return;
    }
    final serviceIds = services.map((s) => s.id).toList();
    final firstId = serviceIds.first;
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => AdminVendorAvailabilityDialog(
        itemName: nodeName,
        isCategoryNode: true,
        fetchCurrentState: () => _fetchServiceAvailability(firstId),
        fetchAreas: _fetchActiveAreas,
        fetchLocationRestrictions: () =>
            _fetchServiceLocationRestrictions(firstId),
        onSave: (status, message) async {
          for (final id in serviceIds) {
            await _updateAvailabilityStatus(
              requestId: id,
              status: status,
              message: message,
            );
          }
        },
        onSaveLocationRestrictions: (areaIds) async {
          for (final id in serviceIds) {
            await _saveServiceLocationRestrictions(
              requestId: id,
              disabledAreaIds: areaIds,
            );
          }
        },
      ),
    );
    if (saved == true && mounted) {
      widget.onRefreshAll();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Availability updated.')),
      );
    }
  }

  // ── Sort order helpers ─────────────────────────────────────────────────────

  Future<bool> _confirmMovePosition(String itemName, int targetPosition) async {
    if (!mounted) return false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: const Text('Move to Position'),
        content: Text('Move "$itemName" to position ${targetPosition + 1}?'),
        actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        actions: [
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(44),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(4),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  child: const Text('Cancel'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton(
                  onPressed: () => Navigator.of(ctx).pop(true),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    minimumSize: const Size.fromHeight(44),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(4),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  child: const Text('Move'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
    return confirmed == true && mounted;
  }

  Future<void> _saveVendorCatalogNodesOrder(List<String> orderedNodeIds) async {
    for (int i = 0; i < orderedNodeIds.length; i++) {
      await _client
          .from('vendor_catalog_nodes')
          .update({'sort_order': i})
          .eq('id', orderedNodeIds[i])
          .eq('vendor_id', widget.vendorId);
    }
  }

  Future<void> _saveServicesOrder(List<String> orderedRequestIds) async {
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

  Future<void> _saveCatSubcategoriesOrder({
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
            .eq('vendor_id', widget.vendorId);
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

  Future<void> _moveVendorNode(
    _VcnNode node,
    List<_VcnNode> siblings,
    String direction,
  ) async {
    final idx = siblings.indexWhere((n) => n.id == node.id);
    if (idx < 0) return;
    final targetIdx = direction == 'up' ? idx - 1 : idx + 1;
    if (targetIdx < 0 || targetIdx >= siblings.length) return;
    final reordered = List<_VcnNode>.from(siblings);
    final item = reordered.removeAt(idx);
    reordered.insert(targetIdx, item);
    await _saveVendorCatalogNodesOrder(reordered.map((n) => n.id).toList());
    if (mounted) widget.onRefreshAll();
  }

  Future<void> _repositionVendorNode(
    _VcnNode node,
    List<_VcnNode> siblings,
    int targetPosition,
  ) async {
    final idx = siblings.indexWhere((n) => n.id == node.id);
    if (idx < 0 || idx == targetPosition) return;
    if (targetPosition < 0 || targetPosition >= siblings.length) return;
    final ok = await _confirmMovePosition(node.name, targetPosition);
    if (!ok) return;
    final reordered = List<_VcnNode>.from(siblings);
    final item = reordered.removeAt(idx);
    reordered.insert(targetPosition, item);
    await _saveVendorCatalogNodesOrder(reordered.map((n) => n.id).toList());
    if (mounted) widget.onRefreshAll();
  }

  Future<void> _moveVendorService(
    VendorServiceRequest svc,
    List<VendorServiceRequest> siblings,
    String direction,
  ) async {
    final idx = siblings.indexWhere((s) => s.id == svc.id);
    if (idx < 0) return;
    final targetIdx = direction == 'up' ? idx - 1 : idx + 1;
    if (targetIdx < 0 || targetIdx >= siblings.length) return;
    final reordered = List<VendorServiceRequest>.from(siblings);
    final item = reordered.removeAt(idx);
    reordered.insert(targetIdx, item);
    await _saveServicesOrder(reordered.map((s) => s.id).toList());
    if (mounted) widget.onRefreshAll();
  }

  Future<void> _repositionVendorService(
    VendorServiceRequest svc,
    List<VendorServiceRequest> siblings,
    int targetPosition,
  ) async {
    final idx = siblings.indexWhere((s) => s.id == svc.id);
    if (idx < 0 || idx == targetPosition) return;
    if (targetPosition < 0 || targetPosition >= siblings.length) return;
    final ok = await _confirmMovePosition(svc.serviceName, targetPosition);
    if (!ok) return;
    final reordered = List<VendorServiceRequest>.from(siblings);
    final item = reordered.removeAt(idx);
    reordered.insert(targetPosition, item);
    await _saveServicesOrder(reordered.map((s) => s.id).toList());
    if (mounted) widget.onRefreshAll();
  }

  Future<void> _moveCatNode(
    _CatNode node,
    List<_CatNode> siblings,
    String direction,
  ) async {
    final idx = siblings.indexWhere((n) => n.id == node.id);
    if (idx < 0) return;
    final targetIdx = direction == 'up' ? idx - 1 : idx + 1;
    if (targetIdx < 0 || targetIdx >= siblings.length) return;
    final reordered = List<_CatNode>.from(siblings);
    final item = reordered.removeAt(idx);
    reordered.insert(targetIdx, item);
    final affectedIds = <String>{
      for (final sib in reordered)
        for (final s in _collectCatServices(sib)) s.id,
    }.toList();
    await _saveCatSubcategoriesOrder(
      orderedNodes: reordered
          .map((n) => (id: n.id, isVendorNode: n.isVendorNode))
          .toList(),
      affectedServiceIds: affectedIds,
    );
    if (mounted) widget.onRefreshAll();
  }

  Future<void> _repositionCatNode(
    _CatNode node,
    List<_CatNode> siblings,
    int targetPosition,
  ) async {
    final idx = siblings.indexWhere((n) => n.id == node.id);
    if (idx < 0 || idx == targetPosition) return;
    if (targetPosition < 0 || targetPosition >= siblings.length) return;
    final ok = await _confirmMovePosition(node.name, targetPosition);
    if (!ok) return;
    final reordered = List<_CatNode>.from(siblings);
    final item = reordered.removeAt(idx);
    reordered.insert(targetPosition, item);
    final affectedIds = <String>{
      for (final sib in reordered)
        for (final s in _collectCatServices(sib)) s.id,
    }.toList();
    await _saveCatSubcategoriesOrder(
      orderedNodes: reordered
          .map((n) => (id: n.id, isVendorNode: n.isVendorNode))
          .toList(),
      affectedServiceIds: affectedIds,
    );
    if (mounted) widget.onRefreshAll();
  }

  List<VendorServiceRequest> _collectVendorNodeServices(
    String nodeId,
    Map<String?, List<_VcnNode>> byParent,
    Map<String?, List<VendorServiceRequest>> byNode,
  ) {
    final result = <VendorServiceRequest>[...(byNode[nodeId] ?? [])];
    for (final child in byParent[nodeId] ?? []) {
      result.addAll(_collectVendorNodeServices(child.id, byParent, byNode));
    }
    return result;
  }

  List<VendorServiceRequest> _collectCatServices(_CatNode node) {
    final result = <VendorServiceRequest>[...node.services];
    for (final child in node.children.values) {
      result.addAll(_collectCatServices(child));
    }
    return result;
  }

  Future<void> _deleteCatNode(_CatNode node) async {
    final allSvcs = _collectCatServices(node);
    if (allSvcs.isEmpty) return;
    final count = allSvcs.length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Remove "${node.name}"?',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        content: Text(
          'This will remove $count service${count == 1 ? '' : 's'} from this vendor\'s Custom Services.',
          style: const TextStyle(fontSize: 13.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child:
                const Text('Remove', style: TextStyle(color: AppColors.error)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final serviceIds = allSvcs.map((s) => s.id).toList();
      await _client.rpc('admin_batch_delete_vendor_services', params: {
        'p_vendor_id': widget.vendorId,
        'p_service_ids': serviceIds,
        'p_node_name': node.name,
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Error deleting services: $e'),
              backgroundColor: AppColors.error),
        );
      }
      return;
    }
    if (mounted) widget.onRefreshAll();
  }

  Set<String> _collectDodoLinkedIds(
      Set<String> seedIds, Map<String?, List<_VcnNode>> byParent) {
    final result = Set<String>.from(seedIds);
    final queue = List<String>.from(seedIds);
    while (queue.isNotEmpty) {
      final parentId = queue.removeLast();
      for (final child in byParent[parentId] ?? []) {
        if (result.add(child.id)) queue.add(child.id);
      }
    }
    return result;
  }

  String? _findVendorCategoryId(_CatNode node) {
    for (final svc in node.services) {
      if (svc.vendorCategoryId != null) return svc.vendorCategoryId;
    }
    for (final child in node.children.values) {
      final id = _findVendorCategoryId(child);
      if (id != null) return id;
    }
    return null;
  }

  Future<void> _addSubcatToCatNode(_CatNode parentNode) async {
    final name = await _promptName(context, title: 'New Sub-Category');
    if (name == null || !mounted) return;
    if (parentNode.isVendorNode) {
      await _upsertVendorCatalogNode(name: name, parentId: parentNode.id);
    } else {
      await _upsertVendorCatalogNode(
        name: name,
        catalogParentId: parentNode.id,
      );
    }
    widget.onRefreshAll();
    setState(() => _expandedCatIds.add(parentNode.id));
  }

  Future<void> _renameCatVendorNode(_CatNode node) async {
    if (!node.isVendorNode) return;
    final name = await _promptName(
      context,
      title: 'Rename Category',
      initial: node.name,
    );
    if (name == null || !mounted) return;
    await _upsertVendorCatalogNode(name: name, id: node.id);
    widget.onRefreshAll();
  }

  void _addServiceToCatNode(_CatNode node, List<String> pathNames) {
    if (!mounted) return;
    final vendorCategoryId = _findVendorCategoryId(node);
    if (node.isVendorNode) {
      widget.onAddServiceToCatalogNode?.call(
        sourceCatalogNodeId: null,
        vendorNodeId: node.id,
        vendorCategoryId: vendorCategoryId,
        pathNames: pathNames,
      );
    } else {
      widget.onAddServiceToCatalogNode?.call(
        sourceCatalogNodeId: node.id,
        vendorNodeId: null,
        vendorCategoryId: vendorCategoryId,
        pathNames: pathNames,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final nodesAsync = ref.watch(_vendorOwnNodesProvider(widget.vendorId));
    final allRequests =
        ref.watch(_vendorRequestsStreamProvider(widget.vendorId)).valueOrNull ??
            [];
    final q = widget.searchQuery.toLowerCase();
    final customServices = allRequests
        .where((r) =>
            r.isActiveCustomService &&
            (q.isEmpty ||
                r.serviceName.toLowerCase().contains(q) ||
                (r.vendorCategoryName?.toLowerCase().contains(q) ?? false) ||
                (r.vendorNodeName?.toLowerCase().contains(q) ?? false)))
        .toList();
    final catalogNodes =
        ref.watch(_catalogTreeForAdminVendorProvider).valueOrNull ?? const [];
    final catalogById = {for (final n in catalogNodes) n.id: n};

    return nodesAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(
        child: Text(
          'Failed to load hierarchy: $e',
          style: const TextStyle(color: AppColors.error),
        ),
      ),
      data: (nodes) {
        final byId = {for (final n in nodes) n.id: n};
        final byParent = <String?, List<_VcnNode>>{};
        for (final n in nodes) {
          byParent.putIfAbsent(n.parentId, () => []).add(n);
        }
        for (final list in byParent.values) {
          list.sort((a, b) {
            final so = a.sortOrder.compareTo(b.sortOrder);
            return so != 0
                ? so
                : a.name.toLowerCase().compareTo(b.name.toLowerCase());
          });
        }

        final dodoLinkedNodes =
            nodes.where((n) => n.catalogParentId != null).toList();
        final allDodoLinkedIds = _collectDodoLinkedIds(
            {for (final n in dodoLinkedNodes) n.id}, byParent);

        final customServicesFiltered = customServices
            .where((r) =>
                r.vendorNodeId == null ||
                !allDodoLinkedIds.contains(r.vendorNodeId))
            .toList();
        final vendorNodeCloneServices = customServices
            .where((r) =>
                r.vendorNodeId != null &&
                allDodoLinkedIds.contains(r.vendorNodeId))
            .toList();

        final byNode = <String?, List<VendorServiceRequest>>{};
        for (final s in customServicesFiltered) {
          byNode.putIfAbsent(s.vendorNodeId, () => []).add(s);
        }
        for (final list in byNode.values) {
          list.sort((a, b) {
            final so = a.sortOrder.compareTo(b.sortOrder);
            return so != 0
                ? so
                : a.serviceName
                    .toLowerCase()
                    .compareTo(b.serviceName.toLowerCase());
          });
        }

        final rootNodes = (byParent[null] ?? [])
            .where((n) =>
                n.catalogParentId == null &&
                (q.isEmpty ||
                    n.name.toLowerCase().contains(q) ||
                    _collectVendorNodeServices(n.id, byParent, byNode)
                        .isNotEmpty))
            .toList();
        final nullBucket = byNode[null] ?? [];
        final dodoClones =
            nullBucket.where((s) => s.sourceCatalogNodeId != null).toList();
        final trulyUncategorized =
            nullBucket.where((s) => s.sourceCatalogNodeId == null).toList();
        final hasDodoContent = dodoClones.isNotEmpty ||
            vendorNodeCloneServices.isNotEmpty ||
            (q.isEmpty && dodoLinkedNodes.isNotEmpty);
        final catalogGroupRoot = hasDodoContent && catalogById.isNotEmpty
            ? _buildCatalogGroupTree(
                dodoClones,
                vendorNodeCloneServices,
                catalogById,
                dodoLinkedNodes,
              )
            : null;

        final fab = Positioned(
          right: 16,
          bottom: 16,
          child: FloatingActionButton.extended(
            onPressed: () => _addRootCategory(nodes),
            backgroundColor: const Color(0xFF111827),
            foregroundColor: Colors.white,
            elevation: 2,
            icon: const Icon(Icons.add_rounded, size: 20),
            label: const Text(
              'Add Item',
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
            ),
          ),
        );

        if (rootNodes.isEmpty &&
            (catalogGroupRoot == null || catalogGroupRoot.children.isEmpty) &&
            trulyUncategorized.isEmpty) {
          return Stack(
            children: [
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.inventory_2_outlined,
                          size: 52, color: AppColors.textSecondary),
                      const SizedBox(height: 16),
                      Text(
                        q.isNotEmpty
                            ? 'No matching services'
                            : 'No services yet',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        q.isNotEmpty
                            ? 'Try a different search term.'
                            : 'Build this vendor\'s service catalog.\nAdd categories and custom services, or pick from Available Services.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppColors.textSecondary,
                          height: 1.4,
                        ),
                      ),
                      if (q.isEmpty) ...[
                        const SizedBox(height: 24),
                        FilledButton.icon(
                          onPressed: () => _addRootCategory(nodes),
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF111827),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 20, vertical: 12),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10)),
                          ),
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: const Text(
                            'Add First Item',
                            style: TextStyle(
                                fontSize: 13.5, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              fab,
            ],
          );
        }

        return Stack(
          children: [
            ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 72),
              children: [
                for (final node in rootNodes)
                  _VendorNodeTile(
                    node: node,
                    depth: 0,
                    position: 0,
                    siblingCount: 1,
                    byParent: byParent,
                    byNode: byNode,
                    byId: byId,
                    allRequests: allRequests,
                    expandedIds: _expandedIds,
                    onToggle: _toggle,
                    onAddChild: _addChild,
                    onAddService: (nodeId) {
                      final path = _buildPath(nodeId, byId);
                      widget.onAddService(
                        pathNames: path.map((p) => p.name).toList(),
                        pathIds: path.map((p) => p.id).toList(),
                      );
                    },
                    onRename: _rename,
                    onDelete: _delete,
                    onDeleteService: _deleteService,
                    onEditService: _editService,
                    onRefreshAll: widget.onRefreshAll,
                    onSetServiceAvailability: _openServiceAvailabilityDialog,
                    onSetNodeAvailability: (n) => _openGroupAvailabilityDialog(
                      nodeName: n.name,
                      services:
                          _collectVendorNodeServices(n.id, byParent, byNode),
                    ),
                    onMoveNode: _moveVendorNode,
                    onRepositionNode: _repositionVendorNode,
                    onMoveService: _moveVendorService,
                    onRepositionService: _repositionVendorService,
                  ),
                if (catalogGroupRoot != null) ...[
                  if (rootNodes.isNotEmpty) const SizedBox(height: 8),
                  _buildCatalogGroupSection(catalogGroupRoot, allRequests),
                ],
                if (trulyUncategorized.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _buildUncategorizedSection(trulyUncategorized, allRequests),
                ],
              ],
            ),
            fab,
          ],
        );
      },
    );
  }

  Widget _buildCatalogGroupSection(
    _CatNode root,
    List<VendorServiceRequest> allRequests,
  ) {
    final rootChildren = root.children.values.toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final child in rootChildren)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: _CatNodeTile(
              node: child,
              depth: 0,
              isRoot: true,
              position: 0,
              siblingCount: 1,
              pathNames: [child.name],
              allRequests: allRequests,
              expandedIds: _expandedCatIds,
              onToggle: _toggleCat,
              onDeleteService: _deleteService,
              onEditService: _editService,
              onRefreshAll: widget.onRefreshAll,
              onDeleteNode: _deleteCatNode,
              onAddSubcat: _addSubcatToCatNode,
              onAddService: _addServiceToCatNode,
              onRename: _renameCatVendorNode,
              onSetServiceAvailability: _openServiceAvailabilityDialog,
              onSetNodeAvailability: (n) => _openGroupAvailabilityDialog(
                nodeName: n.name,
                services: _collectCatServices(n),
              ),
              onMoveNode: _moveCatNode,
              onRepositionNode: _repositionCatNode,
              onMoveService: _moveVendorService,
              onRepositionService: _repositionVendorService,
            ),
          ),
      ],
    );
  }

  Widget _buildUncategorizedSection(
    List<VendorServiceRequest> services,
    List<VendorServiceRequest> allRequests,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          margin: const EdgeInsets.only(bottom: 4),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: AppColors.border),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                const SizedBox(width: 24),
                Container(
                  width: 28,
                  height: 28,
                  margin: const EdgeInsets.only(right: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF3F4F6),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Icon(Icons.folder_off_rounded,
                      size: 15, color: AppColors.textSecondary),
                ),
                const Expanded(
                  child: Text(
                    'Uncategorized',
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary),
                  ),
                ),
              ],
            ),
          ),
        ),
        for (int i = 0; i < services.length; i++)
          _VendorServiceTile(
            service: services[i],
            allRequests: allRequests,
            depth: 1,
            position: i,
            siblingCount: services.length,
            onDelete: () => _deleteService(services[i]),
            onEdit: () => _editService(services[i]),
            onRefreshAll: widget.onRefreshAll,
            onSetAvailability: () =>
                _openServiceAvailabilityDialog(services[i]),
            onMove: (direction) =>
                _moveVendorService(services[i], services, direction),
            onReposition: (targetPos) =>
                _repositionVendorService(services[i], services, targetPos),
          ),
      ],
    );
  }
}

// ── Vendor Category Node Tile ─────────────────────────────────────────────────

class _VendorNodeTile extends StatefulWidget {
  const _VendorNodeTile({
    required this.node,
    required this.depth,
    required this.position,
    required this.siblingCount,
    required this.byParent,
    required this.byNode,
    required this.byId,
    required this.allRequests,
    required this.expandedIds,
    required this.onToggle,
    required this.onAddChild,
    required this.onAddService,
    required this.onRename,
    required this.onDelete,
    required this.onDeleteService,
    required this.onEditService,
    required this.onRefreshAll,
    required this.onSetServiceAvailability,
    required this.onSetNodeAvailability,
    required this.onMoveNode,
    required this.onRepositionNode,
    required this.onMoveService,
    required this.onRepositionService,
  });

  final _VcnNode node;
  final int depth;
  final int position;
  final int siblingCount;
  final Map<String?, List<_VcnNode>> byParent;
  final Map<String?, List<VendorServiceRequest>> byNode;
  final Map<String, _VcnNode> byId;
  final List<VendorServiceRequest> allRequests;
  final Set<String> expandedIds;
  final void Function(String) onToggle;
  final Future<void> Function(String parentId) onAddChild;
  final void Function(String nodeId) onAddService;
  final Future<void> Function(_VcnNode) onRename;
  final Future<void> Function(_VcnNode) onDelete;
  final Future<void> Function(VendorServiceRequest) onDeleteService;
  final Future<void> Function(VendorServiceRequest) onEditService;
  final VoidCallback onRefreshAll;
  final Future<void> Function(VendorServiceRequest) onSetServiceAvailability;
  final Future<void> Function(_VcnNode) onSetNodeAvailability;
  final Future<void> Function(
      _VcnNode node, List<_VcnNode> siblings, String direction) onMoveNode;
  final Future<void> Function(
          _VcnNode node, List<_VcnNode> siblings, int targetPosition)
      onRepositionNode;
  final Future<void> Function(VendorServiceRequest svc,
      List<VendorServiceRequest> siblings, String direction) onMoveService;
  final Future<void> Function(VendorServiceRequest svc,
      List<VendorServiceRequest> siblings, int targetPosition) onRepositionService;

  @override
  State<_VendorNodeTile> createState() => _VendorNodeTileState();
}

class _VendorNodeTileState extends State<_VendorNodeTile> {
  bool _hovered = false;

  bool get _isExpanded => widget.expandedIds.contains(widget.node.id);

  List<VendorServiceRequest> _collectSubtreeServices(String nodeId) {
    final result = <VendorServiceRequest>[...(widget.byNode[nodeId] ?? [])];
    for (final child in widget.byParent[nodeId] ?? []) {
      result.addAll(_collectSubtreeServices(child.id));
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    final childNodes = widget.byParent[node.id] ?? [];
    final services = widget.byNode[node.id] ?? [];
    final hasContent = childNodes.isNotEmpty || services.isNotEmpty;
    final indentPx = widget.depth * 20.0;
    final isNonRoot = widget.depth > 0;
    final subtreeServices = isNonRoot
        ? _collectSubtreeServices(node.id)
        : const <VendorServiceRequest>[];
    final firstSvc = subtreeServices.firstOrNull;
    final parentSiblings = widget.byParent[node.parentId] ?? const <_VcnNode>[];

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            onTap: hasContent ? () => widget.onToggle(node.id) : null,
            behavior: HitTestBehavior.opaque,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              margin: EdgeInsets.only(left: indentPx, bottom: 4),
              decoration: BoxDecoration(
                color: _hovered ? const Color(0xFFF5F5F5) : AppColors.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: _hovered ? const Color(0xFFD0D0D0) : AppColors.border,
                ),
              ),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  children: [
                    if (hasContent)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: AnimatedRotation(
                          turns: _isExpanded ? 0.25 : 0,
                          duration: const Duration(milliseconds: 180),
                          child: const Icon(
                            Icons.chevron_right_rounded,
                            size: 16,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      )
                    else
                      const SizedBox(width: 24),
                    Container(
                      width: 28,
                      height: 28,
                      margin: const EdgeInsets.only(right: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF3F4F6),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Icon(
                        Icons.folder_rounded,
                        size: 15,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    Expanded(
                      child: Text(
                        node.name,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (node.isShared)
                      const _HierarchyBadge('Shared', AppColors.textSecondary),
                    if (isNonRoot) ...[
                      _VendorAvailabilityActionBtn(
                        availabilityStatus:
                            firstSvc?.availabilityStatus ?? 'active',
                        hasLocationRestriction:
                            firstSvc?.hasLocationRestriction ?? false,
                        onTap: () => widget.onSetNodeAvailability(node),
                      ),
                      const SizedBox(width: 4),
                      if (widget.siblingCount > 1) ...[
                        _VendorSortOrderControls(
                          position: widget.position,
                          siblingCount: widget.siblingCount,
                          onMoveUp: () =>
                              widget.onMoveNode(node, parentSiblings, 'up'),
                          onMoveDown: () =>
                              widget.onMoveNode(node, parentSiblings, 'down'),
                          onReposition: (target) => widget.onRepositionNode(
                              node, parentSiblings, target),
                        ),
                        const SizedBox(width: 4),
                      ],
                    ],
                    _CategoryActionMenu(
                      onAddSubCategory: () => widget.onAddChild(node.id),
                      onAddService: () => widget.onAddService(node.id),
                      onRename: () => widget.onRename(node),
                      onDelete: () => widget.onDelete(node),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (_isExpanded) ...[
          for (int i = 0; i < childNodes.length; i++)
            _VendorNodeTile(
              node: childNodes[i],
              depth: widget.depth + 1,
              position: i,
              siblingCount: childNodes.length,
              byParent: widget.byParent,
              byNode: widget.byNode,
              byId: widget.byId,
              allRequests: widget.allRequests,
              expandedIds: widget.expandedIds,
              onToggle: widget.onToggle,
              onAddChild: widget.onAddChild,
              onAddService: widget.onAddService,
              onRename: widget.onRename,
              onDelete: widget.onDelete,
              onDeleteService: widget.onDeleteService,
              onEditService: widget.onEditService,
              onRefreshAll: widget.onRefreshAll,
              onSetServiceAvailability: widget.onSetServiceAvailability,
              onSetNodeAvailability: widget.onSetNodeAvailability,
              onMoveNode: widget.onMoveNode,
              onRepositionNode: widget.onRepositionNode,
              onMoveService: widget.onMoveService,
              onRepositionService: widget.onRepositionService,
            ),
          for (int i = 0; i < services.length; i++)
            _VendorServiceTile(
              service: services[i],
              allRequests: widget.allRequests,
              depth: widget.depth + 1,
              position: i,
              siblingCount: services.length,
              onDelete: () => widget.onDeleteService(services[i]),
              onEdit: () => widget.onEditService(services[i]),
              onRefreshAll: widget.onRefreshAll,
              onSetAvailability: () =>
                  widget.onSetServiceAvailability(services[i]),
              onMove: (direction) =>
                  widget.onMoveService(services[i], services, direction),
              onReposition: (target) =>
                  widget.onRepositionService(services[i], services, target),
            ),
          _InlineAddButton(
            depth: widget.depth,
            onAddSubCategory: () => widget.onAddChild(node.id),
            onAddService: () => widget.onAddService(node.id),
          ),
        ],
      ],
    );
  }
}

// ── Catalog Group Tile (DODO-clone services with full edit actions) ───────────

class _CatNodeTile extends StatefulWidget {
  const _CatNodeTile({
    required this.node,
    required this.depth,
    required this.isRoot,
    this.position = 0,
    this.siblingCount = 1,
    this.parentSiblings,
    required this.pathNames,
    required this.allRequests,
    required this.expandedIds,
    required this.onToggle,
    required this.onDeleteService,
    required this.onEditService,
    required this.onRefreshAll,
    required this.onDeleteNode,
    required this.onAddSubcat,
    required this.onAddService,
    required this.onRename,
    required this.onSetServiceAvailability,
    required this.onSetNodeAvailability,
    required this.onMoveNode,
    required this.onRepositionNode,
    required this.onMoveService,
    required this.onRepositionService,
  });

  final _CatNode node;
  final int depth;
  final bool isRoot;
  final int position;
  final int siblingCount;
  final List<_CatNode>? parentSiblings;
  final List<String> pathNames;
  final List<VendorServiceRequest> allRequests;
  final Set<String> expandedIds;
  final void Function(String) onToggle;
  final Future<void> Function(VendorServiceRequest) onDeleteService;
  final Future<void> Function(VendorServiceRequest) onEditService;
  final VoidCallback onRefreshAll;
  final Future<void> Function(_CatNode) onDeleteNode;
  final Future<void> Function(_CatNode) onAddSubcat;
  final void Function(_CatNode, List<String>) onAddService;
  final Future<void> Function(_CatNode) onRename;
  final Future<void> Function(VendorServiceRequest) onSetServiceAvailability;
  final Future<void> Function(_CatNode) onSetNodeAvailability;
  final Future<void> Function(
      _CatNode node, List<_CatNode> siblings, String direction) onMoveNode;
  final Future<void> Function(
          _CatNode node, List<_CatNode> siblings, int targetPosition)
      onRepositionNode;
  final Future<void> Function(VendorServiceRequest svc,
      List<VendorServiceRequest> siblings, String direction) onMoveService;
  final Future<void> Function(VendorServiceRequest svc,
      List<VendorServiceRequest> siblings, int targetPosition) onRepositionService;

  @override
  State<_CatNodeTile> createState() => _CatNodeTileState();
}

class _CatNodeTileState extends State<_CatNodeTile> {
  bool _hovered = false;

  bool get _isExpanded => widget.expandedIds.contains(widget.node.id);

  List<VendorServiceRequest> _collectSubtreeServices(_CatNode n) {
    final result = <VendorServiceRequest>[...n.services];
    for (final child in n.children.values) {
      result.addAll(_collectSubtreeServices(child));
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final childNodes = widget.node.children.values.toList()
      ..sort((a, b) {
        final so = a.sortOrder.compareTo(b.sortOrder);
        return so != 0
            ? so
            : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    final services = widget.node.services;
    final hasContent = childNodes.isNotEmpty || services.isNotEmpty;
    final indentPx = widget.depth * 20.0;
    final node = widget.node;
    final isNonRoot = !widget.isRoot;
    final subtreeServices = isNonRoot
        ? _collectSubtreeServices(node)
        : const <VendorServiceRequest>[];
    final firstSvc = subtreeServices.firstOrNull;
    final parentSiblings = widget.parentSiblings ?? const <_CatNode>[];

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            onTap: hasContent ? () => widget.onToggle(node.id) : null,
            behavior: HitTestBehavior.opaque,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              margin: EdgeInsets.only(left: indentPx, bottom: 4),
              decoration: BoxDecoration(
                color: _hovered ? const Color(0xFFF5F5F5) : AppColors.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: _hovered ? const Color(0xFFD0D0D0) : AppColors.border,
                ),
              ),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  children: [
                    if (hasContent)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: AnimatedRotation(
                          turns: _isExpanded ? 0.25 : 0,
                          duration: const Duration(milliseconds: 180),
                          child: const Icon(
                            Icons.chevron_right_rounded,
                            size: 16,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      )
                    else
                      const SizedBox(width: 24),
                    Container(
                      width: 28,
                      height: 28,
                      margin: const EdgeInsets.only(right: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF3F4F6),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Icon(
                        Icons.folder_rounded,
                        size: 15,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    Expanded(
                      child: Text(
                        node.name,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (isNonRoot) ...[
                      _VendorAvailabilityActionBtn(
                        availabilityStatus:
                            firstSvc?.availabilityStatus ?? 'active',
                        hasLocationRestriction:
                            firstSvc?.hasLocationRestriction ?? false,
                        onTap: () => widget.onSetNodeAvailability(node),
                      ),
                      const SizedBox(width: 4),
                      if (widget.siblingCount > 1 &&
                          parentSiblings.isNotEmpty) ...[
                        _VendorSortOrderControls(
                          position: widget.position,
                          siblingCount: widget.siblingCount,
                          onMoveUp: () =>
                              widget.onMoveNode(node, parentSiblings, 'up'),
                          onMoveDown: () =>
                              widget.onMoveNode(node, parentSiblings, 'down'),
                          onReposition: (target) => widget.onRepositionNode(
                              node, parentSiblings, target),
                        ),
                        const SizedBox(width: 4),
                      ],
                    ],
                    _CatNodeActionMenu(
                      isRoot: widget.isRoot,
                      canRename: node.isVendorNode,
                      onAddSubCategory: () => widget.onAddSubcat(node),
                      onAddService: () =>
                          widget.onAddService(node, widget.pathNames),
                      onRename: node.isVendorNode
                          ? () => widget.onRename(node)
                          : null,
                      onDelete: () => widget.onDeleteNode(node),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (_isExpanded) ...[
          for (int i = 0; i < childNodes.length; i++)
            _CatNodeTile(
              node: childNodes[i],
              depth: widget.depth + 1,
              isRoot: false,
              position: i,
              siblingCount: childNodes.length,
              parentSiblings: childNodes,
              pathNames: [...widget.pathNames, childNodes[i].name],
              allRequests: widget.allRequests,
              expandedIds: widget.expandedIds,
              onToggle: widget.onToggle,
              onDeleteService: widget.onDeleteService,
              onEditService: widget.onEditService,
              onRefreshAll: widget.onRefreshAll,
              onDeleteNode: widget.onDeleteNode,
              onAddSubcat: widget.onAddSubcat,
              onAddService: widget.onAddService,
              onRename: widget.onRename,
              onSetServiceAvailability: widget.onSetServiceAvailability,
              onSetNodeAvailability: widget.onSetNodeAvailability,
              onMoveNode: widget.onMoveNode,
              onRepositionNode: widget.onRepositionNode,
              onMoveService: widget.onMoveService,
              onRepositionService: widget.onRepositionService,
            ),
          for (int i = 0; i < services.length; i++)
            _VendorServiceTile(
              service: services[i],
              allRequests: widget.allRequests,
              depth: widget.depth + 1,
              position: i,
              siblingCount: services.length,
              onDelete: () => widget.onDeleteService(services[i]),
              onEdit: () => widget.onEditService(services[i]),
              onRefreshAll: widget.onRefreshAll,
              onSetAvailability: () =>
                  widget.onSetServiceAvailability(services[i]),
              onMove: (direction) =>
                  widget.onMoveService(services[i], services, direction),
              onReposition: (target) =>
                  widget.onRepositionService(services[i], services, target),
            ),
          _InlineAddButton(
            depth: widget.depth,
            onAddSubCategory: () => widget.onAddSubcat(node),
            onAddService: () => widget.onAddService(node, widget.pathNames),
          ),
        ],
        const SizedBox(height: 2),
      ],
    );
  }
}

// ── Service Leaf Tile (matches Screenshot 2 in Vendor Panel) ──────────────────

class _VendorServiceTile extends StatefulWidget {
  const _VendorServiceTile({
    required this.service,
    required this.allRequests,
    required this.depth,
    this.position = 0,
    this.siblingCount = 1,
    required this.onDelete,
    required this.onEdit,
    required this.onRefreshAll,
    required this.onSetAvailability,
    this.onMove,
    this.onReposition,
  });

  final VendorServiceRequest service;
  final List<VendorServiceRequest> allRequests;
  final int depth;
  final int position;
  final int siblingCount;
  final VoidCallback onDelete;
  final VoidCallback onEdit;
  final VoidCallback onRefreshAll;
  final VoidCallback onSetAvailability;
  final void Function(String direction)? onMove;
  final void Function(int targetPosition)? onReposition;

  @override
  State<_VendorServiceTile> createState() => _VendorServiceTileState();
}

class _VendorServiceTileState extends State<_VendorServiceTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final svc = widget.service;
    final indentPx = widget.depth * 20.0;
    final isPending = svc.isPending;

    VendorServiceRequest? pendingDelete;
    VendorServiceRequest? pendingPriceChange;
    VendorServiceRequest? pendingEdit;
    for (final r in widget.allRequests) {
      if (r.isDeleteService && r.isPending && r.parentRequestId == svc.id) {
        pendingDelete = r;
      }
      if (r.isPriceChange && r.isPending && r.parentRequestId == svc.id) {
        pendingPriceChange = r;
      }
      if (r.isEditService && r.isPending && r.parentRequestId == svc.id) {
        pendingEdit = r;
      }
    }
    final isDeletionPending = svc.isPendingDeletion || pendingDelete != null;

    final dotColor = isDeletionPending
        ? AppColors.error
        : isPending
            ? const Color(0xFFF59E0B)
            : (pendingPriceChange != null || pendingEdit != null)
                ? AppColors.primary
                : AppColors.success;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: () async {
          final targetReq =
              pendingDelete ?? pendingEdit ?? pendingPriceChange ?? svc;
          await showDialog<void>(
            context: context,
            builder: (_) => ServiceRequestDetailDialog(request: targetReq),
          );
          widget.onRefreshAll();
        },
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          margin: EdgeInsets.only(left: indentPx, bottom: 4),
          decoration: BoxDecoration(
            color: isDeletionPending
                ? AppColors.error.withAlpha(10)
                : isPending
                    ? const Color(0xFFFFFBEB)
                    : (pendingPriceChange != null || pendingEdit != null)
                        ? AppColors.primary.withAlpha(10)
                        : _hovered
                            ? const Color(0xFFF5F5F5)
                            : AppColors.surface,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: isDeletionPending
                  ? AppColors.error.withAlpha(60)
                  : isPending
                      ? const Color(0xFFF59E0B).withAlpha(80)
                      : (pendingPriceChange != null || pendingEdit != null)
                          ? AppColors.primary.withAlpha(60)
                          : _hovered
                              ? const Color(0xFFD0D0D0)
                              : AppColors.border,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                // Dot indicator
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Container(
                    width: 6,
                    height: 6,
                    margin: const EdgeInsets.symmetric(horizontal: 5),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: dotColor,
                    ),
                  ),
                ),

                // Service icon box
                Container(
                  width: 28,
                  height: 28,
                  margin: const EdgeInsets.only(right: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF3F4F6),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Icon(
                    Icons.shopping_bag_outlined,
                    size: 15,
                    color: AppColors.textSecondary,
                  ),
                ),

                // Name + price
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        svc.serviceName,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (svc.currentPrice != null)
                        Text(
                          pendingPriceChange?.newPrice != null
                              ? '₹${svc.currentPrice!.toStringAsFixed(0)} → ₹${pendingPriceChange!.newPrice!.toStringAsFixed(0)}'
                              : '₹${svc.currentPrice!.toStringAsFixed(0)}',
                          style: TextStyle(
                            fontSize: 11,
                            color: pendingPriceChange != null
                                ? AppColors.primary
                                : AppColors.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ),

                // Status badges
                if (isDeletionPending)
                  const _HierarchyBadge('Deleting', AppColors.error),
                if (isPending)
                  const _HierarchyBadge('Pending', Color(0xFFF59E0B)),
                if (!isDeletionPending &&
                    !isPending &&
                    pendingPriceChange != null)
                  const _HierarchyBadge('Price Requested', AppColors.primary),
                if (!isDeletionPending && !isPending && pendingEdit != null)
                  const _HierarchyBadge('Edit Pending', Color(0xFFB45309)),

                // Inline action buttons (exact match with Vendor Panel Screenshot 2)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(width: 6),
                    _VendorAvailabilityActionBtn(
                      availabilityStatus: svc.availabilityStatus,
                      hasLocationRestriction: svc.hasLocationRestriction,
                      onTap: widget.onSetAvailability,
                    ),
                    const SizedBox(width: 5),
                    _TreeActionBtn(
                      icon: Icons.schedule_rounded,
                      tooltip: 'Scheduling',
                      onTap: () => CustomServiceConfigDialog.show(
                        context,
                        customServiceId: svc.id,
                        serviceName: svc.serviceName,
                        initialTab: 2,
                      ),
                      iconColor: const Color(0xFF0369A1),
                      bgColor: const Color(0xFFE0F2FE),
                    ),
                    const SizedBox(width: 5),
                    _TreeActionBtn(
                      icon: Icons.tune_rounded,
                      tooltip: 'Configure',
                      onTap: () => CustomServiceConfigDialog.show(
                        context,
                        customServiceId: svc.id,
                        serviceName: svc.serviceName,
                        initialTab: 0,
                      ),
                      iconColor: const Color(0xFF4F46E5),
                      bgColor: const Color(0xFFEEF0FD),
                    ),
                    const SizedBox(width: 5),
                    _TreeActionBtn(
                      icon: Icons.edit_outlined,
                      tooltip: 'Edit',
                      onTap: widget.onEdit,
                      iconColor: AppColors.textSecondary,
                      bgColor: const Color(0xFFF0F0F0),
                    ),
                    if (widget.siblingCount > 1 &&
                        widget.onMove != null &&
                        widget.onReposition != null) ...[
                      const SizedBox(width: 4),
                      _VendorSortOrderControls(
                        position: widget.position,
                        siblingCount: widget.siblingCount,
                        onMoveUp: () => widget.onMove!('up'),
                        onMoveDown: () => widget.onMove!('down'),
                        onReposition: (target) => widget.onReposition!(target),
                      ),
                    ],
                    const SizedBox(width: 5),
                    _TreeActionBtn(
                      icon: Icons.delete_outline_rounded,
                      tooltip: 'Delete',
                      onTap: widget.onDelete,
                      iconColor: AppColors.error,
                      bgColor: const Color(0xFFFEF2F2),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ── Menus & Inline Controls ───────────────────────────────────────────────────

class _CatNodeActionMenu extends StatelessWidget {
  const _CatNodeActionMenu({
    required this.isRoot,
    required this.canRename,
    required this.onAddSubCategory,
    required this.onAddService,
    this.onRename,
    this.onDelete,
  });

  final bool isRoot;
  final bool canRename;
  final VoidCallback onAddSubCategory;
  final VoidCallback onAddService;
  final VoidCallback? onRename;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      onSelected: (v) {
        if (v == 'sub') onAddSubCategory();
        if (v == 'svc') onAddService();
        if (v == 'rename') onRename?.call();
        if (v == 'delete') onDelete?.call();
      },
      itemBuilder: (_) => [
        const PopupMenuItem(
          value: 'sub',
          height: 36,
          child: Row(children: [
            Icon(Icons.create_new_folder_outlined,
                size: 15, color: AppColors.textSecondary),
            SizedBox(width: 10),
            Text('Add Sub-Category',
                style: TextStyle(fontSize: 13, color: AppColors.textPrimary)),
          ]),
        ),
        const PopupMenuItem(
          value: 'svc',
          height: 36,
          child: Row(children: [
            Icon(Icons.shopping_bag_outlined,
                size: 15, color: AppColors.textSecondary),
            SizedBox(width: 10),
            Text('Add Service Here',
                style: TextStyle(fontSize: 13, color: AppColors.textPrimary)),
          ]),
        ),
        if (canRename && onRename != null) ...[
          const PopupMenuDivider(height: 1),
          const PopupMenuItem(
            value: 'rename',
            height: 36,
            child: Row(children: [
              Icon(Icons.edit_outlined,
                  size: 15, color: AppColors.textSecondary),
              SizedBox(width: 10),
              Text('Rename',
                  style: TextStyle(fontSize: 13, color: AppColors.textPrimary)),
            ]),
          ),
        ],
        if (onDelete != null) ...[
          const PopupMenuDivider(height: 1),
          const PopupMenuItem(
            value: 'delete',
            height: 36,
            child: Row(children: [
              Icon(Icons.delete_outline_rounded,
                  size: 15, color: AppColors.error),
              SizedBox(width: 10),
              Text('Delete',
                  style: TextStyle(fontSize: 13, color: AppColors.error)),
            ]),
          ),
        ],
      ],
      icon: const Icon(Icons.more_vert_rounded,
          size: 16, color: AppColors.textSecondary),
      padding: EdgeInsets.zero,
      splashRadius: 14,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    );
  }
}

class _CategoryActionMenu extends StatelessWidget {
  const _CategoryActionMenu({
    required this.onAddSubCategory,
    required this.onAddService,
    this.onRename,
    this.onDelete,
  });

  final VoidCallback onAddSubCategory;
  final VoidCallback onAddService;
  final VoidCallback? onRename;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      onSelected: (v) {
        if (v == 'sub') onAddSubCategory();
        if (v == 'svc') onAddService();
        if (v == 'rename') onRename?.call();
        if (v == 'delete') onDelete?.call();
      },
      itemBuilder: (_) => [
        const PopupMenuItem(
          value: 'sub',
          height: 36,
          child: Row(children: [
            Icon(Icons.create_new_folder_outlined,
                size: 15, color: AppColors.textSecondary),
            SizedBox(width: 10),
            Text('Add Sub-Category',
                style: TextStyle(fontSize: 13, color: AppColors.textPrimary)),
          ]),
        ),
        const PopupMenuItem(
          value: 'svc',
          height: 36,
          child: Row(children: [
            Icon(Icons.shopping_bag_outlined,
                size: 15, color: AppColors.textSecondary),
            SizedBox(width: 10),
            Text('Add Service Here',
                style: TextStyle(fontSize: 13, color: AppColors.textPrimary)),
          ]),
        ),
        if (onRename != null) ...[
          const PopupMenuDivider(height: 1),
          const PopupMenuItem(
            value: 'rename',
            height: 36,
            child: Row(children: [
              Icon(Icons.edit_outlined,
                  size: 15, color: AppColors.textSecondary),
              SizedBox(width: 10),
              Text('Rename',
                  style: TextStyle(fontSize: 13, color: AppColors.textPrimary)),
            ]),
          ),
        ],
        if (onDelete != null) ...[
          const PopupMenuDivider(height: 1),
          const PopupMenuItem(
            value: 'delete',
            height: 36,
            child: Row(children: [
              Icon(Icons.delete_outline_rounded,
                  size: 15, color: AppColors.error),
              SizedBox(width: 10),
              Text('Delete',
                  style: TextStyle(fontSize: 13, color: AppColors.error)),
            ]),
          ),
        ],
      ],
      icon: const Icon(Icons.more_vert_rounded,
          size: 16, color: AppColors.textSecondary),
      padding: EdgeInsets.zero,
      splashRadius: 14,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    );
  }
}

class _InlineAddButton extends StatelessWidget {
  const _InlineAddButton({
    required this.depth,
    required this.onAddSubCategory,
    required this.onAddService,
  });

  final int depth;
  final VoidCallback onAddSubCategory;
  final VoidCallback onAddService;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(left: (depth + 1) * 20.0, bottom: 4),
      child: PopupMenuButton<String>(
        onSelected: (v) {
          if (v == 'sub') onAddSubCategory();
          if (v == 'svc') onAddService();
        },
        offset: const Offset(0, -8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        itemBuilder: (_) => [
          const PopupMenuItem(
            value: 'sub',
            height: 36,
            child: Row(children: [
              Icon(Icons.create_new_folder_outlined,
                  size: 15, color: AppColors.textSecondary),
              SizedBox(width: 10),
              Text('Add Sub-Category',
                  style: TextStyle(fontSize: 13, color: AppColors.textPrimary)),
            ]),
          ),
          const PopupMenuItem(
            value: 'svc',
            height: 36,
            child: Row(children: [
              Icon(Icons.shopping_bag_outlined,
                  size: 15, color: AppColors.textSecondary),
              SizedBox(width: 10),
              Text('Add Service Here',
                  style: TextStyle(fontSize: 13, color: AppColors.textPrimary)),
            ]),
          ),
        ],
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: const Color(0xFFF8F9FA),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: AppColors.border),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.add_rounded, size: 14, color: AppColors.textSecondary),
              SizedBox(width: 6),
              Text(
                'Add Item',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HierarchyBadge extends StatelessWidget {
  const _HierarchyBadge(this.label, this.color);
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(right: 6),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withAlpha(25),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withAlpha(80)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

class _VendorSortOrderControls extends StatelessWidget {
  const _VendorSortOrderControls({
    required this.position,
    required this.siblingCount,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onReposition,
  });

  final int position;
  final int siblingCount;
  final VoidCallback onMoveUp;
  final VoidCallback onMoveDown;
  final void Function(int targetPosition) onReposition;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          icon: const Icon(Icons.keyboard_arrow_up_rounded, size: 17),
          tooltip: 'Move up',
          color: AppColors.textSecondary,
          visualDensity: VisualDensity.compact,
          onPressed: position > 0 ? onMoveUp : null,
        ),
        _PositionPicker(
          position: position,
          siblingCount: siblingCount,
          onSelect: onReposition,
        ),
        IconButton(
          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 17),
          tooltip: 'Move down',
          color: AppColors.textSecondary,
          visualDensity: VisualDensity.compact,
          onPressed: position < siblingCount - 1 ? onMoveDown : null,
        ),
      ],
    );
  }
}

class _PositionPicker extends StatelessWidget {
  const _PositionPicker({
    required this.position,
    required this.siblingCount,
    required this.onSelect,
  });

  final int position;
  final int siblingCount;
  final void Function(int targetPosition) onSelect;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Jump to position',
      child: PopupMenuButton<int>(
        tooltip: '',
        onSelected: onSelect,
        offset: const Offset(0, 28),
        itemBuilder: (_) => [
          for (int p = 0; p < siblingCount; p++)
            if (p != position)
              PopupMenuItem<int>(
                value: p,
                height: 36,
                child: Text(
                  'Position ${p + 1}',
                  style: const TextStyle(fontSize: 13),
                ),
              ),
        ],
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            color: AppColors.primary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: AppColors.primary.withValues(alpha: 0.25),
            ),
          ),
          child: Text(
            '${position + 1}',
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: AppColors.primary,
            ),
          ),
        ),
      ),
    );
  }
}

class _VendorAvailabilityActionBtn extends StatelessWidget {
  const _VendorAvailabilityActionBtn({
    required this.availabilityStatus,
    required this.hasLocationRestriction,
    required this.onTap,
  });

  final String availabilityStatus;
  final bool hasLocationRestriction;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final isUnavailable = availabilityStatus == 'temporarily_unavailable' ||
        availabilityStatus == 'unavailable';
    final isHidden = availabilityStatus == 'hidden';
    final isLocationWise =
        hasLocationRestriction && !isUnavailable && !isHidden;

    final String tooltip = isLocationWise
        ? 'Location-wise Availability — click to change'
        : isUnavailable
            ? 'Temporarily unavailable — click to change'
            : isHidden
                ? 'Hidden — click to change'
                : 'Active — click to set availability';

    final (IconData icon, Color iconColor, Color bgColor) = isLocationWise
        ? (
            Icons.location_on_rounded,
            const Color(0xFF6366F1),
            const Color(0xFFEEF2FF),
          )
        : isUnavailable
            ? (
                Icons.pause_circle_outline_rounded,
                const Color(0xFFF59E0B),
                const Color(0xFFFFFBEB),
              )
            : isHidden
                ? (
                    Icons.visibility_off_outlined,
                    AppColors.textSecondary,
                    const Color(0xFFF0F0F0),
                  )
                : (
                    Icons.check_circle_outline_rounded,
                    AppColors.success,
                    const Color(0xFFE8F5E9),
                  );

    return _TreeActionBtn(
      icon: icon,
      tooltip: tooltip,
      onTap: onTap,
      iconColor: iconColor,
      bgColor: bgColor,
    );
  }
}

class _TreeActionBtn extends StatelessWidget {
  const _TreeActionBtn({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    required this.iconColor,
    required this.bgColor,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final Color iconColor;
  final Color bgColor;

  @override
  Widget build(BuildContext context) {
    final disabled = onTap == null;
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: disabled ? const Color(0xFFF3F3F3) : bgColor,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Icon(
            icon,
            size: 18,
            color: disabled ? AppColors.textSecondary : iconColor,
          ),
        ),
      ),
    );
  }
}

// ── Name Prompt Dialog ────────────────────────────────────────────────────────

Future<String?> _promptName(
  BuildContext context, {
  required String title,
  String? initial,
}) {
  return showDialog<String>(
    context: context,
    builder: (ctx) => _NamePromptDialog(title: title, initial: initial),
  );
}

class _NamePromptDialog extends StatefulWidget {
  const _NamePromptDialog({required this.title, this.initial});
  final String title;
  final String? initial;

  @override
  State<_NamePromptDialog> createState() => _NamePromptDialogState();
}

class _NamePromptDialogState extends State<_NamePromptDialog> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initial ?? '');
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        textInputAction: TextInputAction.done,
        onSubmitted: (v) {
          if (v.trim().isNotEmpty) Navigator.of(context).pop(v.trim());
        },
        decoration: InputDecoration(
          hintText: 'Category name',
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          isDense: true,
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.of(context).pop(null),
            child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            final v = _ctrl.text.trim();
            if (v.isNotEmpty) Navigator.of(context).pop(v);
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}

// ── Shared helpers ────────────────────────────────────────────────────────────

class _PanelHeader extends StatelessWidget {
  const _PanelHeader({required this.title, this.trailing});
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
          if (trailing != null) ...[
            const Spacer(),
            trailing!,
          ],
        ],
      ),
    );
  }
}

class _EmptySelection extends StatelessWidget {
  const _EmptySelection();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.storefront_outlined,
              size: 56, color: AppColors.textSecondary),
          SizedBox(height: 16),
          Text(
            'Select a vendor',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w500,
              color: AppColors.textSecondary,
            ),
          ),
          SizedBox(height: 4),
          Text(
            'Choose a vendor from the left panel to view their custom services.',
            style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }
}

// ── Public entry point for embedding vendor services UI in other pages ─────────

class AdminVendorServicesTab extends StatelessWidget {
  const AdminVendorServicesTab({
    super.key,
    required this.vendorId,
    required this.vendorName,
  });
  final String vendorId;
  final String vendorName;

  @override
  Widget build(BuildContext context) {
    return _VendorServiceCenterPanel(
      key: ValueKey(vendorId),
      vendorId: vendorId,
      vendorName: vendorName,
    );
  }
}
