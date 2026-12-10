import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../auth/presentation/providers/auth_controller.dart';
import '../../../subscription/presentation/providers/subscription_provider.dart';
import '../../domain/models/catalog_node.dart';
import '../../domain/models/vendor_category_model.dart';
import '../providers/services_provider.dart';
import '../widgets/vendor_hierarchy_tree.dart';

// ── Colour palette mirrors services_page.dart ─────────────────────────────────
const _kCatColors = [
  Color(0xFF4A90D9), Color(0xFFE67E22), Color(0xFF27AE60),
  Color(0xFF8E44AD), Color(0xFFE74C3C), Color(0xFF16A085),
  Color(0xFFF39C12), Color(0xFF2980B9), Color(0xFFC0392B), Color(0xFF1ABC9C),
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

// ── Tree helper ───────────────────────────────────────────────────────────────

List<CatalogNode> _collectBookableDescendants(
  String? parentId,
  Map<String?, List<CatalogNode>> childrenMap,
) {
  final result = <CatalogNode>[];
  for (final child in childrenMap[parentId] ?? []) {
    if (child.isBookable) result.add(child);
    result.addAll(_collectBookableDescendants(child.id, childrenMap));
  }
  return result;
}

// ── Entry point ───────────────────────────────────────────────────────────────

Future<void> showDodoServicesSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const _DodoServicesSheet(),
  );
}

// ── Sheet ─────────────────────────────────────────────────────────────────────

class _DodoServicesSheet extends ConsumerStatefulWidget {
  const _DodoServicesSheet();

  @override
  ConsumerState<_DodoServicesSheet> createState() => _DodoServicesSheetState();
}

class _DodoServicesSheetState extends ConsumerState<_DodoServicesSheet> {
  final _searchCtrl = TextEditingController();
  String _query = '';
  final Set<String> _bulkCategories = {};
  final Set<String> _cloningIds = {};
  final Set<String> _justClonedIds = {};
  // Optimistic root-category tracking: root names added in this session but
  // not yet reflected in myVendorCategoriesProvider. Prevents the race where
  // multiple rapid "Add" taps on a new root all pass the category-limit check.
  final Set<String> _pendingNewRoots = {};

  /// Breadcrumb stack — empty means we're at root level.
  final _navStack = <({String id, String name})>[];

  String? get _currentParentId =>
      _navStack.isEmpty ? null : _navStack.last.id;

  void _pushNode(String id, String name) =>
      setState(() => _navStack.add((id: id, name: name)));

  void _popToRoot() => setState(() => _navStack.clear());

  void _popToIndex(int index) =>
      setState(() => _navStack.removeRange(index + 1, _navStack.length));

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  // ── Clone logic ─────────────────────────────────────────────────────────────

  Future<void> _cloneNodes({
    required String vendorCatName,
    String? rootImageUrl,
    required List<CatalogNode> nodes,
    required Set<String> clonedIds,
    bool isBulk = false,
  }) async {
    final user = ref.read(currentVendorUserProvider);
    if (user == null) return;

    final toAdd = nodes
        .where((n) => !clonedIds.contains(n.id) && !_justClonedIds.contains(n.id))
        .toList();
    if (toAdd.isEmpty) return;

    // Root-category limit check: only applies when joining a NEW root.
    final sub = ref.read(mySubscriptionProvider).valueOrNull;
    final limit = sub?.plan?.maxCustomServices;
    if (limit != null) {
      final cats = ref.read(myVendorCategoriesProvider).valueOrNull ?? [];
      final rootKey = vendorCatName.toLowerCase();
      // Treat a root that's already in-progress (optimistic) as joined.
      final alreadyJoined =
          cats.any((c) => c.name.toLowerCase() == rootKey) ||
          _pendingNewRoots.contains(rootKey);
      if (!alreadyJoined) {
        // Count all root categories: DODO clone roots (vendor_categories) +
        // custom tree roots (vendor_catalog_nodes with parent_id == null) +
        // optimistic in-progress roots from this session.
        final ownNodes =
            ref.read(vendorOwnNodesProvider(user.id)).valueOrNull ?? [];
        final allServices =
            ref.read(myServiceRequestsProvider).valueOrNull ?? [];
        final activeCatIds = allServices
            .where((r) =>
                r.vendorCategoryId != null &&
                r.isActiveCustomService &&
                !r.isAdminCreated)
            .map((r) => r.vendorCategoryId!)
            .toSet();
        final usedRoots =
            cats.where((c) => !c.isPlaceholder && activeCatIds.contains(c.id)).length +
            ownNodes.where((n) => n.parentId == null && !n.isShared).length +
            _pendingNewRoots.length;
        if (usedRoots >= limit) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(
                  'Category limit reached ($limit). Upgrade your plan to add more.'),
              backgroundColor: AppColors.error,
              duration: const Duration(seconds: 3),
            ));
          }
          return;
        }
        // Optimistically claim this root slot so concurrent taps are blocked.
        setState(() => _pendingNewRoots.add(rootKey));
      }
    }

    // Always confirm before bulk-adding all services.
    if (isBulk && mounted) {
      final categories =
          ref.read(myVendorCategoriesProvider).valueOrNull ?? [];
      final existingCat = categories
          .where((c) => c.name.toLowerCase() == vendorCatName.toLowerCase())
          .firstOrNull;
      final hasExisting = existingCat != null &&
          (ref.read(myServiceRequestsProvider).valueOrNull ?? []).any((s) =>
              s.vendorCategoryId == existingCat.id &&
              s.isNewService &&
              !s.isDeleted &&
              !s.isRejected);
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12)),
          title: Text('Add all from $vendorCatName?'),
          content: Text(hasExisting
              ? 'Add ${toAdd.length} service${toAdd.length == 1 ? '' : 's'} under your existing "$vendorCatName" category?'
              : 'Add ${toAdd.length} service${toAdd.length == 1 ? '' : 's'} from "$vendorCatName" to your catalog?'),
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
      final ds = ref.read(servicesDatasourceProvider);
      final categories =
          ref.read(myVendorCategoriesProvider).valueOrNull ?? [];
      final VendorCategoryModel? existingCat = categories
          .where((c) => c.name.toLowerCase() == vendorCatName.toLowerCase())
          .firstOrNull;
      final normalizedRootImage =
          (rootImageUrl != null && rootImageUrl.trim().isNotEmpty)
              ? rootImageUrl.trim()
              : null;
      final needsIconBackfill = existingCat != null &&
          (existingCat.iconUrl == null ||
              existingCat.iconUrl!.trim().isEmpty) &&
          normalizedRootImage != null;
      final categoryId = (existingCat != null && !needsIconBackfill)
          ? existingCat.id
          : await ds.findOrCreateVendorCategory(
              user.id,
              vendorCatName,
              iconUrl: normalizedRootImage,
            );

      await Future.wait(
        toAdd.map((n) =>
            ds.cloneDodoService(user.id, n.id, vendorCategoryId: categoryId)),
      );

      await ds.notifyAdminServiceSubmission(
        user.id,
        vendorCatName,
        toAdd.map((n) => n.name).toList(),
      );

      ref.invalidate(myServiceRequestsProvider);
      ref.invalidate(myVendorCategoriesProvider);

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
                '${toAdd.length} service${toAdd.length == 1 ? '' : 's'} from $vendorCatName submitted — pending admin approval',
              ),
            ),
          ]),
          backgroundColor: AppColors.success,
          duration: const Duration(seconds: 2),
        ));
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          if (isBulk) {
            _bulkCategories.remove(busyKey);
          } else {
            _cloningIds.remove(busyKey);
          }
          // Release the optimistic slot on failure.
          _pendingNewRoots.remove(vendorCatName.toLowerCase());
        });
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Could not add services. Please try again.'),
          backgroundColor: AppColors.error,
          duration: Duration(seconds: 3),
        ));
      }
    }
  }

  Future<void> _removeNodes({
    required String vendorCatName,
    required List<CatalogNode> nodes,
  }) async {
    final user = ref.read(currentVendorUserProvider);
    if (user == null) return;

    final allRequests =
        ref.read(myServiceRequestsProvider).valueOrNull ?? [];
    final sourceIds = nodes.map((n) => n.id).toSet();
    final pendingDeleteParentIds = {
      for (final r in allRequests)
        if (r.isDeleteService && r.isPending && r.parentRequestId != null)
          r.parentRequestId!,
    };

    final toRemove = allRequests
        .where((r) =>
            r.isNewService &&
            r.sourceCatalogNodeId != null &&
            sourceIds.contains(r.sourceCatalogNodeId) &&
            !r.isDeleted &&
            !r.isRejected &&
            !r.isPendingDeletion &&
            !pendingDeleteParentIds.contains(r.id))
        .toList();

    if (toRemove.isEmpty) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: Text('Request removal from $vendorCatName?'),
        content: Text(
          'Submit a request to remove ${toRemove.length} service${toRemove.length == 1 ? '' : 's'} from "$vendorCatName"? '
          'Services will remain in your catalog and retain their current availability until Admin approves the removal.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            child: const Text('Request Removal'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _bulkCategories.add(vendorCatName));
    try {
      final ds = ref.read(servicesDatasourceProvider);

      // Submit a removal request (request_type = 'delete_service') for every
      // active/pending service without directly deleting any database records
      // or vendor_categories rows, and send a single consolidated notification
      // naming the root/category and the services under it.
      await Future.wait(toRemove.map(
        (r) => ds.requestDeletion(
          requestId: r.id,
          vendorId: user.id,
          suppressNotification: true,
        ),
      ));

      await ds.notifyAdminServiceDeletionSubmission(
        user.id,
        vendorCatName,
        toRemove.map((r) => r.serviceName).toList(),
      );

      ref.invalidate(myServiceRequestsProvider);
      ref.invalidate(myVendorCategoriesProvider);
      ref.invalidate(vendorClonedSourceIdsProvider);

      if (mounted) {
        setState(() {
          _bulkCategories.remove(vendorCatName);
        });
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Row(children: [
            const Icon(Icons.hourglass_top_rounded,
                color: Colors.white, size: 16),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                'Removal request for ${toRemove.length} service${toRemove.length == 1 ? '' : 's'} from $vendorCatName submitted — pending admin approval',
              ),
            ),
          ]),
          backgroundColor: const Color(0xFFF59E0B),
          duration: const Duration(seconds: 3),
        ));
      }
    } catch (_) {
      if (mounted) {
        setState(() => _bulkCategories.remove(vendorCatName));
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Could not submit removal request. Please try again.'),
          backgroundColor: AppColors.error,
          duration: Duration(seconds: 3),
        ));
      }
    }
  }

  // ── Build ────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final treeAsync = ref.watch(catalogTreeForVendorProvider);
    final clonedAsync = ref.watch(vendorClonedSourceIdsProvider);
    final requests = ref.watch(myServiceRequestsProvider).valueOrNull ?? [];
    final vendorCats = ref.watch(myVendorCategoriesProvider).valueOrNull ?? [];
    final vendorCatMap = {
      for (final c in vendorCats) c.name.toLowerCase(): c,
    };
    final activeRequestsBySourceId = {
      for (final r in requests)
        if (r.isNewService &&
            r.sourceCatalogNodeId != null &&
            !r.isDeleted &&
            !r.isRejected)
          r.sourceCatalogNodeId!: r,
    };
    final pendingDeleteParentIds = {
      for (final r in requests)
        if (r.isDeleteService && r.isPending && r.parentRequestId != null)
          r.parentRequestId!,
    };
    final pendingRemovalIds = {
      for (final entry in activeRequestsBySourceId.entries)
        if (entry.value.isPendingDeletion ||
            pendingDeleteParentIds.contains(entry.value.id))
          entry.key,
    };
    final pendingAdditionIds = {
      for (final entry in activeRequestsBySourceId.entries)
        if (entry.value.isPending) entry.key,
    };
    final backendClonedIds = clonedAsync.valueOrNull;
    if (backendClonedIds != null && _justClonedIds.isNotEmpty) {
      // Prune optimistic IDs that are now reflected (or removed) in backend state
      _justClonedIds.retainAll(activeRequestsBySourceId.keys);
    }
    final clonedIds = {
      ...(backendClonedIds ?? activeRequestsBySourceId.keys),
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
            // Handle
            Container(
              margin: const EdgeInsets.only(top: 12, bottom: 4),
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: const Color(0xFFD0CBBF),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            // Header
            Container(
              color: Colors.white,
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              child: Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 36,
                      child: TextField(
                        controller: _searchCtrl,
                        onChanged: (v) => setState(() => _query = v),
                        decoration: InputDecoration(
                          hintText: 'Search services...',
                          prefixIcon: const Icon(Icons.search_rounded,
                              size: 17, color: AppColors.textHint),
                          suffixIcon: _query.isNotEmpty
                              ? GestureDetector(
                                  onTap: () {
                                    _searchCtrl.clear();
                                    setState(() => _query = '');
                                  },
                                  child: const Icon(Icons.close_rounded,
                                      size: 15, color: AppColors.textHint),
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
            // Body
            Expanded(
              child: treeAsync.when(
                loading: () =>
                    const Center(child: CircularProgressIndicator()),
                error: (e, _) => Center(
                  child: Text('Error loading services: $e',
                      style: const TextStyle(color: AppColors.error)),
                ),
                data: (nodes) => _buildBody(
                  nodes,
                  clonedIds,
                  pendingRemovalIds,
                  pendingAdditionIds,
                  vendorCatMap,
                  scrollCtrl,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Traverses parent chain to find the root node for [nodeId].
  static CatalogNode? _rootNodeOf(
      String nodeId, Map<String, CatalogNode> nodeMap) {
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
    List<CatalogNode> allNodes,
    Set<String> clonedIds,
    Set<String> pendingRemovalIds,
    Set<String> pendingAdditionIds,
    Map<String, VendorCategoryModel> vendorCatMap,
    ScrollController scrollCtrl,
  ) {
    final nodeMap = {for (final n in allNodes) n.id: n};
    final childrenMap = <String?, List<CatalogNode>>{};
    for (final n in allNodes) {
      childrenMap.putIfAbsent(n.parentId, () => []).add(n);
    }

    if (_query.trim().isNotEmpty) {
      return _buildSearchBody(
        allNodes,
        clonedIds,
        pendingRemovalIds,
        pendingAdditionIds,
        vendorCatMap,
        scrollCtrl,
      );
    }
    return _buildTreeBody(
      nodeMap,
      childrenMap,
      clonedIds,
      pendingRemovalIds,
      pendingAdditionIds,
      vendorCatMap,
      scrollCtrl,
    );
  }

  // ── Search mode ─────────────────────────────────────────────────────────────

  Widget _buildSearchBody(
    List<CatalogNode> allNodes,
    Set<String> clonedIds,
    Set<String> pendingRemovalIds,
    Set<String> pendingAdditionIds,
    Map<String, VendorCategoryModel> vendorCatMap,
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
      separatorBuilder: (_, __) => const Divider(
          height: 1, color: AppColors.border, indent: 16, endIndent: 16),
      itemBuilder: (_, i) {
        final node = results[i];
        final isCloned = clonedIds.contains(node.id);
        final isPendingRemoval = pendingRemovalIds.contains(node.id);
        final isPendingAddition = pendingAdditionIds.contains(node.id);
        final isCloning = _cloningIds.contains(node.id);
        // Always use the root category name & image so cloned services land
        // under their correct root with its DODO catalog image.
        final rootNode = _rootNodeOf(node.id, nodeMap);
        final rootName = rootNode?.name ?? '';
        return _ServiceNodeTile(
          node: node,
          isCloned: isCloned,
          isPendingRemoval: isPendingRemoval,
          isPendingAddition: isPendingAddition,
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

  // ── Tree navigation mode ────────────────────────────────────────────────────

  Widget _buildTreeBody(
    Map<String, CatalogNode> nodeMap,
    Map<String?, List<CatalogNode>> childrenMap,
    Set<String> clonedIds,
    Set<String> pendingRemovalIds,
    Set<String> pendingAdditionIds,
    Map<String, VendorCategoryModel> vendorCatMap,
    ScrollController scrollCtrl,
  ) {
    final children = childrenMap[_currentParentId] ?? [];
    if (children.isEmpty) {
      return const Center(
        child: Text('No services available',
            style: TextStyle(fontSize: 14, color: AppColors.textSecondary)),
      );
    }

    final categories = <CatalogNode>[];
    final leafServices = <CatalogNode>[];

    for (final child in children) {
      final hasChildren = childrenMap.containsKey(child.id);
      if (hasChildren) {
        categories.add(child);
      } else if (child.isBookable) {
        leafServices.add(child);
      }
    }

    // Vendor category used for cloning: root category node from breadcrumb.
    final rootNode =
        _navStack.isNotEmpty ? nodeMap[_navStack.first.id] : null;
    final rootCatName =
        _navStack.isNotEmpty ? _navStack.first.name : null;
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
              // Category tiles
              if (i < categories.length) {
                final cat = categories[i];
                final desc =
                    _collectBookableDescendants(cat.id, childrenMap);
                final clonedCount =
                    desc.where((n) => clonedIds.contains(n.id)).length;
                final pendingRemovalCount =
                    desc.where((n) => pendingRemovalIds.contains(n.id)).length;
                final allPendingRemoval =
                    clonedCount > 0 && pendingRemovalCount == clonedCount;
                final allAdded =
                    desc.isNotEmpty && clonedCount >= desc.length;
                return Padding(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 4),
                  child: _CatNodeTile(
                    node: cat,
                    totalServices: desc.length,
                    clonedServices: clonedCount,
                    pendingRemovalServices: pendingRemovalCount,
                    colorIndex: i,
                    isBusy: _bulkCategories.contains(cat.name),
                    allAdded: allAdded,
                    allPendingRemoval: allPendingRemoval,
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
                    onRemoveAll: (desc.isEmpty || allPendingRemoval)
                        ? null
                        : () => _removeNodes(
                              vendorCatName: rootCatName ?? cat.name,
                              nodes: desc,
                            ),
                  ),
                );
              }

              // Services section header
              if (showServicesHeader && i == categories.length) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
                  child: Text(
                    categories.isEmpty ? 'Services' : 'Services at this level',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textHint,
                      letterSpacing: 0.5,
                    ),
                  ),
                );
              }

              // Service tiles
              final svcIdx =
                  i - categories.length - (showServicesHeader ? 1 : 0);
              final svc = leafServices[svcIdx];
              final isCloned = clonedIds.contains(svc.id);
              final isPendingRemoval = pendingRemovalIds.contains(svc.id);
              final isPendingAddition = pendingAdditionIds.contains(svc.id);
              final isCloning = _cloningIds.contains(svc.id);
              return _ServiceNodeTile(
                node: svc,
                isCloned: isCloned,
                isPendingRemoval: isPendingRemoval,
                isPendingAddition: isPendingAddition,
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
                    size: 16, color: AppColors.textHint),
              ),
              GestureDetector(
                onTap: i < _navStack.length - 1
                    ? () => _popToIndex(i)
                    : null,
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

// ── Category node tile ────────────────────────────────────────────────────────

class _CatNodeTile extends StatelessWidget {
  const _CatNodeTile({
    required this.node,
    required this.totalServices,
    required this.clonedServices,
    required this.pendingRemovalServices,
    required this.colorIndex,
    required this.isBusy,
    required this.allAdded,
    required this.allPendingRemoval,
    required this.isRoot,
    required this.onDrill,
    this.onAddAll,
    this.onRemoveAll,
  });

  final CatalogNode node;
  final int totalServices;
  final int clonedServices;
  final int pendingRemovalServices;
  final int colorIndex;
  final bool isBusy;
  final bool allAdded;
  final bool allPendingRemoval;
  final bool isRoot;
  final VoidCallback onDrill;
  final VoidCallback? onAddAll;
  final VoidCallback? onRemoveAll;

  @override
  Widget build(BuildContext context) {
    final catColor = _kCatColors[colorIndex % _kCatColors.length];
    final subtitleText = allPendingRemoval
        ? '$totalServices services · Pending removal approval'
        : pendingRemovalServices > 0
            ? '$totalServices services · $pendingRemovalServices pending removal'
            : isRoot
                ? (allAdded
                    ? '$totalServices services · Joined'
                    : clonedServices > 0
                        ? '$totalServices services · $clonedServices added'
                        : '$totalServices services')
                : (clonedServices > 0
                    ? '$totalServices services · $clonedServices added'
                    : '$totalServices services');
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
                        subtitleText,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: allPendingRemoval
                              ? const Color(0xFFF59E0B)
                              : AppColors.textSecondary,
                          fontWeight: allPendingRemoval
                              ? FontWeight.w600
                              : FontWeight.normal,
                        ),
                      ),
                  ],
                ),
              ),
              if (onAddAll != null || onRemoveAll != null || allPendingRemoval) ...[
                _AddAllButton(
                  isBusy: isBusy,
                  allAdded: allAdded,
                  allPendingRemoval: allPendingRemoval,
                  onTap: allPendingRemoval
                      ? null
                      : (allAdded ? onRemoveAll : onAddAll),
                ),
                const SizedBox(width: 6),
              ],
              const Icon(Icons.chevron_right_rounded,
                  size: 20, color: AppColors.textHint),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Service node tile ─────────────────────────────────────────────────────────

class _ServiceNodeTile extends StatelessWidget {
  const _ServiceNodeTile({
    required this.node,
    required this.isCloned,
    this.isPendingRemoval = false,
    this.isPendingAddition = false,
    required this.isCloning,
    this.onClone,
  });

  final CatalogNode node;
  final bool isCloned;
  final bool isPendingRemoval;
  final bool isPendingAddition;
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
                  isCloned: isCloned,
                  isPendingRemoval: isPendingRemoval,
                  isPendingAddition: isPendingAddition,
                  isCloning: isCloning,
                  onTap: onClone,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ── Clone button ──────────────────────────────────────────────────────────────

class _CloneButton extends StatelessWidget {
  const _CloneButton({
    required this.isCloned,
    this.isPendingRemoval = false,
    this.isPendingAddition = false,
    required this.isCloning,
    this.onTap,
  });

  final bool isCloned;
  final bool isPendingRemoval;
  final bool isPendingAddition;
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
    if (isPendingRemoval) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: const Color(0xFFF59E0B).withAlpha(20),
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: const Color(0xFFF59E0B).withAlpha(80)),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.hourglass_top_rounded,
                size: 12, color: Color(0xFFF59E0B)),
            SizedBox(width: 3),
            Text('Pending Removal',
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFFF59E0B))),
          ],
        ),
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

// ── Add All button ────────────────────────────────────────────────────────────

class _AddAllButton extends StatelessWidget {
  const _AddAllButton({
    required this.isBusy,
    required this.allAdded,
    this.allPendingRemoval = false,
    required this.onTap,
  });

  final bool isBusy;
  final bool allAdded;
  final bool allPendingRemoval;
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
    if (allPendingRemoval) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: const Color(0xFFF59E0B).withAlpha(20),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: const Color(0xFFF59E0B).withAlpha(80)),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.hourglass_top_rounded,
                  size: 12, color: Color(0xFFF59E0B)),
              SizedBox(width: 4),
              Text('Pending Removal',
                  style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFFF59E0B))),
            ],
          ),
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

// ── Thumbnail ─────────────────────────────────────────────────────────────────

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
                errorBuilder: (_, __, ___) => _initial(),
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
