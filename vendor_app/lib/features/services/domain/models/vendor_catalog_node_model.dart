class VendorCatalogNodeModel {
  const VendorCatalogNodeModel({
    required this.id,
    required this.vendorId,
    required this.name,
    this.parentId,
    this.sortOrder = 0,
    this.serviceCount = 0,
    this.children = const [],
  });

  final String id;
  final String vendorId;
  final String name;
  final String? parentId;
  final int sortOrder;
  final int serviceCount;
  final List<VendorCatalogNodeModel> children;

  bool get isRoot => parentId == null;

  VendorCatalogNodeModel copyWith({List<VendorCatalogNodeModel>? children}) =>
      VendorCatalogNodeModel(
        id: id,
        vendorId: vendorId,
        name: name,
        parentId: parentId,
        sortOrder: sortOrder,
        serviceCount: serviceCount,
        children: children ?? this.children,
      );

  factory VendorCatalogNodeModel.fromMap(Map<String, dynamic> m) =>
      VendorCatalogNodeModel(
        id: m['id'] as String,
        vendorId: m['vendor_id'] as String? ?? '',
        name: m['name'] as String,
        parentId: m['parent_id'] as String?,
        sortOrder: (m['sort_order'] as num?)?.toInt() ?? 0,
        serviceCount: (m['service_count'] as num?)?.toInt() ?? 0,
      );

  /// Builds a tree from a flat list returned by get_vendor_catalog_tree.
  /// Nodes without a matching parent are attached to the virtual root (parentId = null).
  static List<VendorCatalogNodeModel> buildTree(
      List<VendorCatalogNodeModel> flat) {
    final byId = {for (final n in flat) n.id: n};
    final childrenMap = <String, List<VendorCatalogNodeModel>>{};

    for (final n in flat) {
      if (n.parentId != null && byId.containsKey(n.parentId)) {
        childrenMap.putIfAbsent(n.parentId!, () => []).add(n);
      }
    }

    List<VendorCatalogNodeModel> attach(VendorCatalogNodeModel node) {
      final kids = (childrenMap[node.id] ?? [])
          .map(attach)
          .expand((e) => e)
          .toList();
      return [node.copyWith(children: kids)];
    }

    final roots = flat.where((n) => n.parentId == null || !byId.containsKey(n.parentId));
    return roots.expand(attach).toList()
      ..sort((a, b) {
        final cmp = a.sortOrder.compareTo(b.sortOrder);
        return cmp != 0 ? cmp : a.name.compareTo(b.name);
      });
  }
}

/// Result of selecting a placement in VendorHierarchyPicker.
sealed class VendorPlacement {
  const VendorPlacement();
  String get displayPath;
}

class VendorNodePlacement extends VendorPlacement {
  const VendorNodePlacement({required this.nodeId, required this.displayPath});
  final String nodeId;
  @override
  final String displayPath;
}

class DodoCatalogPlacement extends VendorPlacement {
  const DodoCatalogPlacement(
      {required this.catalogNodeId, required this.displayPath});
  final String catalogNodeId;
  @override
  final String displayPath;
}
