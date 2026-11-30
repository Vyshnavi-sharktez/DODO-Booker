import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'vcs_providers.dart';

class VcsHierarchyNode {
  const VcsHierarchyNode({
    required this.name,
    required this.directVendorIds,
    required this.children,
  });
  final String name;
  final Set<String> directVendorIds;
  final Map<String, VcsHierarchyNode> children;

  Set<String> get allVendorIds {
    final r = Set<String>.from(directVendorIds);
    for (final c in children.values) {
      r.addAll(c.directVendorIds);
    }
    return r;
  }
}

class VcsHierarchicalFilterData {
  const VcsHierarchicalFilterData({
    required this.roots,
    required this.vendorEntries,
    this.minPrice,
    this.maxPrice,
  });

  final Map<String, VcsHierarchyNode> roots;
  final Map<String, List<VcsServiceFilterEntry>> vendorEntries;
  final double? minPrice;
  final double? maxPrice;

  static String _norm(String s) =>
      s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  Set<String> resolveVendorIds(Set<String> selectedNames) {
    if (selectedNames.isEmpty) return {};
    final result = <String>{};
    for (final name in selectedNames) {
      final normName = _norm(name);
      final rootEntry =
          roots.entries.where((e) => _norm(e.key) == normName).firstOrNull;
      if (rootEntry != null) {
        result.addAll(rootEntry.value.allVendorIds);
      } else {
        for (final r in roots.values) {
          final subEntry = r.children.entries
              .where((e) => _norm(e.key) == normName)
              .firstOrNull;
          if (subEntry != null) {
            result.addAll(subEntry.value.directVendorIds);
          }
        }
      }
    }
    return result;
  }
}

final vcsHierarchicalFilterDataProvider =
    FutureProvider.family<VcsHierarchicalFilterData, String>(
  (ref, categoryId) async {
    final vendors = await ref.watch(vcsVendorsProvider(categoryId).future);
    if (vendors.isEmpty) {
      return const VcsHierarchicalFilterData(roots: {}, vendorEntries: {});
    }

    final baseData =
        await ref.watch(vcsCategoryFilterDataProvider(categoryId).future);

    final servicesPerVendor = await Future.wait(
      vendors.map(
        (v) => ref.watch(
          vendorVcsProvider((vendorId: v.id, categoryId: null)).future,
        ),
      ),
    );

    final canonicalNames = <String, String>{};
    String canonical(String raw) {
      final norm = raw.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
      return canonicalNames.putIfAbsent(norm, () => raw);
    }

    final rootDirectVendors = <String, Set<String>>{};
    final rootSubcatVendors = <String, Map<String, Set<String>>>{};

    for (var i = 0; i < vendors.length; i++) {
      final vendorId = vendors[i].id;
      for (final svc in servicesPerVendor[i]) {
        final rawRoot =
            (svc.vendorRootCategoryName ?? svc.categoryName)?.trim() ?? '';
        if (rawRoot.isEmpty) continue;
        final canonRoot = canonical(rawRoot);
        final normRoot = rawRoot.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

        final rawSub = svc.categoryName?.trim() ?? '';
        final normSub = rawSub.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

        if (rawSub.isNotEmpty && normSub != normRoot) {
          final canonSub = canonical(rawSub);
          rootSubcatVendors
              .putIfAbsent(canonRoot, () => {})
              .putIfAbsent(canonSub, () => {})
              .add(vendorId);
        } else {
          rootDirectVendors.putIfAbsent(canonRoot, () => {}).add(vendorId);
        }
      }
    }

    final allRootNames = <String>{
      ...rootDirectVendors.keys,
      ...rootSubcatVendors.keys,
    };
    final sortedRootNames = allRootNames.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

    final roots = <String, VcsHierarchyNode>{};
    for (final rootName in sortedRootNames) {
      final subcatMap = rootSubcatVendors[rootName] ?? {};
      final sortedSubcats = subcatMap.keys.toList()
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      final children = <String, VcsHierarchyNode>{};
      for (final subcatName in sortedSubcats) {
        children[subcatName] = VcsHierarchyNode(
          name: subcatName,
          directVendorIds: subcatMap[subcatName]!,
          children: {},
        );
      }
      roots[rootName] = VcsHierarchyNode(
        name: rootName,
        directVendorIds: rootDirectVendors[rootName] ?? {},
        children: children,
      );
    }

    return VcsHierarchicalFilterData(
      roots: roots,
      vendorEntries: baseData.vendorEntries,
      minPrice: baseData.minPrice,
      maxPrice: baseData.maxPrice,
    );
  },
);
