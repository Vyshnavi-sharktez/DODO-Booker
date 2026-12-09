import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/search/search_scope.dart';
import '../../../core/widgets/app_header.dart';
import '../../cart/providers/cart_provider.dart';
import '../../cart/widgets/cart_side_panel.dart';
import '../../catalog/widgets/catalog_node_card.dart';
import '../../category/services/category_providers.dart';
import '../../instahelp/widgets/instahelp_sheet.dart';
import '../../profile/utils/profile_launcher.dart';
import '../../vendor_custom_service/models/vendor_custom_service_model.dart';
import '../../vendor_custom_service/widgets/vendor_custom_service_sheet.dart';
import '../models/vcs_vendor_model.dart';
import '../providers/vcs_hierarchical_filter.dart';
import '../providers/vcs_providers.dart';
import '../widgets/hierarchical_filter_panel.dart';

// ── Vendor-detail hierarchy helpers ──────────────────────────────────────────

class _VendorSvcNode {
  _VendorSvcNode(this.name, {this.sortOrder = 0, this.imageUrl});
  final String name;
  int sortOrder;
  String? imageUrl;
  final Map<String, _VendorSvcNode> children = {};
  final List<VendorCustomServiceModel> leafServices = [];
  int get totalCount =>
      leafServices.length +
      children.values.fold(0, (s, n) => s + n.totalCount);
  String? get representativeImageUrl {
    if (imageUrl != null && imageUrl!.trim().isNotEmpty) return imageUrl;
    for (final s in leafServices) {
      if (s.imageUrl != null && s.imageUrl!.trim().isNotEmpty) {
        return s.imageUrl;
      }
    }
    for (final child in children.values) {
      final img = child.representativeImageUrl;
      if (img != null && img.trim().isNotEmpty) return img;
    }
    return null;
  }
}

String? _nonEmptyUrl(String? url) {
  final trimmed = url?.trim();
  return (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
}

_VendorSvcNode _buildVendorSvcTree(
  List<VendorCustomServiceModel> services,
  Map<String, VcsTreeNode> dodoCatalogNodes,
  Map<String, VcsTreeNode> vendorNodes,
) {
  final root = _VendorSvcNode('__root__');
  final persistedNodeOrders = <String, int>{};
  for (final svc in services) {
    persistedNodeOrders.addAll(svc.nodeSortOrders);
  }
  for (final svc in services) {
    final rootIconUrl = _nonEmptyUrl(svc.categoryIconKey);
    List<({String name, int sortOrder, String? imageUrl})> path;

    if (svc.vendorNodeId != null && vendorNodes.containsKey(svc.vendorNodeId)) {
      // Walk vendor_catalog_nodes via parent_id exclusively — independent of DODO hierarchy.
      final ancestors = <({String name, int sortOrder, String? imageUrl})>[];
      String? curId = svc.vendorNodeId;
      for (int i = 0; i < 20 && curId != null; i++) {
        final node = vendorNodes[curId];
        if (node == null) break;
        ancestors.insert(
            0, (name: node.name, sortOrder: node.sortOrder, imageUrl: null));
        curId = node.parentId;
      }
      if (ancestors.isNotEmpty && rootIconUrl != null) {
        final first = ancestors.first;
        ancestors[0] = (
          name: first.name,
          sortOrder: first.sortOrder,
          imageUrl: rootIconUrl,
        );
      }
      path = ancestors.isEmpty
          ? [(name: 'Uncategorized', sortOrder: 0, imageUrl: rootIconUrl)]
          : ancestors;
    } else if (svc.sourceCatalogNodeId != null &&
        dodoCatalogNodes.containsKey(svc.sourceCatalogNodeId)) {
      // Build path from DODO catalog tree
      final sourceNode = dodoCatalogNodes[svc.sourceCatalogNodeId]!;
      final ancestors = <({String name, int sortOrder, String? imageUrl})>[];
      String? parentId = sourceNode.parentId;
      for (int i = 0; i < 20 && parentId != null; i++) {
        final parent = dodoCatalogNodes[parentId];
        if (parent == null) break;
        final so = persistedNodeOrders[parent.id] ?? parent.sortOrder;
        ancestors.insert(0, (
          name: parent.name,
          sortOrder: so,
          imageUrl: _nonEmptyUrl(parent.imageUrl),
        ));
        parentId = parent.parentId;
      }
      if (ancestors.isNotEmpty) {
        final first = ancestors.first;
        ancestors[0] = (
          name: first.name,
          sortOrder: first.sortOrder,
          imageUrl: rootIconUrl ?? first.imageUrl,
        );
      }
      path = ancestors.isEmpty
          ? [
              (
                name: sourceNode.name,
                sortOrder:
                    persistedNodeOrders[sourceNode.id] ?? sourceNode.sortOrder,
                imageUrl: rootIconUrl ?? _nonEmptyUrl(sourceNode.imageUrl),
              )
            ]
          : ancestors;
    } else {
      path = [
        (
          name: svc.categoryName ?? 'Uncategorized',
          sortOrder: 0,
          imageUrl: rootIconUrl,
        )
      ];
    }

    var node = root;
    for (final segment in path) {
      node = node.children.putIfAbsent(
        segment.name,
        () => _VendorSvcNode(
          segment.name,
          sortOrder: segment.sortOrder,
          imageUrl: segment.imageUrl,
        ),
      );
      if ((node.imageUrl == null || node.imageUrl!.trim().isEmpty) &&
          segment.imageUrl != null) {
        node.imageUrl = segment.imageUrl;
      }
    }
    node.leafServices.add(svc);
  }

  void sortLeafServices(_VendorSvcNode n) {
    n.leafServices.sort((a, b) {
      final so = a.sortOrder.compareTo(b.sortOrder);
      return so != 0
          ? so
          : a.serviceName.toLowerCase().compareTo(b.serviceName.toLowerCase());
    });
    for (final child in n.children.values) {
      sortLeafServices(child);
    }
  }

  sortLeafServices(root);
  return root;
}

/// Walks a built [_VendorSvcNode] tree to find the path segments, containing
/// node, and resolved [VendorCustomServiceModel] for [serviceId].
({List<String> path, _VendorSvcNode node, VendorCustomServiceModel service})?
    _findServiceInTree(_VendorSvcNode root, String serviceId) {
  for (final svc in root.leafServices) {
    if (svc.id == serviceId) {
      return (path: const [], node: root, service: svc);
    }
  }
  for (final entry in root.children.entries) {
    final found = _findServiceInTree(entry.value, serviceId);
    if (found != null) {
      return (
        path: [entry.key, ...found.path],
        node: found.node,
        service: found.service,
      );
    }
  }
  return null;
}

class VendorDetailScreen extends ConsumerStatefulWidget {
  const VendorDetailScreen({
    super.key,
    required this.vendorId,
    this.initialCategoryId,
    this.vendorName,
    this.categoryName,
    this.initialVendor,
    this.showInstaHelp = false,
    this.initialInstaHelpTab = 0,
    this.selectedService,
    this.selectedRootCategoryName,
  });

  final String vendorId;
  final String? initialCategoryId;
  final String? vendorName;
  final String? categoryName;
  final VcsVendorModel? initialVendor;
  final bool showInstaHelp;
  final int initialInstaHelpTab;
  final VendorCustomServiceModel? selectedService;
  final String? selectedRootCategoryName;

  @override
  ConsumerState<VendorDetailScreen> createState() => _VendorDetailScreenState();
}

class _VendorDetailScreenState extends ConsumerState<VendorDetailScreen> {
  final Set<String> _selectedCategories = {};
  int? _selectedInstaHelpTab;
  bool _didSeedInitialCategory = false;
  bool _didSeedSelectedService = false;
  bool _scheduledSelectedServiceSeed = false;
  bool _didOpenSelectedServiceDialog = false;

  // Catalog-style browse navigation for the services pane
  List<String> _vcsPath = [];
  String? _vcsActiveSubName;
  final _vcsHistory = <({List<String> path, String? subName})>[];

  @override
  void initState() {
    super.initState();
    if (widget.showInstaHelp) {
      _selectedInstaHelpTab = widget.initialInstaHelpTab;
    }
    // Pre-seed with the VCS root category name the customer selected on the
    // Home screen ("Vendor Services") or vendor list screen.
    final initialCat = (widget.selectedRootCategoryName?.trim().isNotEmpty ?? false)
        ? widget.selectedRootCategoryName!.trim()
        : ((widget.categoryName != null &&
                widget.categoryName!.trim().isNotEmpty &&
                widget.categoryName!.trim().toLowerCase() != 'vendors')
            ? widget.categoryName!.trim()
            : null);
    if (initialCat != null) {
      _selectedCategories.add(initialCat);
      _didSeedInitialCategory = true;
    }
  }

  @override
  void didUpdateWidget(covariant VendorDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.vendorId != oldWidget.vendorId ||
        widget.selectedService?.id != oldWidget.selectedService?.id) {
      _didSeedSelectedService = false;
      _scheduledSelectedServiceSeed = false;
      _didOpenSelectedServiceDialog = false;
      if (widget.selectedService == null) {
        _resetVcsNav();
      }
    }
  }

  void _clearAll() => setState(() { _selectedCategories.clear(); _resetVcsNav(); });

  bool get _vcsCanGoBack => _vcsHistory.isNotEmpty;

  void _resetVcsNav() {
    _didSeedSelectedService = true;
    _vcsPath = [];
    _vcsActiveSubName = null;
    _vcsHistory.clear();
  }

  void _vcsBrowse(String name) {
    _vcsHistory.add((path: List<String>.from(_vcsPath), subName: _vcsActiveSubName));
    setState(() { _vcsPath = [..._vcsPath, name]; _vcsActiveSubName = null; });
  }

  void _vcsSelectSub(String? name) {
    if (_vcsActiveSubName == name) return;
    setState(() => _vcsActiveSubName = name);
  }

  void _vcsGoBack() {
    if (_vcsHistory.isNotEmpty) {
      final prev = _vcsHistory.removeLast();
      setState(() { _vcsPath = prev.path; _vcsActiveSubName = prev.subName; });
    }
  }

  int get _activeFilterCount => _selectedCategories.length;

  static String _normCat(String s) =>
      s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  VcsVendorModel? _findVendor(List<VcsVendorModel>? vendors) {
    if (vendors == null) return null;
    for (final v in vendors) {
      if (v.id == widget.vendorId) return v;
    }
    return null;
  }

  /// Root category name for a service — always the vendor_categories name.
  static String _rootCat(VendorCustomServiceModel s) =>
      (s.vendorRootCategoryName ?? s.categoryName ?? '').trim();

  /// Extracts distinct ROOT category names offered by this vendor.
  List<String> _extractVendorCategories(
      List<VendorCustomServiceModel> services) {
    final seenNormalized = <String>{};
    final result = <String>[];
    for (final s in services) {
      final cat = _rootCat(s);
      if (cat.isNotEmpty && seenNormalized.add(_normCat(cat))) {
        result.add(cat);
      }
    }
    result.sort();
    return result;
  }

  /// Builds a 2-level hierarchy (root → subcat) from vendor services for the
  /// sidebar filter. VcsHierarchyNode.directVendorIds is not meaningful here
  /// (single-vendor context) — it's used only for showing expand/collapse.
  Map<String, VcsHierarchyNode> _buildVendorHierarchy(
      List<VendorCustomServiceModel> services) {
    const placeholder = {'self'};
    final rootSubcats = <String, Set<String>>{};
    for (final s in services) {
      final root = _rootCat(s);
      if (root.isEmpty) continue;
      final rawSub = s.categoryName?.trim() ?? '';
      if (rawSub.isNotEmpty && _normCat(rawSub) != _normCat(root)) {
        rootSubcats.putIfAbsent(root, () => {}).add(rawSub);
      } else {
        rootSubcats.putIfAbsent(root, () => {});
      }
    }
    final hierarchy = <String, VcsHierarchyNode>{};
    for (final entry in rootSubcats.entries) {
      final subcats = entry.value.toList()..sort();
      final children = <String, VcsHierarchyNode>{
        for (final sub in subcats)
          sub: VcsHierarchyNode(
              name: sub, directVendorIds: placeholder, children: {}),
      };
      hierarchy[entry.key] = VcsHierarchyNode(
        name: entry.key,
        directVendorIds: placeholder,
        children: children,
      );
    }
    return hierarchy;
  }

  /// Hierarchy-aware toggle: selecting a root clears its subcats; selecting a
  /// subcat deselects its parent root.
  void _toggleCategory(
      String name, Map<String, VcsHierarchyNode> hierarchy) {
    setState(() {
      final normName = _normCat(name);
      final hadMatch = _selectedCategories.any((c) => _normCat(c) == normName);
      if (hadMatch) {
        _selectedCategories.removeWhere((c) => _normCat(c) == normName);
      } else {
        _selectedCategories.add(name);
        final rootNode = hierarchy.entries
            .where((e) => _normCat(e.key) == normName)
            .map((e) => e.value)
            .firstOrNull;
        if (rootNode != null) {
          for (final sub in rootNode.children.keys) {
            _selectedCategories.removeWhere((c) => _normCat(c) == _normCat(sub));
          }
        } else {
          for (final entry in hierarchy.entries) {
            if (entry.value.children.keys.any((k) => _normCat(k) == normName)) {
              _selectedCategories
                  .removeWhere((c) => _normCat(c) == _normCat(entry.key));
              break;
            }
          }
        }
      }
      _resetVcsNav();
    });
  }

  /// Filters services by selected categories (root or subcat).
  List<VendorCustomServiceModel> _filterAndSortServices(
      List<VendorCustomServiceModel> services) {
    if (_selectedCategories.isEmpty) return services.toList();

    final selectedNorms = _selectedCategories.map(_normCat).toSet();
    return services.where((s) {
      final root = _rootCat(s);
      if (root.isNotEmpty && selectedNorms.contains(_normCat(root))) return true;
      final sub = s.categoryName?.trim() ?? '';
      if (sub.isNotEmpty && selectedNorms.contains(_normCat(sub))) return true;
      return false;
    }).toList();
  }

  void _handleBackToCategory(BuildContext context, String? resolvedCategoryName) {
    if (context.canPop()) {
      context.pop();
    } else if (widget.initialCategoryId != null) {
      context.go(
        '/vendor-catalog/category/${widget.initialCategoryId}',
        extra: resolvedCategoryName ?? 'Vendors',
      );
    } else {
      context.go('/');
    }
  }

  @override
  Widget build(BuildContext context) {
    final servicesAsync = ref.watch(vendorVcsProvider(
      (vendorId: widget.vendorId, categoryId: null),
    ));

    final nodesAsync = ref.watch(vcsCatalogTreeProvider);
    final vendorNodesAsync = ref.watch(vendorNodeTreeProvider(widget.vendorId));
    final nodesById = nodesAsync.valueOrNull ?? const {};
    final vendorNodesById = vendorNodesAsync.valueOrNull ?? const {};

    final categoryVendors = widget.initialCategoryId != null
        ? ref.watch(vcsVendorsProvider(widget.initialCategoryId!)).asData?.value
        : null;
    final allVendors = ref.watch(allVcsVendorsProvider).asData?.value;

    final VcsVendorModel? vendorProfile = widget.initialVendor ??
        _findVendor(categoryVendors) ??
        _findVendor(allVendors);

    final allServices =
        servicesAsync.asData?.value ?? const <VendorCustomServiceModel>[];

    final displayName = vendorProfile?.businessName ??
        widget.vendorName ??
        (allServices.isNotEmpty ? allServices.first.vendorName : 'Vendor');

    final vcsCategories = ref.watch(vcsCategoriesProvider).asData?.value;
    final categoryFromId = widget.initialCategoryId != null
        ? (vcsCategories
                ?.where((c) => c.id == widget.initialCategoryId)
                .map((c) => c.name)
                .firstOrNull ??
            allServices
                .where((s) =>
                    s.globalCategoryId == widget.initialCategoryId ||
                    s.vendorCategoryId == widget.initialCategoryId)
                .map((s) => s.vendorRootCategoryName ?? s.categoryName)
                .firstOrNull)
        : null;

    final resolvedCategoryName = widget.selectedRootCategoryName ??
        ((widget.categoryName != null &&
                widget.categoryName!.trim().isNotEmpty &&
                widget.categoryName!.trim().toLowerCase() != 'vendors')
            ? widget.categoryName
            : null) ??
        categoryFromId ??
        (allServices.isNotEmpty
            ? (allServices.first.vendorRootCategoryName ??
                allServices.first.categoryName)
            : null);

    // If opened via direct URL/refresh with initialCategoryId (where extra was
    // null), seed _selectedCategories once the category name resolves.
    if (!_didSeedInitialCategory &&
        widget.initialCategoryId != null &&
        categoryFromId != null &&
        categoryFromId.trim().isNotEmpty) {
      _didSeedInitialCategory = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          setState(() => _selectedCategories.add(categoryFromId.trim()));
        }
      });
    }

    final vendorCategories = _extractVendorCategories(allServices);
    final vendorHierarchy = _buildVendorHierarchy(allServices);
    // Keep all vendor categories visible in the sidebar so the customer sees
    // the pre-selected category checked alongside any other categories offered.
    final filteredSidebarHierarchy = vendorHierarchy;
    final preselectedTarget =
        widget.selectedRootCategoryName ?? resolvedCategoryName;
    final sidebarExpandedRoots = preselectedTarget != null
        ? vendorHierarchy.keys
            .where((k) => _normCat(k) == _normCat(preselectedTarget))
            .toSet()
        : null;
    final isWide = MediaQuery.sizeOf(context).width >= 768;
    final horizontalPad = isWide ? 20.0 : 16.0;
    final cartItems = ref.watch(cartProvider);
    final hasCart = isWide && cartItems.isNotEmpty;

    final filteredAllServices = _filterAndSortServices(allServices);
    final targetServiceInList = widget.selectedService == null
        ? null
        : allServices
            .where((s) => s.id == widget.selectedService!.id)
            .firstOrNull;
    final waitingForSelectedServiceTree = widget.selectedService != null &&
        !_didSeedSelectedService &&
        servicesAsync.hasValue &&
        ((targetServiceInList?.vendorNodeId != null &&
                vendorNodesAsync.isLoading &&
                !vendorNodesAsync.hasValue) ||
            (targetServiceInList?.vendorNodeId == null &&
                targetServiceInList?.sourceCatalogNodeId != null &&
                nodesAsync.isLoading &&
                !nodesAsync.hasValue));

    List<String> effectiveVcsPath = _vcsPath;
    String? effectiveVcsActiveSubName = _vcsActiveSubName;

    if (widget.selectedService != null &&
        !_didSeedSelectedService &&
        servicesAsync.hasValue &&
        !waitingForSelectedServiceTree) {
      final seedTree =
          _buildVendorSvcTree(filteredAllServices, nodesById, vendorNodesById);
      final match = _findServiceInTree(seedTree, widget.selectedService!.id);
      if (match != null && match.path.isNotEmpty) {
        final trimmedName = match.service.serviceName.trim();
        final seededSubName = trimmedName.isNotEmpty ? trimmedName : null;
        final seededHistory = <({List<String> path, String? subName})>[
          for (int i = 0; i < match.path.length; i++)
            (path: match.path.sublist(0, i), subName: null),
        ];
        final serviceForDialog = match.service;
        effectiveVcsPath = match.path;
        effectiveVcsActiveSubName = seededSubName;
        if (!_scheduledSelectedServiceSeed) {
          _scheduledSelectedServiceSeed = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            setState(() {
              _didSeedSelectedService = true;
              _vcsPath = List<String>.from(match.path);
              _vcsActiveSubName = seededSubName;
              _vcsHistory
                ..clear()
                ..addAll(seededHistory);
            });
            if (!_didOpenSelectedServiceDialog) {
              _didOpenSelectedServiceDialog = true;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted) return;
                VendorCustomServiceSheet.show(context, serviceForDialog);
              });
            }
          });
        }
      } else if (!_scheduledSelectedServiceSeed) {
        _scheduledSelectedServiceSeed = true;
        final fallbackService = widget.selectedService!;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          setState(() => _didSeedSelectedService = true);
          if (!_didOpenSelectedServiceDialog) {
            _didOpenSelectedServiceDialog = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) return;
              VendorCustomServiceSheet.show(context, fallbackService);
            });
          }
        });
      }
    }

    final effectiveVcsCanGoBack = _vcsCanGoBack ||
        (widget.selectedService != null &&
            !_didSeedSelectedService &&
            effectiveVcsPath.isNotEmpty);

    final activeHeaderCategory = widget.showInstaHelp
        ? switch (_selectedInstaHelpTab ?? widget.initialInstaHelpTab) {
            1 => 'Instant',
            2 => 'Car Wash',
            _ => 'Scheduled',
          }
        : (_selectedCategories.length == 1
            ? _selectedCategories.first
            : (effectiveVcsPath.isNotEmpty
                ? effectiveVcsPath.first
                : resolvedCategoryName));
    final subPathSegments = (widget.showInstaHelp || effectiveVcsPath.isEmpty)
        ? const <String>[]
        : (activeHeaderCategory != null &&
                _normCat(effectiveVcsPath.first) ==
                    _normCat(activeHeaderCategory)
            ? effectiveVcsPath.sublist(1)
            : effectiveVcsPath);

    final pageBody = Column(
      children: [
        // Top sub-header with back button & breadcrumb navigation
        _VendorDetailSubHeader(
          rootLabel: widget.showInstaHelp ? 'InstaHelp' : 'Vendor Catalog',
          categoryName: activeHeaderCategory,
          vendorName: displayName,
          subPathSegments: subPathSegments,
          serviceCount: widget.showInstaHelp ? 0 : allServices.length,
          onBack: () {
            if (effectiveVcsCanGoBack) {
              _vcsGoBack();
            } else {
              _handleBackToCategory(context, resolvedCategoryName);
            }
          },
          onHomeTap: () => context.go('/'),
          onCategoryTap: () =>
              _handleBackToCategory(context, resolvedCategoryName),
          onVendorTap: effectiveVcsPath.isNotEmpty
              ? () => setState(_resetVcsNav)
              : null,
          onSubPathTap: (subIndex) {
            final offset = effectiveVcsPath.length - subPathSegments.length;
            final targetLen = offset + subIndex + 1;
            if (targetLen < effectiveVcsPath.length) {
              setState(() {
                _didSeedSelectedService = true;
                _vcsPath = effectiveVcsPath.sublist(0, targetLen);
                _vcsActiveSubName = null;
                _vcsHistory
                  ..clear()
                  ..addAll([
                    for (int i = 0; i < targetLen; i++)
                      (path: effectiveVcsPath.sublist(0, i), subName: null),
                  ]);
              });
            }
          },
        ),
        const Divider(height: 1, color: AppColors.border),
        // Main body: Persistent left filter sidebar + right vendor services grid
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (isWide)
                _VendorDetailFilterSidebar(
                  vendorCategories: vendorCategories,
                  vendorHierarchy: filteredSidebarHierarchy,
                  selectedCategories: _selectedCategories,
                  onToggleCategory: (c) =>
                      _toggleCategory(c, vendorHierarchy),
                  onClearAll: _clearAll,
                  showInstaHelp: widget.showInstaHelp,
                  initialInstaHelpTab: _selectedInstaHelpTab ?? widget.initialInstaHelpTab,
                  onInstaHelpModeTap: (tab) => setState(() => _selectedInstaHelpTab = tab),
                  initiallyExpandedRoots: sidebarExpandedRoots,
                ),
              Expanded(
                child: (widget.showInstaHelp && _selectedInstaHelpTab != null)
                    ? InstaHelpContent(
                        key: ValueKey(_selectedInstaHelpTab),
                        initialTab: _selectedInstaHelpTab!,
                        vendorId: widget.vendorId,
                        assignedVendorId: widget.vendorId,
                        hideModeTabs: true,
                        onClose: () => setState(() => _selectedInstaHelpTab = null),
                      )
                    : servicesAsync.when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (e, _) => Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.error_outline_rounded,
                              size: 48, color: AppColors.textHint),
                          const SizedBox(height: 12),
                          Text(
                            'Failed to load services',
                            style: GoogleFonts.inter(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  data: (services) {
                    if (waitingForSelectedServiceTree) {
                      return const Center(child: CircularProgressIndicator());
                    }

                    final filteredServices =
                        _filterAndSortServices(services);
                    final fullTree =
                        _buildVendorSvcTree(services, nodesById, vendorNodesById);
                    final tree =
                        _buildVendorSvcTree(filteredServices, nodesById, vendorNodesById);

                    // Resolve effective browse node from path, resetting if stale
                    _VendorSvcNode effectiveNode = tree;
                    bool pathValid = true;
                    for (final seg in effectiveVcsPath) {
                      final child = effectiveNode.children[seg];
                      if (child == null) { pathValid = false; break; }
                      effectiveNode = child;
                    }
                    if (!pathValid) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) setState(_resetVcsNav);
                      });
                      effectiveNode = tree;
                    }

                    // Sort children: "Uncategorized"/"Other" always last, then by sortOrder
                    List<MapEntry<String, _VendorSvcNode>> sortedEntries(
                        Map<String, _VendorSvcNode> map) {
                      return map.entries.toList()
                        ..sort((a, b) {
                          final aOther = a.key == 'Uncategorized' || a.key == 'Other';
                          final bOther = b.key == 'Uncategorized' || b.key == 'Other';
                          if (aOther && !bOther) return 1;
                          if (!aOther && bOther) return -1;
                          final so = a.value.sortOrder.compareTo(b.value.sortOrder);
                          return so != 0 ? so : a.key.compareTo(b.key);
                        });
                    }

                    final isAtRoot = effectiveVcsPath.isEmpty;
                    final isLeafSubcategoryView =
                        !isAtRoot && effectiveNode.children.isEmpty;
                    final sortedChildEntries =
                        sortedEntries(effectiveNode.children);
                    final activeSubNorm = effectiveVcsActiveSubName != null
                        ? _normCat(effectiveVcsActiveSubName)
                        : null;
                    final activeSubMatchesChild = activeSubNorm != null &&
                        sortedChildEntries
                            .any((e) => _normCat(e.key) == activeSubNorm);
                    final activeSubMatchesLeaf = activeSubNorm != null &&
                        effectiveNode.leafServices
                            .any((s) => _normCat(s.serviceName) == activeSubNorm);
                    final isLeafServiceFiltered = !isAtRoot &&
                        activeSubNorm != null &&
                        (isLeafSubcategoryView ||
                            (!activeSubMatchesChild && activeSubMatchesLeaf));

                    // When inside a leaf subcategory (products view), display the
                    // product names as the top chips; otherwise display child
                    // category/subcategory names.
                    final List<String> chipNames;
                    if (isAtRoot) {
                      chipNames = sortedEntries(fullTree.children)
                          .map((e) => e.key)
                          .toList();
                    } else if (isLeafSubcategoryView) {
                      final seenProductNames = <String>{};
                      chipNames = [
                        for (final svc in effectiveNode.leafServices)
                          if (svc.serviceName.trim().isNotEmpty &&
                              seenProductNames.add(_normCat(svc.serviceName)))
                            svc.serviceName.trim(),
                      ];
                    } else if (isLeafServiceFiltered) {
                      final seenNames = <String>{};
                      chipNames = [
                        for (final e in sortedChildEntries)
                          if (seenNames.add(_normCat(e.key))) e.key,
                        for (final svc in effectiveNode.leafServices)
                          if (svc.serviceName.trim().isNotEmpty &&
                              seenNames.add(_normCat(svc.serviceName)))
                            svc.serviceName.trim(),
                      ];
                    } else {
                      chipNames = sortedChildEntries.map((e) => e.key).toList();
                    }

                    // Determine which chip is highlighted:
                    // - At root level: the single selected root category (if any).
                    // - At subcategory or product level: effectiveVcsActiveSubName (null = "All").
                    String? activeChipName;
                    if (isAtRoot) {
                      if (_selectedCategories.length == 1) {
                        final selNorm = _normCat(_selectedCategories.first);
                        activeChipName = chipNames
                            .where((c) => _normCat(c) == selNorm)
                            .firstOrNull;
                      } else {
                        activeChipName = effectiveVcsActiveSubName;
                      }
                    } else {
                      activeChipName = activeSubNorm == null
                          ? null
                          : (chipNames
                                  .where((c) => _normCat(c) == activeSubNorm)
                                  .firstOrNull ??
                              effectiveVcsActiveSubName);
                    }

                    final displayNode = effectiveNode;
                    var browsableEntries = sortedEntries(displayNode.children);
                    if (!isAtRoot &&
                        !isLeafSubcategoryView &&
                        effectiveVcsActiveSubName != null) {
                      browsableEntries = browsableEntries
                          .where((e) => _normCat(e.key) == activeSubNorm)
                          .toList();
                    }
                    var leafServices = displayNode.leafServices;
                    if (isLeafServiceFiltered) {
                      leafServices = leafServices
                          .where((s) => _normCat(s.serviceName) == activeSubNorm)
                          .toList();
                    }
                    final hasContent = browsableEntries.isNotEmpty || leafServices.isNotEmpty;
                    final bottomPad = isWide ? 40.0 : 88.0 + MediaQuery.of(context).padding.bottom;

                    return CustomScrollView(
                      slivers: [
                        // Vendor profile header card
                        SliverToBoxAdapter(
                          child: _VendorProfileCard(
                            vendor: vendorProfile,
                            displayName: displayName,
                            serviceCount: services.length,
                          ),
                        ),
                        // Services count header + filter actions
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(
                                horizontalPad, 16, horizontalPad, 8),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Expanded(
                                  child: Text(
                                    'Services Offered (${filteredServices.length})',
                                    style: GoogleFonts.inter(
                                      fontSize: isWide ? 18 : 16,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                ),
                                if (isWide && _activeFilterCount > 0)
                                  MouseRegion(
                                    cursor: SystemMouseCursors.click,
                                    child: GestureDetector(
                                      onTap: _clearAll,
                                      child: Text(
                                        'Reset Filters ($_activeFilterCount)',
                                        style: GoogleFonts.inter(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.textPrimary,
                                        ),
                                      ),
                                    ),
                                  ),
                                if (!isWide)
                                  GestureDetector(
                                    onTap: () => _openMobileFilters(
                                      context,
                                      vendorCategories: vendorCategories,
                                      vendorHierarchy: filteredSidebarHierarchy,
                                      initiallyExpandedRoots: sidebarExpandedRoots,
                                    ),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 12, vertical: 7),
                                      decoration: BoxDecoration(
                                        color: AppColors.primary,
                                        borderRadius: BorderRadius.circular(20),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(Icons.tune_rounded,
                                              color: Colors.white, size: 15),
                                          const SizedBox(width: 6),
                                          Text(
                                            _selectedCategories.isNotEmpty
                                                ? 'Filter (${_selectedCategories.length})'
                                                : 'Filter',
                                            style: GoogleFonts.inter(
                                              color: Colors.white,
                                              fontWeight: FontWeight.w600,
                                              fontSize: 12.5,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        // Back button (when Browse→ was used)
                        if (effectiveVcsCanGoBack)
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: EdgeInsets.fromLTRB(
                                  horizontalPad, 0, horizontalPad, 4),
                              child: GestureDetector(
                                onTap: _vcsGoBack,
                                behavior: HitTestBehavior.opaque,
                                child: MouseRegion(
                                  cursor: SystemMouseCursors.click,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.arrow_back_rounded,
                                          size: 16,
                                          color: AppColors.textSecondary),
                                      const SizedBox(width: 6),
                                      Text(
                                        'Back',
                                        style: GoogleFonts.inter(
                                            fontSize: 13,
                                            color: AppColors.textSecondary),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        // Chip row for category / subcategory / product selection
                        if (chipNames.isNotEmpty)
                          SliverToBoxAdapter(
                            child: _VcsChipRow(
                              chips: activeChipName == null
                                  ? chipNames
                                  : [
                                      activeChipName,
                                      ...chipNames.where((c) =>
                                          _normCat(c) != _normCat(activeChipName!)),
                                    ],
                              activeChip: activeChipName,
                              onSelect: (chip) {
                                if (isAtRoot) {
                                  setState(() {
                                    _selectedCategories.clear();
                                    if (chip != null) {
                                      _selectedCategories.add(chip);
                                    }
                                    _vcsActiveSubName = null;
                                  });
                                } else {
                                  _vcsSelectSub(chip);
                                }
                              },
                              horizontalPad: horizontalPad,
                            ),
                          ),
                        // Cards section
                        if (filteredServices.isNotEmpty)
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(
                                horizontalPad, 4, horizontalPad, bottomPad),
                            sliver: SliverToBoxAdapter(
                              child: hasContent
                                  ? _VcsCatalogCards(
                                      browsableEntries: browsableEntries,
                                      leafServices: leafServices,
                                      isWide: isWide,
                                      onBrowse: _vcsBrowse,
                                    )
                                  : const SizedBox.shrink(),
                            ),
                          )
                        else
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.all(40),
                              child: Center(
                                child: Column(
                                  children: [
                                    Icon(
                                      _activeFilterCount > 0
                                          ? Icons.search_off_rounded
                                          : Icons.home_repair_service_rounded,
                                      size: 48,
                                      color: AppColors.textHint,
                                    ),
                                    const SizedBox(height: 12),
                                    Text(
                                      _activeFilterCount > 0
                                          ? 'No services match your selected filters'
                                          : 'No services available',
                                      style: GoogleFonts.inter(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                    if (_activeFilterCount > 0) ...[
                                      const SizedBox(height: 6),
                                      Text(
                                        'Try clearing or adjusting your filter selection',
                                        style: GoogleFonts.inter(
                                            fontSize: 13,
                                            color: AppColors.textSecondary),
                                      ),
                                      const SizedBox(height: 18),
                                      FilledButton(
                                        onPressed: _clearAll,
                                        style: FilledButton.styleFrom(
                                          backgroundColor: AppColors.primary,
                                          minimumSize: const Size(0, 40),
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 22, vertical: 10),
                                          tapTargetSize:
                                              MaterialTapTargetSize.shrinkWrap,
                                          shape: RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.circular(10)),
                                        ),
                                        child: Text(
                                          'Clear Filters',
                                          style: GoogleFonts.inter(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
              if (hasCart) ...[
                Container(width: 1, color: AppColors.border),
                SizedBox(
                  width: kCartSidePanelWidth,
                  child: const CartSidePanel(),
                ),
              ],
            ],
          ),
        ),
      ],
    );

    return PopScope(
      canPop: !effectiveVcsCanGoBack,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _vcsGoBack();
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: isWide
            ? AppHeader(
                onLogoTap: () {
                  if (widget.showInstaHelp) {
                    Navigator.of(context).popUntil((r) => r.isFirst);
                  }
                  context.go('/');
                },
                onProfileTap: () => openProfile(context),
                searchScope: VendorDetailSearchScope(
                  vendorId: widget.vendorId,
                  vendorName: displayName,
                ),
              )
            : null,
        body: isWide ? pageBody : SafeArea(bottom: false, child: pageBody),
      ),
    );
  }

  void _openMobileFilters(
    BuildContext context, {
    required List<String> vendorCategories,
    required Map<String, VcsHierarchyNode> vendorHierarchy,
    Set<String>? initiallyExpandedRoots,
  }) {
    final Set<String> tempSelectedCategories =
        Set<String>.from(_selectedCategories);
    final parentMedia = MediaQuery.of(context);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) => Consumer(
        builder: (consumerCtx, sheetRef, _) {
          final hasCartBar = sheetRef.watch(cartItemCountProvider) > 0;
          final sheetMedia = MediaQuery.of(sheetCtx);
          final screenHeight = sheetMedia.size.height;
          final topInset =
              math.max(parentMedia.padding.top, sheetMedia.padding.top);
          final bottomInset = math.max(
            math.max(parentMedia.padding.bottom, parentMedia.viewPadding.bottom),
            math.max(sheetMedia.padding.bottom, sheetMedia.viewPadding.bottom),
          );
          final cartBarClearance = hasCartBar ? 66.0 : 0.0;
          final maxSheetHeight = math.min(
            screenHeight * 0.78,
            screenHeight - topInset - 24.0,
          );

          return StatefulBuilder(
            builder: (ctx, setModal) => SizedBox(
              height: maxSheetHeight,
              child: Column(
                children: [
                  Expanded(
                    child: _VendorDetailFilterSidebar(
                      vendorCategories: vendorCategories,
                      vendorHierarchy: vendorHierarchy,
                      selectedCategories: tempSelectedCategories,
                      onToggleCategory: (c) {
                        setModal(() {
                          if (tempSelectedCategories.contains(c)) {
                            tempSelectedCategories.remove(c);
                          } else {
                            tempSelectedCategories.add(c);
                            final rootNode = vendorHierarchy[c];
                            if (rootNode != null) {
                              for (final sub in rootNode.children.keys) {
                                tempSelectedCategories.remove(sub);
                              }
                            } else {
                              for (final entry in vendorHierarchy.entries) {
                                if (entry.value.children.containsKey(c)) {
                                  tempSelectedCategories.remove(entry.key);
                                  break;
                                }
                              }
                            }
                          }
                        });
                      },
                      onClearAll: () {
                        setModal(() {
                          tempSelectedCategories.clear();
                        });
                        _clearAll();
                      },
                      isModal: true,
                      showInstaHelp: widget.showInstaHelp,
                      initialInstaHelpTab: _selectedInstaHelpTab ?? widget.initialInstaHelpTab,
                      onInstaHelpModeTap: (tab) {
                        Navigator.of(sheetCtx).pop();
                        setState(() => _selectedInstaHelpTab = tab);
                      },
                      initiallyExpandedRoots: initiallyExpandedRoots,
                    ),
                  ),
                  Container(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      12,
                      16,
                      16 + bottomInset + cartBarClearance,
                    ),
                    decoration: const BoxDecoration(
                      color: AppColors.surface,
                      border: Border(top: BorderSide(color: AppColors.border)),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () {
                              setModal(() {
                                tempSelectedCategories.clear();
                              });
                              _clearAll();
                            },
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.textPrimary,
                              side: const BorderSide(color: AppColors.border),
                              padding: const EdgeInsets.symmetric(vertical: 13),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: Text(
                              'Clear All',
                              style: GoogleFonts.inter(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: FilledButton(
                            onPressed: () {
                              setState(() {
                                _selectedCategories
                                  ..clear()
                                  ..addAll(tempSelectedCategories);
                              });
                              Navigator.of(sheetCtx).pop();
                            },
                            style: FilledButton.styleFrom(
                              backgroundColor: AppColors.primary,
                              padding: const EdgeInsets.symmetric(vertical: 13),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: Text(
                              'Apply',
                              style: GoogleFonts.inter(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

// ── Sub-header with Back Navigation & Breadcrumbs ─────────────────────────────

class _VendorDetailSubHeader extends StatelessWidget {
  const _VendorDetailSubHeader({
    this.rootLabel = 'Vendor Catalog',
    this.categoryName,
    required this.vendorName,
    this.subPathSegments = const [],
    required this.serviceCount,
    required this.onBack,
    required this.onHomeTap,
    required this.onCategoryTap,
    this.onVendorTap,
    this.onSubPathTap,
  });

  final String rootLabel;
  final String? categoryName;
  final String vendorName;
  final List<String> subPathSegments;
  final int serviceCount;
  final VoidCallback onBack;
  final VoidCallback onHomeTap;
  final VoidCallback onCategoryTap;
  final VoidCallback? onVendorTap;
  final ValueChanged<int>? onSubPathTap;

  @override
  Widget build(BuildContext context) {
    final hasSubPath = subPathSegments.isNotEmpty;
    return Container(
      color: AppColors.surface,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: onBack,
              child: const Padding(
                padding: EdgeInsets.all(4),
                child: Icon(
                  Icons.arrow_back_rounded,
                  color: AppColors.textPrimary,
                  size: 20,
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: GestureDetector(
                          onTap: onHomeTap,
                          child: Text(
                            rootLabel,
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ),
                      ),
                      if (categoryName != null && categoryName!.isNotEmpty) ...[
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 6),
                          child: Icon(
                            Icons.chevron_right_rounded,
                            size: 14,
                            color: AppColors.textHint,
                          ),
                        ),
                        MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            onTap: onCategoryTap,
                            child: Text(
                              categoryName!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      ],
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 6),
                        child: Icon(
                          Icons.chevron_right_rounded,
                          size: 14,
                          color: AppColors.textHint,
                        ),
                      ),
                      MouseRegion(
                        cursor: onVendorTap != null
                            ? SystemMouseCursors.click
                            : SystemMouseCursors.basic,
                        child: GestureDetector(
                          onTap: onVendorTap,
                          child: Text(
                            vendorName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: hasSubPath ? 12 : 14,
                              fontWeight: hasSubPath
                                  ? FontWeight.w500
                                  : FontWeight.w600,
                              color: hasSubPath
                                  ? AppColors.textSecondary
                                  : AppColors.textPrimary,
                            ),
                          ),
                        ),
                      ),
                      for (int i = 0; i < subPathSegments.length; i++) ...[
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 6),
                          child: Icon(
                            Icons.chevron_right_rounded,
                            size: 14,
                            color: AppColors.textHint,
                          ),
                        ),
                        MouseRegion(
                          cursor: i < subPathSegments.length - 1
                              ? SystemMouseCursors.click
                              : SystemMouseCursors.basic,
                          child: GestureDetector(
                            onTap: i < subPathSegments.length - 1 &&
                                    onSubPathTap != null
                                ? () => onSubPathTap!(i)
                                : null,
                            child: Text(
                              subPathSegments[i],
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                fontSize:
                                    i == subPathSegments.length - 1 ? 14 : 12,
                                fontWeight: i == subPathSegments.length - 1
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                color: i == subPathSegments.length - 1
                                    ? AppColors.textPrimary
                                    : AppColors.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (serviceCount > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      '$serviceCount service${serviceCount == 1 ? '' : 's'} offered',
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Left Filter Sidebar for Vendor Detail Page ────────────────────────────────

class _VendorDetailFilterSidebar extends StatelessWidget {
  const _VendorDetailFilterSidebar({
    required this.vendorCategories,
    required this.vendorHierarchy,
    required this.selectedCategories,
    required this.onToggleCategory,
    required this.onClearAll,
    this.isModal = false,
    this.showInstaHelp = false,
    this.onInstaHelpModeTap,
    this.initialInstaHelpTab = 0,
    this.initiallyExpandedRoots,
  });

  final List<String> vendorCategories;
  final Map<String, VcsHierarchyNode> vendorHierarchy;
  final Set<String> selectedCategories;
  final void Function(String) onToggleCategory;
  final VoidCallback onClearAll;
  final bool isModal;
  final bool showInstaHelp;
  final void Function(int)? onInstaHelpModeTap;
  final int initialInstaHelpTab;
  final Set<String>? initiallyExpandedRoots;

  @override
  Widget build(BuildContext context) {
    final listView = ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (isModal)
          Center(
            child: Container(
              width: 36,
              height: 4,
              margin: const EdgeInsets.only(bottom: 16),
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        if (!showInstaHelp) ...[
          Row(
            children: [
              Text(
                'Filter',
                style: GoogleFonts.inter(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
              const Spacer(),
              if (!isModal)
                MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: onClearAll,
                    child: Text(
                      'Clear All',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          const Divider(color: AppColors.border, height: 1),
          const SizedBox(height: 14),
          const _SectionTitle('Services'),
          const SizedBox(height: 10),
          if (vendorHierarchy.isNotEmpty)
            HierarchicalFilterPanel(
              roots: vendorHierarchy,
              selectedNames: selectedCategories,
              onToggle: onToggleCategory,
              showCounts: false,
              initiallyExpandedRoots: initiallyExpandedRoots,
            )
          else
            ...vendorCategories.map((c) => _CheckboxOption(
                  label: c,
                  checked: selectedCategories.contains(c),
                  onTap: () => onToggleCategory(c),
                )),
        ],
        if (showInstaHelp && onInstaHelpModeTap != null) ...[
          Row(
            children: [
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: AppColors.primary,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Icon(Icons.flash_on_rounded,
                    color: AppColors.gold, size: 14),
              ),
              const SizedBox(width: 8),
              const _SectionTitle('InstaHelp'),
            ],
          ),
          const SizedBox(height: 10),
          _InstaHelpModeRow(
            tabIndex: 0,
            label: 'Scheduled',
            icon: Icons.calendar_today_rounded,
            highlighted: initialInstaHelpTab == 0,
            onTap: () => onInstaHelpModeTap!(0),
          ),
          const SizedBox(height: 8),
          _InstaHelpModeRow(
            tabIndex: 1,
            label: 'Instant',
            icon: Icons.flash_on_rounded,
            highlighted: initialInstaHelpTab == 1,
            onTap: () => onInstaHelpModeTap!(1),
          ),
          const SizedBox(height: 8),
          _InstaHelpModeRow(
            tabIndex: 2,
            label: 'Car Wash',
            icon: Icons.local_car_wash_rounded,
            highlighted: initialInstaHelpTab == 2,
            onTap: () => onInstaHelpModeTap!(2),
          ),
        ],
      ],
    );

    if (isModal) return listView;

    return Container(
      width: 260,
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(right: BorderSide(color: AppColors.border)),
      ),
      child: listView,
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(
        text,
        style: GoogleFonts.inter(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: AppColors.textPrimary,
        ),
      );
}

class _CheckboxOption extends StatelessWidget {
  const _CheckboxOption({
    required this.label,
    required this.checked,
    required this.onTap,
  });
  final String label;
  final bool checked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(
            children: [
              SizedBox(
                width: 18,
                height: 18,
                child: Checkbox(
                  value: checked,
                  onChanged: (_) => onTap(),
                  activeColor: AppColors.primary,
                  side: const BorderSide(color: AppColors.border, width: 1.5),
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(3)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    color: checked
                        ? AppColors.textPrimary
                        : AppColors.textSecondary,
                    fontWeight: checked ? FontWeight.w500 : FontWeight.w400,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Vendor profile card ───────────────────────────────────────────────────────

class _VendorProfileCard extends StatelessWidget {
  const _VendorProfileCard({
    required this.vendor,
    required this.displayName,
    required this.serviceCount,
  });

  final VcsVendorModel? vendor;
  final String displayName;
  final int serviceCount;

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.sizeOf(context).width >= 768;
    return Container(
      margin: isWide
          ? const EdgeInsets.all(20)
          : const EdgeInsets.fromLTRB(16, 14, 16, 14),
      padding: isWide ? const EdgeInsets.all(20) : const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
        boxShadow: const [
          BoxShadow(
              color: Color(0x08000000), blurRadius: 8, offset: Offset(0, 2))
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _Avatar(
            imageUrl: vendor?.profileImageUrl,
            radius: isWide ? 42 : 30,
          ),
          SizedBox(width: isWide ? 20 : 14),
          Expanded(
            child: _ProfileDetails(
              vendor: vendor,
              displayName: displayName,
              serviceCount: serviceCount,
            ),
          ),
        ],
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar({this.imageUrl, this.radius = 42});
  final String? imageUrl;
  final double radius;

  @override
  Widget build(BuildContext context) {
    if (imageUrl != null) {
      return CircleAvatar(
        radius: radius,
        backgroundColor: AppColors.surfaceVariant,
        backgroundImage: NetworkImage(imageUrl!),
      );
    }
    return CircleAvatar(
      radius: radius,
      backgroundColor: AppColors.surfaceVariant,
      child: Icon(
        Icons.storefront_rounded,
        size: radius * 0.8,
        color: AppColors.textHint,
      ),
    );
  }
}

class _ProfileDetails extends StatelessWidget {
  const _ProfileDetails({
    required this.vendor,
    required this.displayName,
    required this.serviceCount,
  });

  final VcsVendorModel? vendor;
  final String displayName;
  final int serviceCount;

  @override
  Widget build(BuildContext context) {
    const align = CrossAxisAlignment.start;
    const textAlign = TextAlign.start;

    return Column(
      crossAxisAlignment: align,
      children: [
        Text(
          displayName,
          textAlign: textAlign,
          style: GoogleFonts.inter(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 6,
          children: [
            if (vendor?.isOnline == true)
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFFDCFCE7),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: Color(0xFF16A34A),
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      'Online',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: const Color(0xFF16A34A),
                      ),
                    ),
                  ],
                ),
              ),
            if (vendor?.rating != null)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.star_rounded,
                      size: 16, color: AppColors.gold),
                  const SizedBox(width: 4),
                  Text(
                    vendor!.rating!.toStringAsFixed(1),
                    style: GoogleFonts.inter(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  if (vendor!.totalReviews > 0)
                    Text(
                      ' (${vendor!.totalReviews} review${vendor!.totalReviews == 1 ? '' : 's'})',
                      style: GoogleFonts.inter(
                          fontSize: 13, color: AppColors.textSecondary),
                    ),
                ],
              ),
            _StatChip(
              icon: Icons.design_services_rounded,
              label: '$serviceCount service${serviceCount == 1 ? '' : 's'}',
            ),
            if (vendor?.city != null)
              _StatChip(
                icon: Icons.location_on_rounded,
                label: vendor!.city!,
              ),
          ],
        ),
      ],
    );
  }
}

class _StatChip extends StatelessWidget {
  const _StatChip({required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: AppColors.textSecondary),
          const SizedBox(width: 4),
          Text(
            label,
            style: GoogleFonts.inter(
                fontSize: 12, color: AppColors.textSecondary),
          ),
        ],
      );
}

// ── Service card ──────────────────────────────────────────────────────────────

class _ServiceCard extends ConsumerStatefulWidget {
  const _ServiceCard({required this.service});
  final VendorCustomServiceModel service;

  @override
  ConsumerState<_ServiceCard> createState() => _ServiceCardState();
}

class _ServiceCardState extends ConsumerState<_ServiceCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.service;
    final attrs =
        ref.watch(serviceAttributesProvider(s.id)).valueOrNull ?? const [];
    final attrEntries = attrs.where((a) => a.options.isNotEmpty).toList();
    final cheapestOpt = attrEntries.isNotEmpty
        ? attrEntries
            .map((a) => a.options.first)
            .reduce((a, b) => a.finalPrice <= b.finalPrice ? a : b)
        : null;

    final double displayPrice =
        cheapestOpt != null ? cheapestOpt.finalPrice : s.activePrice;
    final double? originalPrice = cheapestOpt != null
        ? (cheapestOpt.hasDiscount &&
                cheapestOpt.priceAdjustment > cheapestOpt.finalPrice
            ? cheapestOpt.priceAdjustment
            : null)
        : (s.basePrice != null && s.basePrice! > s.activePrice
            ? s.basePrice
            : null);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: () => VendorCustomServiceSheet.show(context, s),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color:
                  _hovered ? AppColors.gold.withAlpha(140) : AppColors.border,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withAlpha(_hovered ? 15 : 5),
                blurRadius: _hovered ? 12 : 4,
                offset: Offset(0, _hovered ? 4 : 1),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: s.imageUrl != null
                      ? Image.network(
                          s.imageUrl!,
                          fit: BoxFit.cover,
                          loadingBuilder: (_, child, p) => p == null
                              ? child
                              : const ColoredBox(color: Color(0xFFF1ECE1)),
                          errorBuilder: (_, _, _) =>
                              const _ServicePlaceholder(),
                        )
                      : const _ServicePlaceholder(),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.serviceName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      if (s.categoryName != null &&
                          s.categoryName!.trim().isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          s.categoryName!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                      const SizedBox(height: 4),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Text(
                            '₹${displayPrice.toInt()}',
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                              height: 1.2,
                            ),
                          ),
                          if (originalPrice != null) ...[
                            const SizedBox(width: 5),
                            Text(
                              '₹${originalPrice.toInt()}',
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                color: AppColors.textHint,
                                decoration: TextDecoration.lineThrough,
                                decorationColor: AppColors.textHint,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ServicePlaceholder extends StatelessWidget {
  const _ServicePlaceholder();

  @override
  Widget build(BuildContext context) => Container(
        color: AppColors.surfaceVariant,
        alignment: Alignment.center,
        child: const Icon(Icons.home_repair_service_rounded,
            size: 32, color: AppColors.textHint),
      );
}

// ── Catalog-style chip row ────────────────────────────────────────────────────

class _VcsChipRow extends StatelessWidget {
  const _VcsChipRow({
    required this.chips,
    required this.activeChip,
    required this.onSelect,
    this.horizontalPad = 20,
  });
  final List<String> chips;
  final String? activeChip;
  final ValueChanged<String?> onSelect;
  final double horizontalPad;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.fromLTRB(horizontalPad, 0, horizontalPad, 16),
      child: Row(
        children: [
          _VcsChip(
            label: 'All',
            isActive: activeChip == null,
            onTap: () => onSelect(null),
          ),
          for (final chip in chips) ...[
            const SizedBox(width: 10),
            _VcsChip(
              label: chip,
              isActive: activeChip == chip,
              onTap: () => onSelect(chip),
            ),
          ],
        ],
      ),
    );
  }
}

class _VcsChip extends StatelessWidget {
  const _VcsChip(
      {required this.label, required this.isActive, required this.onTap});
  final String label;
  final bool isActive;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
          decoration: BoxDecoration(
            color: isActive ? AppColors.textPrimary : AppColors.surface,
            borderRadius: BorderRadius.circular(100),
            border: Border.all(
              color: isActive ? AppColors.textPrimary : AppColors.border,
            ),
          ),
          child: Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: isActive ? Colors.white : AppColors.textPrimary,
              height: 1.1,
            ),
          ),
        ),
      ),
    );
  }
}

// ── Catalog-style card area ───────────────────────────────────────────────────

class _VcsCatalogCards extends StatelessWidget {
  const _VcsCatalogCards({
    required this.browsableEntries,
    required this.leafServices,
    required this.isWide,
    required this.onBrowse,
  });
  final List<MapEntry<String, _VendorSvcNode>> browsableEntries;
  final List<VendorCustomServiceModel> leafServices;
  final bool isWide;
  final ValueChanged<String> onBrowse;

  @override
  Widget build(BuildContext context) {
    if (isWide) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (int i = 0; i < browsableEntries.length; i++)
            Padding(
              padding: EdgeInsets.only(
                  bottom: i < browsableEntries.length - 1 ||
                          leafServices.isNotEmpty
                      ? 14
                      : 0),
              child: _VcsSubcategoryCard(
                name: browsableEntries[i].key,
                node: browsableEntries[i].value,
                onBrowse: () => onBrowse(browsableEntries[i].key),
              ),
            ),
          if (leafServices.isNotEmpty && browsableEntries.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Services',
              style: GoogleFonts.inter(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary),
            ),
            const SizedBox(height: 12),
          ],
          for (int i = 0; i < leafServices.length; i++)
            Padding(
              padding:
                  EdgeInsets.only(bottom: i < leafServices.length - 1 ? 14 : 0),
              child:
                  _VcsServiceListCard(service: leafServices[i], isWide: true),
            ),
        ],
      );
    }

    // Mobile: 3-col grid for subcats + full-width cards for services
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (browsableEntries.isNotEmpty)
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 0.65,
            ),
            itemCount: browsableEntries.length,
            itemBuilder: (_, i) => _VcsMobileCategoryGridItem(
              name: browsableEntries[i].key,
              node: browsableEntries[i].value,
              onTap: () => onBrowse(browsableEntries[i].key),
            ),
          ),
        if (leafServices.isNotEmpty) ...[
          if (browsableEntries.isNotEmpty) ...[
            const SizedBox(height: 24),
            Text(
              'Services',
              style: GoogleFonts.inter(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary),
            ),
            const SizedBox(height: 12),
          ],
          ...List.generate(
            leafServices.length,
            (i) => Padding(
              padding: EdgeInsets.only(
                  bottom: i < leafServices.length - 1 ? 14 : 0),
              child: _VcsServiceListCard(
                  service: leafServices[i], isWide: false),
            ),
          ),
        ],
      ],
    );
  }
}

// ── Subcategory Browse→ card (desktop) ────────────────────────────────────────

class _VcsSubcategoryCard extends StatelessWidget {
  const _VcsSubcategoryCard({
    required this.name,
    required this.node,
    required this.onBrowse,
  });
  final String name;
  final _VendorSvcNode node;
  final VoidCallback onBrowse;

  @override
  Widget build(BuildContext context) {
    final imgUrl = node.representativeImageUrl;
    return Container(
      height: 220,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
        boxShadow: const [
          BoxShadow(
              color: Color(0x0A000000), blurRadius: 12, offset: Offset(0, 4)),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Image panel
          Container(
            width: 280,
            color: const Color(0xFFF3EDE0),
            child: imgUrl != null
                ? Image.network(imgUrl,
                    fit: BoxFit.cover,
                    errorBuilder: (ctx, err, trace) => const _VcsSvcPlaceholder())
                : const _VcsSvcPlaceholder(),
          ),
          // Content panel
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    style: GoogleFonts.inter(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                      height: 1.2,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${node.totalCount} ${node.totalCount == 1 ? 'service' : 'services'}',
                    style: GoogleFonts.inter(
                        fontSize: 13, color: AppColors.textSecondary),
                  ),
                  const Spacer(),
                  Align(
                    alignment: Alignment.centerRight,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: GestureDetector(
                        onTap: onBrowse,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 9),
                          decoration: BoxDecoration(
                            color: AppColors.textPrimary,
                            borderRadius: BorderRadius.circular(100),
                          ),
                          child: Text(
                            'Browse →',
                            style: GoogleFonts.inter(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Colors.white),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Subcategory 3-col grid item (mobile) ──────────────────────────────────────

class _VcsMobileCategoryGridItem extends StatelessWidget {
  const _VcsMobileCategoryGridItem({
    required this.name,
    required this.node,
    required this.onTap,
  });
  final String name;
  final _VendorSvcNode node;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final imgUrl = node.representativeImageUrl;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.border),
          boxShadow: [
            BoxShadow(
                color: Colors.black.withAlpha(8),
                blurRadius: 8,
                offset: const Offset(0, 2)),
          ],
        ),
        padding: const EdgeInsets.all(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: AspectRatio(
                  aspectRatio: 1.0,
                  child: Container(
                    color: const Color(0xFFF3EDE0),
                    child: imgUrl != null
                        ? Image.network(imgUrl,
                            fit: BoxFit.cover,
                            errorBuilder: (ctx, err, trace) =>
                                const _VcsSvcPlaceholder())
                        : const _VcsSvcPlaceholder(),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 7),
            Text(
              name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
                height: 1.3,
              ),
            ),
            if (node.totalCount > 0) ...[
              const SizedBox(height: 2),
              Text(
                '${node.totalCount} ${node.totalCount == 1 ? 'service' : 'services'}',
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                    fontSize: 10, color: AppColors.textSecondary),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ── Leaf service list card (desktop + mobile) ─────────────────────────────────

class _VcsServiceListCard extends ConsumerWidget {
  const _VcsServiceListCard(
      {required this.service, required this.isWide});
  final VendorCustomServiceModel service;
  final bool isWide;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = service;
    final attrs =
        ref.watch(serviceAttributesProvider(s.id)).valueOrNull ?? const [];
    final attrEntries =
        attrs.where((a) => a.options.isNotEmpty).toList();
    final cheapestOpt = attrEntries.isNotEmpty
        ? attrEntries
            .map((a) => a.options.first)
            .reduce((a, b) => a.finalPrice <= b.finalPrice ? a : b)
        : null;

    final double displayPrice =
        cheapestOpt != null ? cheapestOpt.finalPrice : s.activePrice;
    final double? originalPrice = cheapestOpt != null
        ? (cheapestOpt.hasDiscount &&
                cheapestOpt.priceAdjustment > cheapestOpt.finalPrice
            ? cheapestOpt.priceAdjustment
            : null)
        : (s.basePrice != null && s.basePrice! > s.activePrice
            ? s.basePrice
            : null);
    final hasVariants = cheapestOpt != null;

    final cart = ref.watch(cartProvider);
    final cartItem =
        cart.where((i) => i.customServiceId == s.id).firstOrNull;
    final inCart = cartItem != null;
    final qty = cartItem?.quantity ?? 0;
    final hasDiscount = originalPrice != null;
    final isUnavailable = s.availabilityStatus == 'temporarily_unavailable';

    // VCS loyalty: vendor-configured only. Global (admin) loyalty applies to
    // DODO catalog services, not VCS. So we do NOT fall back to global rate.
    final loyaltyPts = s.loyaltyPoints;

    void openSheet() => VendorCustomServiceSheet.show(context, s);

    if (!isWide) {
      return Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.border),
          boxShadow: const [
            BoxShadow(
                color: Color(0x0A000000),
                blurRadius: 12,
                offset: Offset(0, 4)),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  width: 100,
                  height: 100,
                  color: const Color(0xFFF3EDE0),
                  child: s.imageUrl != null
                      ? Image.network(s.imageUrl!,
                          fit: BoxFit.cover,
                          errorBuilder: (ctx, err, trace) =>
                              const _VcsSvcPlaceholder())
                      : const _VcsSvcPlaceholder(),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (loyaltyPts > 0) ...[
                      LoyaltyEarnBadge(points: loyaltyPts),
                      const SizedBox(height: 4),
                    ],
                    Text(
                      s.serviceName,
                      style: GoogleFonts.inter(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                          height: 1.25),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 5,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          hasVariants
                              ? 'Starts at ₹${displayPrice.toInt()}'
                              : '₹${displayPrice.toInt()}',
                          style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary),
                        ),
                        if (hasDiscount)
                          Text(
                            '₹${originalPrice.toInt()}',
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              color: AppColors.textHint,
                              decoration: TextDecoration.lineThrough,
                              decorationColor: AppColors.textHint,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: GestureDetector(
                            onTap: openSheet,
                            child: Container(
                              padding:
                                  const EdgeInsets.symmetric(vertical: 8),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(100),
                                border: Border.all(color: AppColors.border),
                              ),
                              child: Center(
                                child: Text(
                                  'View Details',
                                  style: GoogleFonts.inter(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.textPrimary),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: inCart
                              ? Container(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 8),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF1A1714),
                                    borderRadius: BorderRadius.circular(100),
                                  ),
                                  child: Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.center,
                                    children: [
                                      GestureDetector(
                                        onTap: () => ref
                                            .read(cartProvider.notifier)
                                            .updateQuantity(
                                                cartItem.bookingId, qty - 1),
                                        child: const Padding(
                                          padding: EdgeInsets.symmetric(
                                              horizontal: 10),
                                          child: Text('-',
                                              style: TextStyle(
                                                  fontSize: 16,
                                                  fontWeight: FontWeight.w700,
                                                  color: Colors.white)),
                                        ),
                                      ),
                                      Text('$qty',
                                          style: GoogleFonts.inter(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600,
                                              color: Colors.white)),
                                      GestureDetector(
                                        onTap: () => ref
                                            .read(cartProvider.notifier)
                                            .updateQuantity(
                                                cartItem.bookingId, qty + 1),
                                        child: const Padding(
                                          padding: EdgeInsets.symmetric(
                                              horizontal: 10),
                                          child: Text('+',
                                              style: TextStyle(
                                                  fontSize: 16,
                                                  fontWeight: FontWeight.w700,
                                                  color: Colors.white)),
                                        ),
                                      ),
                                    ],
                                  ),
                                )
                              : GestureDetector(
                                  onTap: (hasVariants || isUnavailable)
                                      ? openSheet
                                      : () {
                                          final result = ref
                                              .read(cartProvider.notifier)
                                              .addCustomServiceToCart(
                                                s,
                                                unitPrice: displayPrice,
                                                quantity: 1,
                                              );
                                          if (result ==
                                              CartAddResult.newCartStarted) {
                                            ScaffoldMessenger.of(context)
                                                .showSnackBar(const SnackBar(
                                              content: Text(
                                                  'New cart started — previous cart saved'),
                                              duration:
                                                  Duration(seconds: 3),
                                            ));
                                          }
                                        },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 8),
                                    decoration: BoxDecoration(
                                      color: isUnavailable
                                          ? const Color(0xFFFFF8E1)
                                          : const Color(0xFF1A1714),
                                      borderRadius:
                                          BorderRadius.circular(100),
                                      border: isUnavailable
                                          ? Border.all(color: const Color(0xFFFFE082))
                                          : null,
                                    ),
                                    child: Center(
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                              isUnavailable
                                                  ? Icons.pause_circle_outline_rounded
                                                  : Icons.shopping_cart_outlined,
                                              size: 12,
                                              color: isUnavailable
                                                  ? const Color(0xFFF59E0B)
                                                  : Colors.white),
                                          const SizedBox(width: 4),
                                          Text(
                                            isUnavailable
                                                ? 'Unavailable'
                                                : 'Add to Cart',
                                            style: GoogleFonts.inter(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w600,
                                                color: isUnavailable
                                                    ? const Color(0xFFB45309)
                                                    : Colors.white),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      height: 220,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
        boxShadow: const [
          BoxShadow(
              color: Color(0x0A000000), blurRadius: 12, offset: Offset(0, 4)),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            width: 280,
            color: const Color(0xFFF3EDE0),
            child: s.imageUrl != null
                ? Image.network(s.imageUrl!,
                    fit: BoxFit.cover,
                    errorBuilder: (ctx, err, trace) => const _VcsSvcPlaceholder())
                : const _VcsSvcPlaceholder(),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (loyaltyPts > 0) ...[
                    LoyaltyEarnBadge(points: loyaltyPts),
                    const SizedBox(height: 6),
                  ],
                  Text(
                    s.serviceName,
                    style: GoogleFonts.inter(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                        height: 1.2),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 5,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        hasVariants
                            ? 'Starts at ₹${displayPrice.toInt()}'
                            : '₹${displayPrice.toInt()}',
                        style: GoogleFonts.inter(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary),
                      ),
                      if (hasDiscount)
                        Text(
                          '₹${originalPrice.toInt()}',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            color: AppColors.textHint,
                            decoration: TextDecoration.lineThrough,
                            decorationColor: AppColors.textHint,
                          ),
                        ),
                    ],
                  ),
                  const Spacer(),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: GestureDetector(
                          onTap: openSheet,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 9),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(100),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: Text(
                              'View Details',
                              style: GoogleFonts.inter(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textPrimary),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (inCart) ...[
                        MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            onTap: () => ref
                                .read(cartProvider.notifier)
                                .updateQuantity(cartItem.bookingId, qty - 1),
                            child: Container(
                              width: 30,
                              height: 30,
                              decoration: BoxDecoration(
                                border: Border.all(
                                    color: const Color(0xFFE8E8E8)),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: const Icon(Icons.remove_rounded,
                                  size: 14,
                                  color: Color(0xFF1A1714)),
                            ),
                          ),
                        ),
                        Padding(
                          padding:
                              const EdgeInsets.symmetric(horizontal: 10),
                          child: Text(
                            '$qty',
                            style: GoogleFonts.inter(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: const Color(0xFF1A1714)),
                          ),
                        ),
                        MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            onTap: () => ref
                                .read(cartProvider.notifier)
                                .updateQuantity(cartItem.bookingId, qty + 1),
                            child: Container(
                              width: 30,
                              height: 30,
                              decoration: BoxDecoration(
                                border: Border.all(
                                    color: const Color(0xFFE8E8E8)),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: const Icon(Icons.add_rounded,
                                  size: 14,
                                  color: Color(0xFF1A1714)),
                            ),
                          ),
                        ),
                      ] else
                        MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            onTap: (hasVariants || isUnavailable)
                                ? openSheet
                                : () {
                                    final result = ref
                                        .read(cartProvider.notifier)
                                        .addCustomServiceToCart(
                                          s,
                                          unitPrice: displayPrice,
                                          quantity: 1,
                                        );
                                    if (result ==
                                        CartAddResult.newCartStarted) {
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(const SnackBar(
                                        content: Text(
                                            'New cart started — previous cart saved'),
                                        duration: Duration(seconds: 3),
                                      ));
                                    }
                                  },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 9),
                              decoration: BoxDecoration(
                                color: isUnavailable
                                    ? const Color(0xFFFFF8E1)
                                    : const Color(0xFF1A1714),
                                borderRadius: BorderRadius.circular(100),
                                border: isUnavailable
                                    ? Border.all(color: const Color(0xFFFFE082))
                                    : null,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                      isUnavailable
                                          ? Icons.pause_circle_outline_rounded
                                          : Icons.shopping_cart_outlined,
                                      size: 13,
                                      color: isUnavailable
                                          ? const Color(0xFFF59E0B)
                                          : Colors.white),
                                  const SizedBox(width: 5),
                                  Text(
                                    isUnavailable
                                        ? 'Unavailable'
                                        : 'Add to Cart',
                                    style: GoogleFonts.inter(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: isUnavailable
                                            ? const Color(0xFFB45309)
                                            : Colors.white),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _VcsSvcPlaceholder extends StatelessWidget {
  const _VcsSvcPlaceholder();
  @override
  Widget build(BuildContext context) => const ColoredBox(
        color: Color(0xFFF1ECE1),
        child: Center(
          child: Icon(Icons.home_repair_service_rounded,
              size: 32, color: Color(0xFF9CA3AF)),
        ),
      );
}

// ── InstaHelp mode row ────────────────────────────────────────────────────────

class _InstaHelpModeRow extends StatelessWidget {
  final int tabIndex;
  final String label;
  final IconData icon;
  final bool highlighted;
  final VoidCallback onTap;

  const _InstaHelpModeRow({
    required this.tabIndex,
    required this.label,
    required this.icon,
    required this.highlighted,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: highlighted
              ? AppColors.primary.withAlpha(12)
              : AppColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: highlighted ? AppColors.primary : AppColors.border,
            width: highlighted ? 1.5 : 1.0,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: highlighted
                    ? AppColors.primary.withAlpha(20)
                    : AppColors.surfaceVariant,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon,
                  size: 18,
                  color: highlighted
                      ? AppColors.primary
                      : AppColors.textSecondary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: GoogleFonts.inter(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: highlighted
                      ? AppColors.primary
                      : AppColors.textPrimary,
                ),
              ),
            ),
            const Icon(Icons.arrow_forward_ios_rounded,
                size: 14, color: AppColors.textHint),
          ],
        ),
      ),
    );
  }
}


