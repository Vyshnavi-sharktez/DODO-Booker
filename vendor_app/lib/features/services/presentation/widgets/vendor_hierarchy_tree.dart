import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/routes/route_names.dart';
import '../../domain/models/catalog_node.dart';
import '../../domain/models/vendor_service_request_model.dart';
import '../providers/services_provider.dart';
import '../../../auth/presentation/providers/auth_controller.dart';
import '../../../serving_areas/presentation/providers/serving_areas_provider.dart';
import '../../../subscription/presentation/providers/subscription_provider.dart';
import 'vendor_availability_dialog.dart';
import 'vendor_service_config_dialog.dart';

// ── Local provider ────────────────────────────────────────────────────────────

class _VcnNode {
  final String id;
  final String name;
  final String? parentId;
  final String? catalogParentId;
  final int sortOrder;
  final bool isShared;
  _VcnNode({
    required this.id,
    required this.name,
    this.parentId,
    this.catalogParentId,
    this.sortOrder = 0,
    this.isShared = false,
  });
}

// ── Catalog group tree (for DODO-clone services without vendorNodeId) ─────────

class _CatNode {
  _CatNode(this.id, this.name, {this.isVendorNode = false, this.sortOrder = 0});
  final String id;
  final String name;
  final bool isVendorNode; // true = vendor_catalog_nodes row
  int sortOrder;
  final Map<String, _CatNode> children = {};
  final List<VendorServiceRequestModel> services = [];
}

List<({String id, String name})> _catalogPath(
    String? nodeId, Map<String, CatalogNode> byId) {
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
  List<VendorServiceRequestModel> cloneServices,
  List<VendorServiceRequestModel> vendorNodeServices,
  Map<String, CatalogNode> catalogById,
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

  // 2. Inject vendor_catalog_nodes using their parent_id chain exclusively.
  //    Root nodes (parentId == null) go directly under __root__.
  final vcnByParent = <String?, List<_VcnNode>>{};
  for (final vcn in dodoLinkedNodes) {
    vcnByParent.putIfAbsent(vcn.parentId, () => []).add(vcn);
  }
  for (final vcn in vcnByParent[null] ?? []) {
    final n = _CatNode(vcn.id, vcn.name, isVendorNode: true, sortOrder: vcn.sortOrder);
    root.children[vcn.id] = n;
    nodeById[vcn.id] = n;
  }
  // Children: multi-pass until all nested vendor nodes are placed.
  bool changed = true;
  while (changed) {
    changed = false;
    for (final entry in vcnByParent.entries) {
      if (entry.key == null) continue;
      final parent = nodeById[entry.key!];
      if (parent == null) continue;
      for (final vcn in entry.value) {
        if (!nodeById.containsKey(vcn.id)) {
          final n = _CatNode(vcn.id, vcn.name, isVendorNode: true, sortOrder: vcn.sortOrder);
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

  // 4. Apply any persisted DODO-node sort orders stored in service request_data,
  //    and sort services inside each _CatNode by sortOrder.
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

final vendorOwnNodesProvider =
    FutureProvider.autoDispose.family<List<_VcnNode>, String>((ref, vendorId) async {
  if (vendorId.isEmpty) return [];
  final data =
      await ref.read(servicesDatasourceProvider).fetchVendorCatalogTree(vendorId);
  return data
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

// Returns the number of root-level vendor_catalog_nodes for a vendor.
// Used by the subscription usage banner to show root category count.
final vendorRootNodeCountProvider =
    Provider.autoDispose.family<int, String>((ref, vendorId) {
  final nodes = ref.watch(vendorOwnNodesProvider(vendorId)).valueOrNull ?? [];
  final cats = ref.watch(myVendorCategoriesProvider).valueOrNull ?? [];
  final services = ref.watch(myServiceRequestsProvider).valueOrNull ?? [];
  // Exclude admin-created services — they don't consume the vendor's quota.
  final activeCatIds = services
      .where((r) =>
          r.vendorCategoryId != null &&
          r.isActiveCustomService &&
          !r.isAdminCreated)
      .map((r) => r.vendorCategoryId!)
      .toSet();
  return nodes.where((n) => n.parentId == null && !n.isShared).length +
      cats.where((c) => !c.isPlaceholder && activeCatIds.contains(c.id)).length;
});

// ── Main widget ───────────────────────────────────────────────────────────────

/// Admin-catalog-style tree for the vendor's own category hierarchy +
/// custom services. Same compact tile style as My Services (OwnCatalogTile).
class VendorHierarchyTree extends ConsumerStatefulWidget {
  const VendorHierarchyTree({
    super.key,
    required this.vendorId,
    required this.onAddService,
    this.onBrowseAvailableServices,
    this.onAddServiceToCatalogNode,
  });

  final String vendorId;

  /// Called when "Add Service Here" is tapped inside a category.
  final void Function({
    required List<String> pathNames,
    required List<String?> pathIds,
  }) onAddService;

  /// Called when "Add Service Here" is tapped inside a DODO clone catalog node
  /// or a vendor_catalog_node under a DODO clone tree.
  final void Function({
    required String? sourceCatalogNodeId,
    required String? vendorNodeId,
    required String? vendorCategoryId,
    required List<String> pathNames,
  })? onAddServiceToCatalogNode;

  /// Called when vendor tries to create a root category whose name already
  /// exists in the DODO catalog — suggests browsing Available Services instead.
  final VoidCallback? onBrowseAvailableServices;

  @override
  ConsumerState<VendorHierarchyTree> createState() =>
      _VendorHierarchyTreeState();
}

class _VendorHierarchyTreeState extends ConsumerState<VendorHierarchyTree> {
  final Set<String> _expandedIds = {};
  final Set<String> _expandedCatIds = {};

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

  Future<void> _addRootCategory(List<_VcnNode> existingNodes) async {
    // Check subscription root-category limit before prompting for a name.
    final subEnabled = ref.read(subscriptionEnabledProvider);
    if (subEnabled) {
      final sub = ref.read(mySubscriptionProvider).valueOrNull;
      if (sub != null && sub.isActive) {
        if (sub.plan?.isMaxCustomServicesEnabled == false) {
          if (!mounted) return;
          showDialog<void>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Plan Restriction'),
              content: const Text(
                  'Custom service creation is not included in your current plan.'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: const Text('Cancel')),
                FilledButton(
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    context.push(RoutePaths.browsePlans);
                  },
                  child: const Text('Upgrade Plan'),
                ),
              ],
            ),
          );
          return;
        }
        final limit = sub.plan?.maxCustomServices;
        if (limit != null) {
          final cloneCats =
              ref.read(myVendorCategoriesProvider).valueOrNull ?? [];
          final allServices =
              ref.read(myServiceRequestsProvider).valueOrNull ?? [];
          final activeCatIds = allServices
              .where((r) =>
                  r.vendorCategoryId != null &&
                  r.isActiveCustomService &&
                  !r.isAdminCreated)
              .map((r) => r.vendorCategoryId!)
              .toSet();
          final rootCount =
              existingNodes.where((n) => n.parentId == null && !n.isShared).length +
              cloneCats.where((c) => !c.isPlaceholder && activeCatIds.contains(c.id)).length;
          if (rootCount >= limit) {
            if (!mounted) return;
            showDialog<void>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('Category Limit Reached'),
                content: Text(
                  'Your plan allows at most $limit root '
                  '${limit == 1 ? 'category' : 'categories'}. '
                  'Remove an existing one or upgrade your plan.',
                ),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: const Text('Cancel')),
                  FilledButton(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      context.push(RoutePaths.browsePlans);
                    },
                    child: const Text('Upgrade Plan'),
                  ),
                ],
              ),
            );
            return;
          }
        }
      }
    }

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
            '"${ownDuplicate!.name}" already exists in your catalog.\nDo you want to add a service under it?',
            style: const TextStyle(fontSize: 13.5),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel')),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style: FilledButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap),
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
    final ds0 = ref.read(servicesDatasourceProvider);
    final globalCat = await ds0.checkVcsGlobalCategory(name, widget.vendorId);
    if (!mounted) return;
    if (globalCat != null) {
      final alreadyJoined = globalCat['already_joined'] as bool;
      if (alreadyJoined) {
        // Edge case: global check says joined but step 1 didn't find own root.
        // Offer to add a service under the vendor's existing root.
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
      // Global category exists but vendor hasn't joined it yet.
      // Create vendor's own independent root linked to the global category.
      final join = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Category Already Exists',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          content: Text(
            '"${globalCat['name']}" is an existing category used by other vendors. '
            'You will get your own independent root under this category.',
            style: const TextStyle(fontSize: 13.5),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel')),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style: FilledButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap),
              child: const Text('Join'),
            ),
          ],
        ),
      );
      if (!mounted || join != true) return;
      final ds1 = ref.read(servicesDatasourceProvider);
      await ds1.upsertVendorCatalogNode(
        vendorId: widget.vendorId,
        name: globalCat['name'] as String,
        globalCategoryId: globalCat['id'] as String,
      );
      ref.invalidate(vendorOwnNodesProvider(widget.vendorId));
      return;
    }

    // 2. Check if this name matches a DODO catalog root category.
    final catalogNodes =
        await ref.read(catalogTreeForVendorProvider.future).catchError((_) => <CatalogNode>[]);
    if (!mounted) return;
    final nameLower = name.toLowerCase();
    CatalogNode? dodoDuplicate;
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
              style: FilledButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap),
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

    final ds = ref.read(servicesDatasourceProvider);
    await ds.upsertVendorCatalogNode(vendorId: widget.vendorId, name: name);
    ref.invalidate(vendorOwnNodesProvider(widget.vendorId));
  }

  Future<void> _addChild(String parentId) async {
    final name = await _promptName(context, title: 'New Sub-Category');
    if (name == null || !mounted) return;
    final ds = ref.read(servicesDatasourceProvider);
    await ds.upsertVendorCatalogNode(
        vendorId: widget.vendorId, name: name, parentId: parentId);
    ref.invalidate(vendorOwnNodesProvider(widget.vendorId));
    setState(() => _expandedIds.add(parentId));
  }

  Future<void> _rename(_VcnNode node) async {
    final name =
        await _promptName(context, title: 'Rename Category', initial: node.name);
    if (name == null || !mounted) return;
    final ds = ref.read(servicesDatasourceProvider);
    await ds.upsertVendorCatalogNode(
        vendorId: widget.vendorId, name: name, id: node.id);
    ref.invalidate(vendorOwnNodesProvider(widget.vendorId));
  }

  Future<void> _delete(_VcnNode node) async {
    // Compute cascading impact before showing the dialog.
    final allNodes =
        ref.read(vendorOwnNodesProvider(widget.vendorId)).valueOrNull ?? [];
    final allRequests =
        ref.read(myServiceRequestsProvider).valueOrNull ?? [];

    final byParent = <String?, List<_VcnNode>>{};
    for (final n in allNodes) {
      byParent.putIfAbsent(n.parentId, () => []).add(n);
    }

    // Collect this node + all descendants.
    final affectedNodeIds = <String>{node.id};
    final queue = [node.id];
    while (queue.isNotEmpty) {
      final cur = queue.removeLast();
      for (final child in byParent[cur] ?? []) {
        if (affectedNodeIds.add(child.id)) queue.add(child.id);
      }
    }

    final subcategoryCount = affectedNodeIds.length - 1; // exclude the node itself
    final serviceCount = allRequests
        .where((r) =>
            r.isActiveCustomService &&
            r.vendorNodeId != null &&
            affectedNodeIds.contains(r.vendorNodeId))
        .length;

    final isRoot = node.parentId == null;

    // Build a human-readable impact summary.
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
            child: const Text('Delete',
                style: TextStyle(color: AppColors.error)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final ds = ref.read(servicesDatasourceProvider);
    await ds.deleteVendorCatalogNode(
        vendorId: widget.vendorId, nodeId: node.id);
    ref.invalidate(vendorOwnNodesProvider(widget.vendorId));
    ref.invalidate(myServiceRequestsProvider);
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

  Future<void> _deleteService(VendorServiceRequestModel svc) async {
    // Pending services can be deleted outright.
    // Active (completed) services need a deletion request for admin approval.
    final isActive = svc.isCompleted;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          isActive ? 'Request Deletion?' : 'Delete Service?',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        content: Text(
          isActive
              ? 'Submit a deletion request for "${svc.serviceName}"? Admin approval required.'
              : 'Delete "${svc.serviceName}"?',
          style: const TextStyle(fontSize: 13.5),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(
              isActive ? 'Request' : 'Delete',
              style: TextStyle(
                  color: isActive ? AppColors.primary : AppColors.error),
            ),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final vendorId = ref.read(currentVendorUserProvider)?.id ?? '';
    if (vendorId.isEmpty) return;
    final ds = ref.read(servicesDatasourceProvider);
    if (isActive) {
      await ds.submitDeleteServiceRequest(
        vendorId: vendorId,
        parentRequestId: svc.id,
        serviceName: svc.serviceName,
        price: svc.price,
      );
    } else if (svc.isPending) {
      await ds.deleteServiceRequest(svc.id, vendorId);
      final catId = svc.vendorCategoryId;
      if (catId != null) {
        try {
          final remaining = await ds.countServicesInCategory(
            catId,
            vendorId: vendorId,
          );
          if (remaining == 0) {
            await ds.deleteVendorCategory(catId, vendorId: vendorId);
          }
        } catch (_) {}
      }
    }
    if (mounted) {
      ref.invalidate(myServiceRequestsProvider);
      ref.invalidate(myVendorCategoriesProvider);
      ref.invalidate(vendorClonedSourceIdsProvider);
    }
  }

  Future<void> _editService(VendorServiceRequestModel svc) async {
    if (!mounted) return;
    final result = await showDialog<_EditResult>(
      context: context,
      builder: (_) => _ServiceEditDialog(service: svc),
    );
    if (result == null || !mounted) return;

    final vendorId = ref.read(currentVendorUserProvider)?.id ?? '';
    if (vendorId.isEmpty) return;
    final ds = ref.read(servicesDatasourceProvider);

    try {
      final priceChanged =
          result.price != null && result.price != svc.activePrice;
      final discountChanged = result.discountType != svc.discountType ||
          result.discountValue != svc.discountValue;

      if (priceChanged) {
        await ds.submitPriceChangeRequest(
          vendorId: vendorId,
          parentRequestId: svc.id,
          serviceName: svc.serviceName,
          newPrice: result.price!,
          currentPrice: svc.activePrice,
        );
      }
      if (discountChanged) {
        await ds.updateServiceDiscount(
          requestId: svc.id,
          discountType: result.discountType,
          discountValue: result.discountValue,
        );
      }
      if (mounted) ref.invalidate(myServiceRequestsProvider);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Error: $e'),
              backgroundColor: AppColors.error),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final nodesAsync = ref.watch(vendorOwnNodesProvider(widget.vendorId));
    final allRequests = ref.watch(myServiceRequestsProvider).valueOrNull ?? [];
    // Only show new_service rows in the tree; price_change/delete_service rows
    // are tracked separately and shown as badges on the original service tile.
    final customServices =
        allRequests.where((r) => r.isActiveCustomService).toList();
    final catalogNodes =
        ref.watch(catalogTreeForVendorProvider).valueOrNull ?? const [];
    final catalogById = {for (final n in catalogNodes) n.id: n};

    final subEnabled = ref.watch(subscriptionEnabledProvider);
    final activeSub = ref.watch(mySubscriptionProvider).valueOrNull;
    final categoryLimit = subEnabled ? activeSub?.plan?.maxCustomServices : null;
    final rootCount = ref.watch(vendorRootNodeCountProvider(widget.vendorId));
    final atCategoryLimit = categoryLimit != null && rootCount >= categoryLimit;

    return nodesAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(
          child: Text('Failed to load hierarchy',
              style: TextStyle(color: AppColors.error))),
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
        // Identify vendor_catalog_nodes that are anchored to DODO catalog trees.
        final dodoLinkedNodes =
            nodes.where((n) => n.catalogParentId != null).toList();
        final allDodoLinkedIds = _collectDodoLinkedIds(
            {for (final n in dodoLinkedNodes) n.id}, byParent);

        // Split services: exclude dodo-linked vendor services from custom tree.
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

        final byNode = <String?, List<VendorServiceRequestModel>>{};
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
            .where((n) => n.catalogParentId == null)
            .toList();
        final nullBucket = byNode[null] ?? [];
        final dodoClones =
            nullBucket.where((s) => s.sourceCatalogNodeId != null).toList();
        final trulyUncategorized =
            nullBucket.where((s) => s.sourceCatalogNodeId == null).toList();
        final hasDodoContent = dodoClones.isNotEmpty ||
            vendorNodeCloneServices.isNotEmpty ||
            dodoLinkedNodes.isNotEmpty;
        final catalogGroupRoot =
            hasDodoContent && catalogById.isNotEmpty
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
            onPressed: atCategoryLimit ? null : () => _addRootCategory(nodes),
            backgroundColor: atCategoryLimit ? AppColors.textHint : AppColors.primary,
            foregroundColor: Colors.white,
            elevation: 2,
            icon: const Icon(Icons.add_rounded, size: 20),
            label: const Text(
              'Add Item',
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
            ),
          ),
        );

        if (rootNodes.isEmpty && nullBucket.isEmpty) {
          return Stack(
            children: [
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.inventory_2_outlined,
                          size: 52, color: AppColors.textHint),
                      const SizedBox(height: 16),
                      const Text(
                        'No services yet',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Build your service catalog.\nAdd categories and custom services.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          color: AppColors.textSecondary,
                          height: 1.4,
                        ),
                      ),
                      const SizedBox(height: 24),
                      FilledButton.icon(
                        onPressed: atCategoryLimit ? null : () => _addRootCategory(nodes),
                        style: FilledButton.styleFrom(
                          backgroundColor: atCategoryLimit ? AppColors.textHint : AppColors.primary,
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
                    onDeleteService: (svc) => _deleteService(svc),
                    onEditService: (svc) => _editService(svc),
                    onSetServiceAvailability: (svc) =>
                        _openServiceAvailabilityDialog(svc),
                    onSetNodeAvailability: (n) => _openGroupAvailabilityDialog(
                      nodeName: n.name,
                      services:
                          _collectVendorNodeServices(n.id, byParent, byNode),
                    ),
                    onMoveNode: (n, siblings, direction) =>
                        _moveVendorNode(n, siblings, direction),
                    onRepositionNode: (n, siblings, targetPos) =>
                        _repositionVendorNode(n, siblings, targetPos),
                    onMoveService: (svc, siblings, direction) =>
                        _moveVendorService(svc, siblings, direction),
                    onRepositionService: (svc, siblings, targetPos) =>
                        _repositionVendorService(svc, siblings, targetPos),
                  ),
                if (catalogGroupRoot != null) ...[
                  const SizedBox(height: 8),
                  _buildCatalogGroupSection(catalogGroupRoot),
                ],
                if (trulyUncategorized.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _buildUncategorizedSection(trulyUncategorized),
                ],
              ],
            ),
            fab,
          ],
        );
      },
    );
  }

  Future<bool> _confirmMovePosition(String itemName, int targetPosition) async {
    if (!mounted) return false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: const Text('Move to Position'),
        content:
            Text('Move "$itemName" to position ${targetPosition + 1}?'),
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
    final ds = ref.read(servicesDatasourceProvider);
    await ds.saveVendorCatalogNodesOrder(
      vendorId: widget.vendorId,
      orderedNodeIds: reordered.map((n) => n.id).toList(),
    );
    if (mounted) ref.invalidate(vendorOwnNodesProvider(widget.vendorId));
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
    final ds = ref.read(servicesDatasourceProvider);
    await ds.saveVendorCatalogNodesOrder(
      vendorId: widget.vendorId,
      orderedNodeIds: reordered.map((n) => n.id).toList(),
    );
    if (mounted) ref.invalidate(vendorOwnNodesProvider(widget.vendorId));
  }

  Future<void> _moveVendorService(
    VendorServiceRequestModel svc,
    List<VendorServiceRequestModel> siblings,
    String direction,
  ) async {
    final idx = siblings.indexWhere((s) => s.id == svc.id);
    if (idx < 0) return;
    final targetIdx = direction == 'up' ? idx - 1 : idx + 1;
    if (targetIdx < 0 || targetIdx >= siblings.length) return;
    final reordered = List<VendorServiceRequestModel>.from(siblings);
    final item = reordered.removeAt(idx);
    reordered.insert(targetIdx, item);
    final ds = ref.read(servicesDatasourceProvider);
    await ds.saveServicesOrder(
      orderedRequestIds: reordered.map((s) => s.id).toList(),
    );
    if (mounted) ref.invalidate(myServiceRequestsProvider);
  }

  Future<void> _repositionVendorService(
    VendorServiceRequestModel svc,
    List<VendorServiceRequestModel> siblings,
    int targetPosition,
  ) async {
    final idx = siblings.indexWhere((s) => s.id == svc.id);
    if (idx < 0 || idx == targetPosition) return;
    if (targetPosition < 0 || targetPosition >= siblings.length) return;
    final ok = await _confirmMovePosition(svc.serviceName, targetPosition);
    if (!ok) return;
    final reordered = List<VendorServiceRequestModel>.from(siblings);
    final item = reordered.removeAt(idx);
    reordered.insert(targetPosition, item);
    final ds = ref.read(servicesDatasourceProvider);
    await ds.saveServicesOrder(
      orderedRequestIds: reordered.map((s) => s.id).toList(),
    );
    if (mounted) ref.invalidate(myServiceRequestsProvider);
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
    final ds = ref.read(servicesDatasourceProvider);
    await ds.saveCatSubcategoriesOrder(
      vendorId: widget.vendorId,
      orderedNodes: reordered
          .map((n) => (id: n.id, isVendorNode: n.isVendorNode))
          .toList(),
      affectedServiceIds: affectedIds,
    );
    if (mounted) {
      ref.invalidate(vendorOwnNodesProvider(widget.vendorId));
      ref.invalidate(myServiceRequestsProvider);
    }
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
    final ds = ref.read(servicesDatasourceProvider);
    await ds.saveCatSubcategoriesOrder(
      vendorId: widget.vendorId,
      orderedNodes: reordered
          .map((n) => (id: n.id, isVendorNode: n.isVendorNode))
          .toList(),
      affectedServiceIds: affectedIds,
    );
    if (mounted) {
      ref.invalidate(vendorOwnNodesProvider(widget.vendorId));
      ref.invalidate(myServiceRequestsProvider);
    }
  }

  List<VendorServiceRequestModel> _collectVendorNodeServices(
    String nodeId,
    Map<String?, List<_VcnNode>> byParent,
    Map<String?, List<VendorServiceRequestModel>> byNode,
  ) {
    final result = <VendorServiceRequestModel>[...(byNode[nodeId] ?? [])];
    for (final child in byParent[nodeId] ?? []) {
      result.addAll(_collectVendorNodeServices(child.id, byParent, byNode));
    }
    return result;
  }

  Future<void> _openServiceAvailabilityDialog(
      VendorServiceRequestModel svc) async {
    if (!mounted) return;
    final ds = ref.read(servicesDatasourceProvider);
    final areasDs = ref.read(servingAreasDatasourceProvider);
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => VendorAvailabilityDialog(
        itemName: svc.serviceName,
        isCategoryNode: false,
        fetchCurrentState: () => ds.fetchServiceAvailability(svc.id),
        fetchAreas: () => areasDs.fetchActive(),
        fetchLocationRestrictions: () =>
            ds.fetchServiceLocationRestrictions(svc.id),
        onSave: (status, message) async {
          await ds.updateAvailabilityStatus(
            requestId: svc.id,
            status: status,
            message: message,
          );
        },
        onSaveLocationRestrictions: (areaIds) async {
          await ds.saveServiceLocationRestrictions(
            requestId: svc.id,
            disabledAreaIds: areaIds,
          );
        },
      ),
    );
    if (saved == true && mounted) {
      ref.invalidate(myServiceRequestsProvider);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Availability updated.')),
      );
    }
  }

  Future<void> _openGroupAvailabilityDialog({
    required String nodeName,
    required List<VendorServiceRequestModel> services,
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
    final ds = ref.read(servicesDatasourceProvider);
    final areasDs = ref.read(servingAreasDatasourceProvider);
    final serviceIds = services.map((s) => s.id).toList();
    final firstId = serviceIds.first;
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => VendorAvailabilityDialog(
        itemName: nodeName,
        isCategoryNode: true,
        fetchCurrentState: () => ds.fetchServiceAvailability(firstId),
        fetchAreas: () => areasDs.fetchActive(),
        fetchLocationRestrictions: () =>
            ds.fetchServiceLocationRestrictions(firstId),
        onSave: (status, message) async {
          await ds.updateBatchAvailabilityStatus(
            requestIds: serviceIds,
            status: status,
            message: message,
          );
        },
        onSaveLocationRestrictions: (areaIds) async {
          await ds.saveBatchLocationRestrictions(
            requestIds: serviceIds,
            disabledAreaIds: areaIds,
          );
        },
      ),
    );
    if (saved == true && mounted) {
      ref.invalidate(myServiceRequestsProvider);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Availability updated.')),
      );
    }
  }

  List<VendorServiceRequestModel> _collectCatServices(_CatNode node) {
    final result = <VendorServiceRequestModel>[...node.services];
    for (final child in node.children.values) {
      result.addAll(_collectCatServices(child));
    }
    return result;
  }

  Future<void> _deleteCatNode(_CatNode node) async {
    final allSvcs = _collectCatServices(node);
    final count = allSvcs.length;
    final String contentText;
    if (count == 0) {
      contentText = 'Delete the empty category "${node.name}"? This cannot be undone.';
    } else {
      contentText = 'This will remove $count service${count == 1 ? '' : 's'} from your Custom Services.'
          '${allSvcs.any((s) => s.isCompleted) ? ' Active services will require admin approval.' : ''}';
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Remove "${node.name}"?',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        content: Text(
          contentText,
          style: const TextStyle(fontSize: 13.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Remove',
                style: TextStyle(color: AppColors.error)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final vendorId = ref.read(currentVendorUserProvider)?.id ?? '';
    if (vendorId.isEmpty) return;
    final ds = ref.read(servicesDatasourceProvider);

    // Empty category — delete the vendor_category row directly by name.
    if (allSvcs.isEmpty) {
      final vendorCats = ref.read(myVendorCategoriesProvider).valueOrNull ?? [];
      final cat = vendorCats
          .where((c) => c.name.toLowerCase() == node.name.toLowerCase())
          .firstOrNull;
      if (cat != null) {
        try {
          await ds.deleteVendorCategory(cat.id, vendorId: vendorId);
        } catch (_) {}
      }
      if (mounted) {
        ref.invalidate(myVendorCategoriesProvider);
        ref.invalidate(vendorClonedSourceIdsProvider);
      }
      return;
    }

    final catIdsToCheck = <String>{};
    final requestedDeletionNames = <String>[];
    for (final svc in allSvcs) {
      if (!mounted) return;
      if (svc.isCompleted) {
        await ds.submitDeleteServiceRequest(
          vendorId: vendorId,
          parentRequestId: svc.id,
          serviceName: svc.serviceName,
          price: svc.price,
          suppressNotification: true,
        );
        requestedDeletionNames.add(svc.serviceName);
      } else if (svc.isPending) {
        await ds.deleteServiceRequest(svc.id, vendorId);
        if (svc.vendorCategoryId != null) {
          catIdsToCheck.add(svc.vendorCategoryId!);
        }
      }
    }
    if (requestedDeletionNames.isNotEmpty) {
      await ds.notifyAdminServiceDeletionSubmission(
        vendorId,
        node.name,
        requestedDeletionNames,
      );
    }
    for (final catId in catIdsToCheck) {
      try {
        final remaining = await ds.countServicesInCategory(
          catId,
          vendorId: vendorId,
        );
        if (remaining == 0) {
          await ds.deleteVendorCategory(catId, vendorId: vendorId);
        }
      } catch (_) {}
    }
    if (mounted) {
      ref.invalidate(myServiceRequestsProvider);
      ref.invalidate(myVendorCategoriesProvider);
      ref.invalidate(vendorClonedSourceIdsProvider);
    }
  }

  // ── DODO clone tree helpers ────────────────────────────────────────────────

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
    final vendorId = ref.read(currentVendorUserProvider)?.id ?? '';
    if (vendorId.isEmpty) return;
    final ds = ref.read(servicesDatasourceProvider);
    if (parentNode.isVendorNode) {
      await ds.upsertVendorCatalogNode(
          vendorId: vendorId, name: name, parentId: parentNode.id);
    } else {
      await ds.upsertVendorCatalogNode(
          vendorId: vendorId,
          name: name,
          catalogParentId: parentNode.id);
    }
    ref.invalidate(vendorOwnNodesProvider(widget.vendorId));
    setState(() => _expandedCatIds.add(parentNode.id));
  }

  Future<void> _renameCatVendorNode(_CatNode node) async {
    if (!node.isVendorNode) return;
    final name =
        await _promptName(context, title: 'Rename Category', initial: node.name);
    if (name == null || !mounted) return;
    final vendorId = ref.read(currentVendorUserProvider)?.id ?? '';
    if (vendorId.isEmpty) return;
    final ds = ref.read(servicesDatasourceProvider);
    await ds.upsertVendorCatalogNode(
        vendorId: vendorId, name: name, id: node.id);
    ref.invalidate(vendorOwnNodesProvider(widget.vendorId));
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

  Widget _buildCatalogGroupSection(_CatNode root) {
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
              expandedIds: _expandedCatIds,
              onToggle: _toggleCat,
              onDeleteService: _deleteService,
              onEditService: _editService,
              onDeleteNode: _deleteCatNode,
              onAddSubcat: _addSubcatToCatNode,
              onAddService: _addServiceToCatNode,
              onRename: _renameCatVendorNode,
              onSetServiceAvailability: _openServiceAvailabilityDialog,
              onSetNodeAvailability: (n) => _openGroupAvailabilityDialog(
                nodeName: n.name,
                services: _collectCatServices(n),
              ),
              onMoveNode: (n, siblings, direction) =>
                  _moveCatNode(n, siblings, direction),
              onRepositionNode: (n, siblings, targetPos) =>
                  _repositionCatNode(n, siblings, targetPos),
              onMoveService: (svc, siblings, direction) =>
                  _moveVendorService(svc, siblings, direction),
              onRepositionService: (svc, siblings, targetPos) =>
                  _repositionVendorService(svc, siblings, targetPos),
            ),
          ),
      ],
    );
  }

  Widget _buildUncategorizedSection(List<VendorServiceRequestModel> services) {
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
                      size: 15, color: AppColors.textHint),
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
            depth: 1,
            position: i,
            siblingCount: services.length,
            onDelete: () => _deleteService(services[i]),
            onEdit: () => _editService(services[i]),
            onSetAvailability: () => _openServiceAvailabilityDialog(services[i]),
            onMove: (direction) =>
                _moveVendorService(services[i], services, direction),
            onReposition: (targetPos) =>
                _repositionVendorService(services[i], services, targetPos),
          ),
      ],
    );
  }
}

// ── Category node tile ────────────────────────────────────────────────────────

class _VendorNodeTile extends StatefulWidget {
  const _VendorNodeTile({
    required this.node,
    required this.depth,
    required this.position,
    required this.siblingCount,
    required this.byParent,
    required this.byNode,
    required this.byId,
    required this.expandedIds,
    required this.onToggle,
    required this.onAddChild,
    required this.onAddService,
    required this.onRename,
    required this.onDelete,
    required this.onDeleteService,
    required this.onEditService,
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
  final Map<String?, List<VendorServiceRequestModel>> byNode;
  final Map<String, _VcnNode> byId;
  final Set<String> expandedIds;
  final void Function(String) onToggle;
  final Future<void> Function(String parentId) onAddChild;
  final void Function(String nodeId) onAddService;
  final Future<void> Function(_VcnNode) onRename;
  final Future<void> Function(_VcnNode) onDelete;
  final Future<void> Function(VendorServiceRequestModel) onDeleteService;
  final Future<void> Function(VendorServiceRequestModel) onEditService;
  final Future<void> Function(VendorServiceRequestModel) onSetServiceAvailability;
  final Future<void> Function(_VcnNode) onSetNodeAvailability;
  final Future<void> Function(
      _VcnNode node, List<_VcnNode> siblings, String direction) onMoveNode;
  final Future<void> Function(
      _VcnNode node, List<_VcnNode> siblings, int targetPosition) onRepositionNode;
  final Future<void> Function(
      VendorServiceRequestModel svc,
      List<VendorServiceRequestModel> siblings,
      String direction) onMoveService;
  final Future<void> Function(
      VendorServiceRequestModel svc,
      List<VendorServiceRequestModel> siblings,
      int targetPosition) onRepositionService;

  @override
  State<_VendorNodeTile> createState() => _VendorNodeTileState();
}

class _VendorNodeTileState extends State<_VendorNodeTile> {
  bool _hovered = false;

  bool get _isExpanded => widget.expandedIds.contains(widget.node.id);

  List<VendorServiceRequestModel> _collectSubtreeServices(String nodeId) {
    final result = <VendorServiceRequestModel>[...(widget.byNode[nodeId] ?? [])];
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
    final isCompact = MediaQuery.sizeOf(context).width < 600;
    final indentPx = isCompact
        ? (widget.depth * 10.0).clamp(0.0, 30.0)
        : widget.depth * 20.0;
    final isNonRoot = widget.depth > 0;
    final subtreeServices = isNonRoot ? _collectSubtreeServices(node.id) : const <VendorServiceRequestModel>[];
    final hasDeletionPending = _collectSubtreeServices(node.id).any((s) => s.isPendingDeletion);
    final firstSvc = subtreeServices.firstOrNull;
    final parentSiblings = widget.byParent[node.parentId] ?? const <_VcnNode>[];
    final stackControls = isCompact && isNonRoot && widget.siblingCount > 1;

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
                color: _hovered
                    ? const Color(0xFFF5F5F5)
                    : AppColors.surface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: _hovered
                      ? const Color(0xFFD0D0D0)
                      : AppColors.border,
                ),
              ),
              child: Padding(
                padding: EdgeInsets.symmetric(
                    horizontal: isCompact ? 10 : 12, vertical: 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        // Chevron / spacer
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

                        // Folder icon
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

                        // Name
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
                          _HierarchyBadge('Shared', AppColors.textSecondary),
                        if (hasDeletionPending)
                          _HierarchyBadge('Deletion Pending', AppColors.error),

                        if (isNonRoot && !stackControls) ...[
                          _VendorAvailabilityActionBtn(
                            availabilityStatus: firstSvc?.availabilityStatus ?? 'active',
                            hasLocationRestriction: firstSvc?.hasLocationRestriction ?? false,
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

                        // Action menu
                        _CategoryActionMenu(
                          onAddSubCategory: () => widget.onAddChild(node.id),
                          onAddService: () => widget.onAddService(node.id),
                          onRename: node.isShared ? null : () => widget.onRename(node),
                          onDelete: node.isShared ? null : () => widget.onDelete(node),
                        ),
                      ],
                    ),
                    if (stackControls) ...[
                      const SizedBox(height: 6),
                      Align(
                        alignment: Alignment.centerRight,
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            _VendorAvailabilityActionBtn(
                              availabilityStatus: firstSvc?.availabilityStatus ?? 'active',
                              hasLocationRestriction: firstSvc?.hasLocationRestriction ?? false,
                              onTap: () => widget.onSetNodeAvailability(node),
                            ),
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
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),

        // Children when expanded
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
              expandedIds: widget.expandedIds,
              onToggle: widget.onToggle,
              onAddChild: widget.onAddChild,
              onAddService: widget.onAddService,
              onRename: widget.onRename,
              onDelete: widget.onDelete,
              onDeleteService: widget.onDeleteService,
              onEditService: widget.onEditService,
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
              depth: widget.depth + 1,
              position: i,
              siblingCount: services.length,
              onDelete: () => widget.onDeleteService(services[i]),
              onEdit: () => widget.onEditService(services[i]),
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

// ── Service leaf tile ─────────────────────────────────────────────────────────

class _VendorServiceTile extends ConsumerStatefulWidget {
  const _VendorServiceTile({
    required this.service,
    required this.depth,
    this.position = 0,
    this.siblingCount = 1,
    required this.onDelete,
    required this.onEdit,
    required this.onSetAvailability,
    this.onMove,
    this.onReposition,
  });

  final VendorServiceRequestModel service;
  final int depth;
  final int position;
  final int siblingCount;
  final VoidCallback onDelete;
  final VoidCallback onEdit;
  final VoidCallback onSetAvailability;
  final void Function(String direction)? onMove;
  final void Function(int targetPosition)? onReposition;

  @override
  ConsumerState<_VendorServiceTile> createState() =>
      _VendorServiceTileState();
}

class _VendorServiceTileState extends ConsumerState<_VendorServiceTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final svc = widget.service;
    final isCompact = MediaQuery.sizeOf(context).width < 640;
    final indentPx = isCompact
        ? (widget.depth * 10.0).clamp(0.0, 30.0)
        : widget.depth * 20.0;
    final isPending = svc.isPending;

    // Lookup any pending price-change or delete-service request for this service.
    VendorServiceRequestModel? pendingPriceChange;
    bool hasPendingDeleteChild = false;
    final allRequests =
        ref.watch(myServiceRequestsProvider).valueOrNull ?? [];
    for (final r in allRequests) {
      if (r.isPending && r.parentRequestId == svc.id) {
        if (r.isPriceChange && pendingPriceChange == null) {
          pendingPriceChange = r;
        } else if (r.isDeleteService) {
          hasPendingDeleteChild = true;
        }
      }
    }
    final isDeletionPending = svc.isPendingDeletion || hasPendingDeleteChild;

    final dotColor = isDeletionPending
        ? AppColors.error
        : isPending
            ? const Color(0xFFF59E0B)
            : pendingPriceChange != null
                ? AppColors.primary
                : AppColors.accent;

    final actionsWrap = Wrap(
      spacing: 5,
      runSpacing: 5,
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _VendorAvailabilityActionBtn(
          availabilityStatus: svc.availabilityStatus,
          hasLocationRestriction: svc.hasLocationRestriction,
          onTap: isPending ? null : widget.onSetAvailability,
        ),
        _TreeActionBtn(
          icon: Icons.schedule_rounded,
          tooltip: isPending ? 'Request pending' : 'Scheduling',
          onTap: isPending
              ? null
              : () => showDialog(
                    context: context,
                    builder: (_) => VendorServiceConfigDialog(
                      serviceId: svc.id,
                      serviceName: svc.serviceName,
                      initialTab: 5,
                    ),
                  ),
          iconColor: const Color(0xFF0369A1),
          bgColor: const Color(0xFFE0F2FE),
        ),
        _TreeActionBtn(
          icon: Icons.tune_rounded,
          tooltip: isPending ? 'Request pending' : 'Configure',
          onTap: isPending
              ? null
              : () => showDialog(
                    context: context,
                    builder: (_) => VendorServiceConfigDialog(
                      serviceId: svc.id,
                      serviceName: svc.serviceName,
                    ),
                  ),
          iconColor: const Color(0xFF4F46E5),
          bgColor: const Color(0xFFEEF0FD),
        ),
        _TreeActionBtn(
          icon: Icons.edit_outlined,
          tooltip: 'Edit',
          onTap: widget.onEdit,
          iconColor: AppColors.textSecondary,
          bgColor: const Color(0xFFF0F0F0),
        ),
        if (widget.siblingCount > 1 &&
            widget.onMove != null &&
            widget.onReposition != null)
          _VendorSortOrderControls(
            position: widget.position,
            siblingCount: widget.siblingCount,
            onMoveUp: () => widget.onMove!('up'),
            onMoveDown: () => widget.onMove!('down'),
            onReposition: (target) => widget.onReposition!(target),
          ),
        _TreeActionBtn(
          icon: Icons.delete_outline_rounded,
          tooltip: 'Delete',
          onTap: widget.onDelete,
          iconColor: AppColors.error,
          bgColor: const Color(0xFFFEF2F2),
        ),
      ],
    );

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        margin: EdgeInsets.only(left: indentPx, bottom: 4),
        decoration: BoxDecoration(
          color: isDeletionPending
              ? AppColors.error.withAlpha(10)
              : isPending
                  ? const Color(0xFFFFFBEB)
                  : pendingPriceChange != null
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
                    : pendingPriceChange != null
                        ? AppColors.primary.withAlpha(60)
                        : _hovered
                            ? const Color(0xFFD0D0D0)
                            : AppColors.border,
          ),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(
              horizontal: isCompact ? 10 : 12, vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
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
                          maxLines: isCompact ? 2 : 1,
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
                    _HierarchyBadge('Deletion Pending', AppColors.error),
                  if (isPending)
                    _HierarchyBadge('Pending', const Color(0xFFF59E0B)),
                  if (!isDeletionPending && !isPending && pendingPriceChange != null)
                    _HierarchyBadge('Price Requested', AppColors.primary),

                  // Inline action buttons on wide screens
                  if (!isCompact) ...[
                    if (!isDeletionPending) ...[
                      const SizedBox(width: 6),
                      actionsWrap,
                    ] else
                      const SizedBox(width: 32),
                  ],
                ],
              ),
              if (isCompact && !isDeletionPending) ...[
                const SizedBox(height: 8),
                Align(alignment: Alignment.centerRight, child: actionsWrap),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ── Catalog group tile (DODO-clone services with full edit actions) ───────────

class _CatNodeTile extends StatefulWidget {
  const _CatNodeTile({
    required this.node,
    required this.depth,
    required this.isRoot,
    this.position = 0,
    this.siblingCount = 1,
    this.parentSiblings,
    required this.pathNames,
    required this.expandedIds,
    required this.onToggle,
    required this.onDeleteService,
    required this.onEditService,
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
  final List<String> pathNames;
  final Set<String> expandedIds;
  final void Function(String) onToggle;
  final Future<void> Function(VendorServiceRequestModel) onDeleteService;
  final Future<void> Function(VendorServiceRequestModel) onEditService;
  final Future<void> Function(_CatNode) onDeleteNode;
  final Future<void> Function(_CatNode) onAddSubcat;
  final void Function(_CatNode, List<String>) onAddService;
  final Future<void> Function(_CatNode) onRename;
  final Future<void> Function(VendorServiceRequestModel) onSetServiceAvailability;
  final Future<void> Function(_CatNode) onSetNodeAvailability;
  final Future<void> Function(
      _CatNode node, List<_CatNode> siblings, String direction) onMoveNode;
  final Future<void> Function(
      _CatNode node, List<_CatNode> siblings, int targetPosition) onRepositionNode;
  final Future<void> Function(
      VendorServiceRequestModel svc,
      List<VendorServiceRequestModel> siblings,
      String direction) onMoveService;
  final Future<void> Function(
      VendorServiceRequestModel svc,
      List<VendorServiceRequestModel> siblings,
      int targetPosition) onRepositionService;
  final List<_CatNode>? parentSiblings;

  @override
  State<_CatNodeTile> createState() => _CatNodeTileState();
}

class _CatNodeTileState extends State<_CatNodeTile> {
  bool _hovered = false;

  bool get _isExpanded => widget.expandedIds.contains(widget.node.id);

  List<VendorServiceRequestModel> _collectSubtreeServices(_CatNode n) {
    final result = <VendorServiceRequestModel>[...n.services];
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
    final isCompact = MediaQuery.sizeOf(context).width < 600;
    final indentPx = isCompact
        ? (widget.depth * 10.0).clamp(0.0, 30.0)
        : widget.depth * 20.0;
    final node = widget.node;
    final isNonRoot = !widget.isRoot;
    final subtreeServices = isNonRoot
        ? _collectSubtreeServices(node)
        : const <VendorServiceRequestModel>[];
    final firstSvc = subtreeServices.firstOrNull;
    final parentSiblings = widget.parentSiblings ?? const <_CatNode>[];
    final stackControls = isCompact &&
        isNonRoot &&
        widget.siblingCount > 1 &&
        parentSiblings.isNotEmpty;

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
                  color:
                      _hovered ? const Color(0xFFD0D0D0) : AppColors.border,
                ),
              ),
              child: Padding(
                padding: EdgeInsets.symmetric(
                    horizontal: isCompact ? 10 : 12, vertical: 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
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
                        if (isNonRoot && !stackControls) ...[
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
                          onRename:
                              node.isVendorNode ? () => widget.onRename(node) : null,
                          onDelete: () => widget.onDeleteNode(node),
                        ),
                      ],
                    ),
                    if (stackControls) ...[
                      const SizedBox(height: 6),
                      Align(
                        alignment: Alignment.centerRight,
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            _VendorAvailabilityActionBtn(
                              availabilityStatus:
                                  firstSvc?.availabilityStatus ?? 'active',
                              hasLocationRestriction:
                                  firstSvc?.hasLocationRestriction ?? false,
                              onTap: () => widget.onSetNodeAvailability(node),
                            ),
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
                          ],
                        ),
                      ),
                    ],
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
              expandedIds: widget.expandedIds,
              onToggle: widget.onToggle,
              onDeleteService: widget.onDeleteService,
              onEditService: widget.onEditService,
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
              depth: widget.depth + 1,
              position: i,
              siblingCount: services.length,
              onDelete: () => widget.onDeleteService(services[i]),
              onEdit: () => widget.onEditService(services[i]),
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

// ── Catalog node action menu ───────────────────────────────────────────────────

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
          size: 16, color: AppColors.textHint),
      padding: EdgeInsets.zero,
      splashRadius: 14,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    );
  }
}

// ── Category action menu ──────────────────────────────────────────────────────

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
          size: 16, color: AppColors.textHint),
      padding: EdgeInsets.zero,
      splashRadius: 14,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    );
  }
}

// ── Inline add button (shown at bottom of expanded category) ──────────────────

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
                  style:
                      TextStyle(fontSize: 13, color: AppColors.textPrimary)),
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
                  style:
                      TextStyle(fontSize: 13, color: AppColors.textPrimary)),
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

// ── Status badge ──────────────────────────────────────────────────────────────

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

// ── Sort order controls (Admin Catalog parity) ────────────────────────────────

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

// ── Service row action button ─────────────────────────────────────────────────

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
            color: disabled ? AppColors.textHint : iconColor,
          ),
        ),
      ),
    );
  }
}

// ── Shared chip ───────────────────────────────────────────────────────────────

class _TreeChip extends StatelessWidget {
  const _TreeChip(this.label, this.bg, this.fg);
  final String label;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        label,
        style: TextStyle(
            fontSize: 11, fontWeight: FontWeight.w600, color: fg),
      ),
    );
  }
}

// ── Service edit dialog ───────────────────────────────────────────────────────

class _EditResult {
  const _EditResult({
    this.price,
    required this.discountType,
    required this.discountValue,
  });
  final double? price;
  final String discountType;
  final double discountValue;
}

class _ServiceEditDialog extends StatefulWidget {
  const _ServiceEditDialog({required this.service});
  final VendorServiceRequestModel service;

  @override
  State<_ServiceEditDialog> createState() => _ServiceEditDialogState();
}

class _ServiceEditDialogState extends State<_ServiceEditDialog> {
  late final TextEditingController _priceCtrl;
  late final TextEditingController _discountValueCtrl;
  late String _discountType;
  String? _priceError;

  @override
  void initState() {
    super.initState();
    final current = widget.service.activePrice ?? widget.service.price;
    _priceCtrl = TextEditingController(
        text: current != null ? current.toStringAsFixed(0) : '');
    _discountType = widget.service.discountType.isEmpty ||
            widget.service.discountType == 'none'
        ? 'none'
        : widget.service.discountType;
    _discountValueCtrl = TextEditingController(
        text: widget.service.discountValue > 0
            ? widget.service.discountValue.toStringAsFixed(0)
            : '');
  }

  @override
  void dispose() {
    _priceCtrl.dispose();
    _discountValueCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final priceStr = _priceCtrl.text.trim();
    final price = priceStr.isEmpty ? null : double.tryParse(priceStr);
    if (priceStr.isNotEmpty && (price == null || price <= 0)) {
      setState(() => _priceError = 'Enter a valid price');
      return;
    }
    final dv = double.tryParse(_discountValueCtrl.text.trim()) ?? 0;
    Navigator.of(context).pop(_EditResult(
      price: price,
      discountType: _discountType,
      discountValue: _discountType == 'none' ? 0 : dv,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Edit: ${widget.service.serviceName}',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _priceCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Price (₹)',
                  prefixText: '₹ ',
                  errorText: _priceError,
                  helperText: 'Leave blank to keep current price',
                ),
                onChanged: (_) => setState(() => _priceError = null),
              ),
              const SizedBox(height: 20),
              const Text('Discount',
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textSecondary)),
              const SizedBox(height: 8),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'none', label: Text('None')),
                  ButtonSegment(value: 'percentage', label: Text('%')),
                  ButtonSegment(value: 'fixed', label: Text('₹ Fixed')),
                ],
                selected: {_discountType},
                onSelectionChanged: (s) =>
                    setState(() => _discountType = s.first),
                style: ButtonStyle(
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                ),
              ),
              if (_discountType != 'none') ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _discountValueCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: _discountType == 'percentage'
                        ? 'Discount %'
                        : 'Discount Amount (₹)',
                    prefixText:
                        _discountType == 'percentage' ? '' : '₹ ',
                    suffixText:
                        _discountType == 'percentage' ? '%' : null,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel')),
        FilledButton(
          onPressed: _submit,
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.primary,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

// ── Name prompt helper ────────────────────────────────────────────────────────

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
