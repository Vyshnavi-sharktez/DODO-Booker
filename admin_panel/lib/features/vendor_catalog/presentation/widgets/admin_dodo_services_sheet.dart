import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../../core/theme/app_theme.dart';

const _kCatColors = [
  Color(0xFF4A90D9),
  Color(0xFFE67E22),
  Color(0xFF27AE60),
  Color(0xFF8E44AD),
  Color(0xFFE74C3C),
  Color(0xFF16A085),
  Color(0xFFF39C12),
  Color(0xFF2980B9),
  Color(0xFFC0392B),
  Color(0xFF1ABC9C),
];

IconData _iconFor(String name) {
  final n = name.toLowerCase();
  if (n.contains('clean')) return Icons.cleaning_services_rounded;
  if (n.contains('ac') || n.contains('appliance')) return Icons.ac_unit_rounded;
  if (n.contains('plumb')) return Icons.plumbing_rounded;
  if (n.contains('pest')) return Icons.bug_report_rounded;
  if (n.contains('electric')) return Icons.electrical_services_rounded;
  if (n.contains('carpen')) return Icons.carpenter_rounded;
  if (n.contains('paint')) return Icons.format_paint_rounded;
  if (n.contains('garden') || n.contains('lawn')) return Icons.yard_rounded;
  if (n.contains('security') || n.contains('cctv')) return Icons.security_rounded;
  if (n.contains('repair') || n.contains('fix')) return Icons.build_rounded;
  return Icons.home_repair_service_rounded;
}

class AdminCatalogNode {
  final String id;
  final String name;
  final String? description;
  final String? imageUrl;
  final double basePrice;
  final bool isBookable;
  final String? parentId;
  final int sortOrder;

  const AdminCatalogNode({
    required this.id,
    required this.name,
    this.description,
    this.imageUrl,
    this.basePrice = 0,
    required this.isBookable,
    this.parentId,
    this.sortOrder = 0,
  });

  factory AdminCatalogNode.fromMap(Map<String, dynamic> map) {
    return AdminCatalogNode(
      id: map['id'] as String,
      name: (map['name'] as String?) ?? '',
      description: map['description'] as String?,
      imageUrl: map['image_url'] as String?,
      basePrice: (map['base_price'] as num?)?.toDouble() ?? 0.0,
      isBookable: (map['is_bookable'] as bool?) ?? false,
      parentId: map['parent_id'] as String?,
      sortOrder: (map['sort_order'] as num?)?.toInt() ?? 0,
    );
  }
}

List<AdminCatalogNode> _collectBookableDescendants(
  String? parentId,
  Map<String?, List<AdminCatalogNode>> childrenMap,
) {
  final result = <AdminCatalogNode>[];
  for (final child in childrenMap[parentId] ?? []) {
    if (child.isBookable) result.add(child);
    result.addAll(_collectBookableDescendants(child.id, childrenMap));
  }
  return result;
}

Future<bool> checkAndConfirmVendorSubscriptionLimit(
  BuildContext context, {
  required String vendorId,
  String? targetRootCategoryName,
}) async {
  try {
    final client = Supabase.instance.client;
    final subRaw = await client
        .from('vendor_subscriptions')
        .select(
            'id, status, subscription_permissions, subscription_plans(id, name, permissions)')
        .eq('vendor_id', vendorId)
        .isFilter('catalog_node_id', null)
        .eq('status', 'active')
        .order('created_at', ascending: false)
        .limit(1);
    final nodesRaw = await client
        .rpc('get_vendor_catalog_tree', params: {'p_vendor_id': vendorId});
    final catsRaw = await client
        .from('vendor_categories')
        .select('id, name, is_placeholder')
        .eq('vendor_id', vendorId);
    final servicesRaw = await client
        .from('vendor_service_requests')
        .select('id, status, request_type, vendor_category_id')
        .eq('vendor_id', vendorId)
        .eq('request_type', 'new_service')
        .inFilter('status', ['completed', 'pending_deletion', 'pending']);

    final subList = List<Map<String, dynamic>>.from(subRaw as List);
    final ownNodes = List<Map<String, dynamic>>.from(nodesRaw as List);
    final cats = List<Map<String, dynamic>>.from(catsRaw as List);
    final services = List<Map<String, dynamic>>.from(servicesRaw as List);

    final sub = subList.firstOrNull;
    final snapshotPerms =
        sub?['subscription_permissions'] as Map<String, dynamic>?;
    final planPerms = (sub?['subscription_plans']
        as Map<String, dynamic>?)?['permissions'] as Map<String, dynamic>?;
    final effectivePerms = snapshotPerms ?? planPerms ?? <String, dynamic>{};

    final rawMax = effectivePerms['max_custom_services'];
    final int? limit = rawMax is num
        ? rawMax.toInt()
        : (rawMax is String ? int.tryParse(rawMax) : null);

    final activeCatIds = services
        .map((r) => r['vendor_category_id'] as String?)
        .whereType<String>()
        .toSet();

    final usedRoots = ownNodes
            .where((n) =>
                n['parent_id'] == null &&
                ((n['is_shared'] as bool?) != true) &&
                n['catalog_parent_id'] == null)
            .length +
        cats
            .where((c) =>
                ((c['is_placeholder'] as bool?) != true) &&
                activeCatIds.contains(c['id'] as String))
            .length;

    if (limit != null && usedRoots >= limit) {
      if (!context.mounted) return false;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          title: const Text(
            'Category Limit Reached',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          content: Text(
            'This vendor\'s subscription only allows $limit '
            '${limit == 1 ? 'category' : 'categories'} '
            '($usedRoots of $limit used). Do you still want to add?',
            style: const TextStyle(fontSize: 13.5),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style: FilledButton.styleFrom(backgroundColor: AppColors.primary),
              child: const Text('Yes, Add'),
            ),
          ],
        ),
      );
      return confirmed == true;
    }
  } catch (_) {}
  return true;
}

Future<void> showAdminDodoServicesSheet(
  BuildContext context, {
  required String vendorId,
  required VoidCallback onChanged,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _AdminDodoServicesSheet(
      vendorId: vendorId,
      onChanged: onChanged,
    ),
  );
}

class _AdminDodoServicesSheet extends StatefulWidget {
  const _AdminDodoServicesSheet({
    required this.vendorId,
    required this.onChanged,
  });

  final String vendorId;
  final VoidCallback onChanged;

  @override
  State<_AdminDodoServicesSheet> createState() =>
      _AdminDodoServicesSheetState();
}

class _AdminDodoServicesSheetState extends State<_AdminDodoServicesSheet> {
  final _client = Supabase.instance.client;
  final _searchCtrl = TextEditingController();
  String _query = '';
  final Set<String> _bulkCategories = {};
  final Set<String> _cloningIds = {};
  final Set<String> _justClonedIds = {};

  bool _loading = true;
  String? _error;
  List<AdminCatalogNode> _allNodes = [];
  Set<String> _clonedIds = {};
  Map<String, Map<String, dynamic>> _vendorCatMap = {};
  RealtimeChannel? _realtimeChannel;

  final _navStack = <({String id, String name})>[];

  String? get _currentParentId =>
      _navStack.isEmpty ? null : _navStack.last.id;

  void _pushNode(String id, String name) =>
      setState(() => _navStack.add((id: id, name: name)));

  void _popToRoot() => setState(() => _navStack.clear());

  void _popToIndex(int index) =>
      setState(() => _navStack.removeRange(index + 1, _navStack.length));

  @override
  void initState() {
    super.initState();
    _loadData();
    _subscribeRealtime();
  }

  void _subscribeRealtime() {
    _realtimeChannel = _client
        .channel('admin-dodo-sheet-${widget.vendorId}')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'vendor_service_requests',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'vendor_id',
            value: widget.vendorId,
          ),
          callback: (_) => _loadData(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'vendor_categories',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'vendor_id',
            value: widget.vendorId,
          ),
          callback: (_) => _loadData(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'vendor_catalog_nodes',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'vendor_id',
            value: widget.vendorId,
          ),
          callback: (_) => _loadData(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'catalog_nodes',
          callback: (_) => _loadData(),
        )
        .subscribe();
  }

  @override
  void dispose() {
    if (_realtimeChannel != null) {
      _client.removeChannel(_realtimeChannel!);
      _realtimeChannel = null;
    }
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    try {
      final treeRaw = await _client.rpc('get_catalog_tree_for_vendor');
      final clonedRaw = await _client.rpc(
        'get_vendor_cloned_source_ids',
        params: {'p_vendor_id': widget.vendorId},
      );
      final catsRaw = await _client
          .from('vendor_categories')
          .select('id, name, icon_url, is_placeholder')
          .eq('vendor_id', widget.vendorId);

      final rawNodes = List<Map<String, dynamic>>.from(treeRaw as List);
      final rawCloned = List<Map<String, dynamic>>.from(clonedRaw as List);
      final rawCats = List<Map<String, dynamic>>.from(catsRaw as List);

      if (!mounted) return;
      setState(() {
        _allNodes = rawNodes.map(AdminCatalogNode.fromMap).toList();
        _clonedIds = {
          for (final r in rawCloned) r['source_id'] as String,
        };
        _vendorCatMap = {
          for (final c in rawCats)
            ((c['name'] as String?) ?? '').toLowerCase(): c,
        };
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<String?> _findOrCreateVendorCategory(
    String name, {
    String? iconUrl,
  }) async {
    final normalizedIcon =
        (iconUrl != null && iconUrl.trim().isNotEmpty) ? iconUrl.trim() : null;
    final existing = _vendorCatMap[name.toLowerCase()];
    final existingIcon = (existing?['icon_url'] as String?)?.trim();
    final needsIconBackfill = existing != null &&
        (existingIcon == null || existingIcon.isEmpty) &&
        normalizedIcon != null;
    if (existing != null && !needsIconBackfill) {
      return existing['id'] as String?;
    }
    final data = await _client.rpc(
      'find_or_create_vendor_category',
      params: {
        'p_vendor_id': widget.vendorId,
        'p_name': name,
        if (normalizedIcon != null) 'p_icon_url': normalizedIcon,
      },
    );
    final rows = data as List;
    if (rows.isEmpty) return null;
    return (rows.first as Map<String, dynamic>)['category_id'] as String?;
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

  Future<void> _cloneNodes({
    required String vendorCatName,
    String? rootImageUrl,
    required List<AdminCatalogNode> nodes,
    required Set<String> clonedIds,
    bool isBulk = false,
  }) async {
    final toAdd = nodes
        .where(
            (n) => !clonedIds.contains(n.id) && !_justClonedIds.contains(n.id))
        .toList();
    if (toAdd.isEmpty) return;

    final allowed = await checkAndConfirmVendorSubscriptionLimit(
      context,
      vendorId: widget.vendorId,
      targetRootCategoryName: vendorCatName,
    );
    if (!allowed || !mounted) return;

    if (isBulk && mounted) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          title: Text('Add all from $vendorCatName?'),
          content: Text(
              'Add ${toAdd.length} service${toAdd.length == 1 ? '' : 's'} from "$vendorCatName" to this vendor\'s catalog?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Add All'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    final busyKey = isBulk ? vendorCatName : toAdd.first.id;
    setState(() {
      if (isBulk) {
        _bulkCategories.add(busyKey);
      } else {
        _cloningIds.add(busyKey);
      }
    });

    try {
      final categoryId = await _findOrCreateVendorCategory(
        vendorCatName,
        iconUrl: rootImageUrl,
      );

      for (final n in toAdd) {
        await _client.rpc(
          'clone_dodo_service_to_vendor',
          params: {
            'p_vendor_id': widget.vendorId,
            'p_catalog_node_id': n.id,
            if (categoryId != null) 'p_vendor_category_id': categoryId,
          },
        );
      }

      widget.onChanged();
      await _loadData();

      if (mounted) {
        setState(() {
          if (isBulk) {
            _bulkCategories.remove(busyKey);
          } else {
            _cloningIds.remove(busyKey);
          }
          _justClonedIds.addAll(toAdd.map((n) => n.id));
        });
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Row(children: [
            const Icon(Icons.check_circle_rounded,
                color: Colors.white, size: 16),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                '${toAdd.length} service${toAdd.length == 1 ? '' : 's'} from $vendorCatName added',
              ),
            ),
          ]),
          backgroundColor: AppColors.success,
          duration: const Duration(seconds: 2),
        ));
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          if (isBulk) {
            _bulkCategories.remove(busyKey);
          } else {
            _cloningIds.remove(busyKey);
          }
        });
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Could not add services: $e'),
          backgroundColor: AppColors.error,
          duration: const Duration(seconds: 3),
        ));
      }
    }
  }

  Future<void> _removeNodes({
    required String vendorCatName,
    required List<AdminCatalogNode> nodes,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: Text('Remove from $vendorCatName?'),
        content: Text(
          'Remove all ${nodes.length} service${nodes.length == 1 ? '' : 's'} from "$vendorCatName"?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            child: const Text('Remove All'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final sourceIds = nodes.map((n) => n.id).toList();
    setState(() => _bulkCategories.add(vendorCatName));
    try {
      final rows = await _client
          .from('vendor_service_requests')
          .select('id, status, vendor_category_id')
          .eq('vendor_id', widget.vendorId)
          .eq('request_type', 'new_service')
          .inFilter('source_catalog_node_id', sourceIds)
          .not('status', 'in', '(deleted,rejected)');
      final toRemove = List<Map<String, dynamic>>.from(rows as List);

      String? categoryId = toRemove
              .map((r) => r['vendor_category_id'] as String?)
              .whereType<String>()
              .firstOrNull ??
          _vendorCatMap[vendorCatName.toLowerCase()]?['id'] as String?;

      for (final r in toRemove) {
        final reqId = r['id'] as String;
        await _client.rpc('delete_vendor_service_request', params: {
          'p_request_id': reqId,
          'p_vendor_id': widget.vendorId,
        });
      }

      if (categoryId != null) {
        try {
          final remaining = await _countServicesInCategory(categoryId);
          if (remaining == 0) {
            await _client
                .from('vendor_categories')
                .delete()
                .eq('id', categoryId)
                .eq('vendor_id', widget.vendorId);
          }
        } catch (_) {}
      }

      widget.onChanged();
      await _loadData();

      if (mounted) {
        setState(() {
          _bulkCategories.remove(vendorCatName);
          _justClonedIds.removeAll(sourceIds);
        });
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Row(children: [
            const Icon(Icons.check_circle_rounded,
                color: Colors.white, size: 16),
            const SizedBox(width: 8),
            Flexible(
              child: Text('Services removed from $vendorCatName'),
            ),
          ]),
          backgroundColor: AppColors.success,
          duration: const Duration(seconds: 2),
        ));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _bulkCategories.remove(vendorCatName));
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Could not remove services: $e'),
          backgroundColor: AppColors.error,
          duration: const Duration(seconds: 3),
        ));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final clonedIds = {
      ..._clonedIds,
      ..._justClonedIds,
    };

    return DraggableScrollableSheet(
      initialChildSize: 0.9,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      builder: (ctx, scrollCtrl) => Container(
        decoration: const BoxDecoration(
          color: AppColors.background,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: Column(
          children: [
            Container(
              margin: const EdgeInsets.only(top: 12, bottom: 4),
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: const Color(0xFFD0CBBF),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Container(
              color: Colors.white,
              padding: const EdgeInsets.fromLTRB(20, 10, 16, 10),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Available Services',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 240,
                    height: 36,
                    child: TextField(
                      controller: _searchCtrl,
                      onChanged: (v) => setState(() => _query = v),
                      decoration: InputDecoration(
                        hintText: 'Search services...',
                        prefixIcon: const Icon(Icons.search_rounded,
                            size: 17, color: AppColors.textSecondary),
                        suffixIcon: _query.isNotEmpty
                            ? GestureDetector(
                                onTap: () {
                                  _searchCtrl.clear();
                                  setState(() => _query = '');
                                },
                                child: const Icon(Icons.close_rounded,
                                    size: 15, color: AppColors.textSecondary),
                              )
                            : null,
                        isDense: true,
                        contentPadding:
                            const EdgeInsets.symmetric(vertical: 8),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide:
                              const BorderSide(color: AppColors.border),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide:
                              const BorderSide(color: AppColors.border),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: () => Navigator.of(context).pop(),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: AppColors.border),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? Center(
                          child: Text('Error loading services: $_error',
                              style: const TextStyle(color: AppColors.error)),
                        )
                      : _buildBody(_allNodes, clonedIds, scrollCtrl),
            ),
          ],
        ),
      ),
    );
  }

  static AdminCatalogNode? _rootNodeOf(
      String nodeId, Map<String, AdminCatalogNode> nodeMap) {
    var current = nodeMap[nodeId];
    var steps = 0;
    while (current?.parentId != null && steps < 20) {
      final parent = nodeMap[current!.parentId!];
      if (parent == null) break;
      current = parent;
      steps++;
    }
    return current;
  }

  Widget _buildBody(
    List<AdminCatalogNode> allNodes,
    Set<String> clonedIds,
    ScrollController scrollCtrl,
  ) {
    final nodeMap = {for (final n in allNodes) n.id: n};
    final childrenMap = <String?, List<AdminCatalogNode>>{};
    for (final n in allNodes) {
      childrenMap.putIfAbsent(n.parentId, () => []).add(n);
    }

    if (_query.trim().isNotEmpty) {
      return _buildSearchBody(allNodes, clonedIds, scrollCtrl);
    }
    return _buildTreeBody(nodeMap, childrenMap, clonedIds, scrollCtrl);
  }

  Widget _buildSearchBody(
    List<AdminCatalogNode> allNodes,
    Set<String> clonedIds,
    ScrollController scrollCtrl,
  ) {
    final q = _query.trim().toLowerCase();
    final results = allNodes
        .where((n) =>
            n.isBookable &&
            (n.name.toLowerCase().contains(q) ||
                (n.description?.toLowerCase().contains(q) ?? false)))
        .toList();

    if (results.isEmpty) {
      return const Center(
        child: Text('No services found',
            style: TextStyle(fontSize: 14, color: AppColors.textSecondary)),
      );
    }

    final nodeMap = {for (final n in allNodes) n.id: n};

    return ListView.separated(
      controller: scrollCtrl,
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: results.length,
      separatorBuilder: (_, _) => const Divider(
          height: 1, color: AppColors.border, indent: 16, endIndent: 16),
      itemBuilder: (_, i) {
        final node = results[i];
        final isCloned = clonedIds.contains(node.id);
        final isCloning = _cloningIds.contains(node.id);
        final rootNode = _rootNodeOf(node.id, nodeMap);
        final rootName = rootNode?.name ?? '';
        return _ServiceNodeTile(
          node: node,
          isCloned: isCloned,
          isCloning: isCloning,
          onClone: (isCloned || isCloning)
              ? null
              : () => _cloneNodes(
                    vendorCatName: rootName.isNotEmpty ? rootName : node.name,
                    rootImageUrl: rootNode?.imageUrl,
                    nodes: [node],
                    clonedIds: clonedIds,
                  ),
        );
      },
    );
  }

  Widget _buildTreeBody(
    Map<String, AdminCatalogNode> nodeMap,
    Map<String?, List<AdminCatalogNode>> childrenMap,
    Set<String> clonedIds,
    ScrollController scrollCtrl,
  ) {
    final children = childrenMap[_currentParentId] ?? [];
    if (children.isEmpty) {
      return const Center(
        child: Text('No services available',
            style: TextStyle(fontSize: 14, color: AppColors.textSecondary)),
      );
    }

    final categories = <AdminCatalogNode>[];
    final leafServices = <AdminCatalogNode>[];

    for (final child in children) {
      final hasChildren = childrenMap.containsKey(child.id);
      if (hasChildren) {
        categories.add(child);
      } else if (child.isBookable) {
        leafServices.add(child);
      }
    }

    final rootNode = _navStack.isNotEmpty ? nodeMap[_navStack.first.id] : null;
    final rootCatName = _navStack.isNotEmpty ? _navStack.first.name : null;
    final isAtRoot = _navStack.isEmpty;
    final showServicesHeader = leafServices.isNotEmpty;
    final totalItems = categories.length +
        (showServicesHeader ? 1 + leafServices.length : 0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_navStack.isNotEmpty) _buildBreadcrumb(),
        Expanded(
          child: ListView.builder(
            controller: scrollCtrl,
            padding: const EdgeInsets.only(top: 12, bottom: 24),
            itemCount: totalItems,
            itemBuilder: (_, i) {
              if (i < categories.length) {
                final cat = categories[i];
                final desc =
                    _collectBookableDescendants(cat.id, childrenMap);
                final clonedCount =
                    desc.where((n) => clonedIds.contains(n.id)).length;
                final vendorCat = _vendorCatMap[cat.name.toLowerCase()];
                final isPlaceholder =
                    (vendorCat?['is_placeholder'] as bool?) ?? false;
                final rootJoined = isAtRoot &&
                    vendorCat != null &&
                    (isPlaceholder || clonedCount > 0);
                final allAdded = rootJoined ||
                    (desc.isNotEmpty && clonedCount >= desc.length);
                return Padding(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 4),
                  child: _CatNodeTile(
                    node: cat,
                    totalServices: desc.length,
                    clonedServices: clonedCount,
                    colorIndex: i,
                    isBusy: _bulkCategories.contains(cat.name),
                    allAdded: allAdded,
                    isRoot: isAtRoot,
                    onDrill: () => _pushNode(cat.id, cat.name),
                    onAddAll: desc.isEmpty
                        ? null
                        : () => _cloneNodes(
                              vendorCatName: rootCatName ?? cat.name,
                              rootImageUrl:
                                  isAtRoot ? cat.imageUrl : rootNode?.imageUrl,
                              nodes: desc,
                              clonedIds: clonedIds,
                              isBulk: true,
                            ),
                    onRemoveAll: desc.isEmpty
                        ? null
                        : () => _removeNodes(
                              vendorCatName: rootCatName ?? cat.name,
                              nodes: desc,
                            ),
                  ),
                );
              }

              if (showServicesHeader && i == categories.length) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
                  child: Text(
                    categories.isEmpty ? 'Services' : 'Services at this level',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textSecondary,
                      letterSpacing: 0.5,
                    ),
                  ),
                );
              }

              final svcIdx =
                  i - categories.length - (showServicesHeader ? 1 : 0);
              final svc = leafServices[svcIdx];
              final isCloned = clonedIds.contains(svc.id);
              final isCloning = _cloningIds.contains(svc.id);
              return _ServiceNodeTile(
                node: svc,
                isCloned: isCloned,
                isCloning: isCloning,
                onClone: (isCloned || isCloning)
                    ? null
                    : () => _cloneNodes(
                          vendorCatName: rootCatName ?? svc.name,
                          rootImageUrl:
                              isAtRoot ? svc.imageUrl : rootNode?.imageUrl,
                          nodes: [svc],
                          clonedIds: clonedIds,
                        ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildBreadcrumb() {
    return Container(
      color: Colors.white,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            GestureDetector(
              onTap: _popToRoot,
              child: const Text(
                'All',
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: AppColors.primary),
              ),
            ),
            for (int i = 0; i < _navStack.length; i++) ...[
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 4),
                child: Icon(Icons.chevron_right_rounded,
                    size: 16, color: AppColors.textSecondary),
              ),
              GestureDetector(
                onTap: i < _navStack.length - 1 ? () => _popToIndex(i) : null,
                child: Text(
                  _navStack[i].name,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: i == _navStack.length - 1
                        ? AppColors.textPrimary
                        : AppColors.primary,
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

class _CatNodeTile extends StatelessWidget {
  const _CatNodeTile({
    required this.node,
    required this.totalServices,
    required this.clonedServices,
    required this.colorIndex,
    required this.isBusy,
    required this.allAdded,
    required this.isRoot,
    required this.onDrill,
    this.onAddAll,
    this.onRemoveAll,
  });

  final AdminCatalogNode node;
  final int totalServices;
  final int clonedServices;
  final int colorIndex;
  final bool isBusy;
  final bool allAdded;
  final bool isRoot;
  final VoidCallback onDrill;
  final VoidCallback? onAddAll;
  final VoidCallback? onRemoveAll;

  @override
  Widget build(BuildContext context) {
    final catColor = _kCatColors[colorIndex % _kCatColors.length];
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onDrill,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: catColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(_iconFor(node.name), size: 18, color: catColor),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      node.name,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    if (totalServices > 0)
                      Text(
                        isRoot
                            ? (allAdded
                                ? '$totalServices services · Joined'
                                : '$totalServices services')
                            : (clonedServices > 0
                                ? '$totalServices services · $clonedServices added'
                                : '$totalServices services'),
                        style: const TextStyle(
                            fontSize: 12.5, color: AppColors.textSecondary),
                      ),
                  ],
                ),
              ),
              if (onAddAll != null || onRemoveAll != null) ...[
                _AddAllButton(
                  isBusy: isBusy,
                  allAdded: allAdded,
                  onTap: allAdded ? onRemoveAll : onAddAll,
                ),
                const SizedBox(width: 6),
              ],
              const Icon(Icons.chevron_right_rounded,
                  size: 20, color: AppColors.textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}

class _ServiceNodeTile extends StatelessWidget {
  const _ServiceNodeTile({
    required this.node,
    required this.isCloned,
    required this.isCloning,
    this.onClone,
  });

  final AdminCatalogNode node;
  final bool isCloned;
  final bool isCloning;
  final VoidCallback? onClone;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 3),
      child: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.border),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            _Thumb(imageUrl: node.imageUrl, name: node.name),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    node.name,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      color: AppColors.textPrimary,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (node.description?.isNotEmpty == true)
                    Text(
                      node.description!,
                      style: const TextStyle(
                          fontSize: 12.5, color: AppColors.textSecondary),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  '₹${node.basePrice.toStringAsFixed(0)}',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 5),
                _CloneButton(
                    isCloned: isCloned, isCloning: isCloning, onTap: onClone),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _CloneButton extends StatelessWidget {
  const _CloneButton(
      {required this.isCloned, required this.isCloning, this.onTap});

  final bool isCloned;
  final bool isCloning;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    if (isCloning) {
      return const SizedBox(
        width: 18,
        height: 18,
        child: CircularProgressIndicator(
            strokeWidth: 2, color: AppColors.primary),
      );
    }
    if (isCloned) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: AppColors.success.withAlpha(20),
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: AppColors.success.withAlpha(80)),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.check_rounded, size: 12, color: AppColors.success),
            SizedBox(width: 3),
            Text('Added',
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AppColors.success)),
          ],
        ),
      );
    }
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: AppColors.primary),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.add_rounded, size: 12, color: AppColors.primary),
            SizedBox(width: 3),
            Text('Clone',
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AppColors.primary)),
          ],
        ),
      ),
    );
  }
}

class _AddAllButton extends StatelessWidget {
  const _AddAllButton(
      {required this.isBusy, required this.allAdded, required this.onTap});

  final bool isBusy;
  final bool allAdded;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    if (isBusy) {
      return const Padding(
        padding: EdgeInsets.symmetric(horizontal: 12),
        child: SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(
              strokeWidth: 2, color: AppColors.primary),
        ),
      );
    }
    if (allAdded) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: AppColors.success.withAlpha(20),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: AppColors.success.withAlpha(80)),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.check_rounded, size: 12, color: AppColors.success),
                SizedBox(width: 4),
                Text('All Added',
                    style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.success)),
              ],
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: AppColors.primary),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.add_rounded, size: 13, color: AppColors.primary),
              SizedBox(width: 3),
              Text('Add All',
                  style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.primary)),
            ],
          ),
        ),
      ),
    );
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({this.imageUrl, required this.name});
  final String? imageUrl;
  final String name;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: Container(
        width: 36,
        height: 36,
        color: const Color(0xFFEDE8DF),
        child: imageUrl != null && imageUrl!.isNotEmpty
            ? Image.network(
                imageUrl!,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => _initial(),
              )
            : _initial(),
      ),
    );
  }

  Widget _initial() => Center(
        child: Text(
          name.isNotEmpty ? name[0].toUpperCase() : '?',
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: AppColors.textSecondary,
          ),
        ),
      );
}
