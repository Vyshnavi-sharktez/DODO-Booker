import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/routes/route_names.dart';
import '../../../../core/utils/profile_completeness.dart';
import '../../../../core/widgets/empty_state_view.dart';
import '../../../../core/widgets/error_view.dart';

import '../../../../core/widgets/confirmation_dialog.dart';
import '../../../auth/presentation/providers/auth_controller.dart';
import '../../../customer_questions/domain/models/customer_question_model.dart';
import '../../../customer_questions/presentation/providers/customer_questions_provider.dart';
import '../../domain/models/assigned_service.dart';
import '../../domain/models/catalog_service.dart';
import '../../domain/models/vendor_service_request_model.dart';
import '../../../profile/presentation/providers/profile_provider.dart';
import '../../../subscription/presentation/providers/subscription_provider.dart';
import '../../../serving_areas/presentation/providers/serving_areas_provider.dart';
import '../providers/services_provider.dart';
import '../widgets/service_card.dart';
import '../widgets/vendor_availability_dialog.dart';
import '../widgets/vendor_search_bar.dart';
import '../widgets/service_content_widgets.dart';
import '../../data/datasources/services_remote_datasource.dart';
import '../widgets/vendor_category_picker.dart';
import '../widgets/vendor_hierarchy_tree.dart';
import '../widgets/vendor_service_config_dialog.dart';
import '../../domain/models/catalog_node.dart';
import '../../domain/models/vendor_category_model.dart';
import 'vendor_service_detail_dialog.dart';
import 'dodo_services_sheet.dart';

// ── Category palette — assigned by root-category sort index ───────────────────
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

IconData _iconForCategory(String name) {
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

// ── Catalog tree helpers ──────────────────────────────────────────────────────

/// Returns the full ancestor path of [parentName] in the catalog tree,
/// from root to [parentName] inclusive.  Empty list if parentName is null.
List<String> _ancestorPath(String? parentName, Map<String, String?> parentOf) {
  if (parentName == null) return const [];
  final path = <String>[];
  String? current = parentName;
  for (int i = 0; i < 20 && current != null; i++) {
    path.insert(0, current);
    current = parentOf[current];
  }
  return path;
}

/// Tree node for My Services (vendor-assigned services).
class _MyNode {
  _MyNode(this.name);
  final String name;
  final Map<String, _MyNode> children = {};
  final List<AssignedService> leafServices = [];
  int get totalCount =>
      leafServices.length +
      children.values.fold(0, (s, n) => s + n.totalCount);
  List<AssignedService> get allServices => [
        ...leafServices,
        for (final c in children.values) ...c.allServices,
      ];
}

_MyNode _buildMyServicesTree(
    List<AssignedService> services, Map<String, String?> parentOf) {
  final root = _MyNode('__root__');
  for (final svc in services) {
    final path = _ancestorPath(svc.catalog.parentName, parentOf);
    var node = root;
    for (final segment in path) {
      node = node.children.putIfAbsent(segment, () => _MyNode(segment));
    }
    node.leafServices.add(svc);
  }
  return root;
}

/// Tree node for the full catalog (All Services).
class _CatalogNode {
  _CatalogNode(this.name);
  final String name;
  final Map<String, _CatalogNode> children = {};
  final List<CatalogService> leafServices = [];
  int get totalCount =>
      leafServices.length +
      children.values.fold(0, (s, n) => s + n.totalCount);
  List<CatalogService> get allLeafServices => [
        ...leafServices,
        for (final c in children.values) ...c.allLeafServices,
      ];
}

_CatalogNode _buildCatalogTree(
    List<CatalogService> catalog, Map<String, String?> parentOf) {
  final root = _CatalogNode('__root__');
  for (final svc in catalog) {
    if (!svc.isBookable) continue;
    final path = _ancestorPath(svc.parentName, parentOf);
    var node = root;
    for (final segment in path) {
      node = node.children.putIfAbsent(segment, () => _CatalogNode(segment));
    }
    node.leafServices.add(svc);
  }
  return root;
}

/// Tree node for Custom Services (vendor_service_requests).
class _CustomSvcNode {
  _CustomSvcNode(this.name);
  final String name;
  final Map<String, _CustomSvcNode> children = {};
  final List<VendorServiceRequestModel> leafServices = [];
  int get totalCount =>
      leafServices.length +
      children.values.fold(0, (s, n) => s + n.totalCount);
  List<VendorServiceRequestModel> get allServices => [
        ...leafServices,
        for (final c in children.values) ...c.allServices,
      ];
}

/// Builds a hierarchy for custom services using the DODO catalog tree.
/// Services with [sourceCatalogNodeId] are placed under their catalog ancestor
/// path; services without it fall back to their vendor category name.
_CustomSvcNode _buildCustomServicesTree(
  List<VendorServiceRequestModel> services,
  Map<String, CatalogNode> nodesById,
  Map<String, String> catNameMap,
) {
  final root = _CustomSvcNode('__root__');
  for (final svc in services) {
    List<String> path;
    if (svc.sourceCatalogNodeId != null) {
      final sourceNode = nodesById[svc.sourceCatalogNodeId];
      if (sourceNode != null) {
        final ancestors = <String>[];
        String? parentId = sourceNode.parentId;
        for (int i = 0; i < 20 && parentId != null; i++) {
          final parent = nodesById[parentId];
          if (parent == null) break;
          ancestors.insert(0, parent.name);
          parentId = parent.parentId;
        }
        path = ancestors.isEmpty ? ['Other'] : ancestors;
      } else {
        path = [catNameMap[svc.vendorCategoryId ?? ''] ?? 'Other'];
      }
    } else {
      path = svc.vendorCategoryId != null
          ? [catNameMap[svc.vendorCategoryId!] ?? 'Uncategorized']
          : ['Uncategorized'];
    }
    var node = root;
    for (final segment in path) {
      node = node.children.putIfAbsent(segment, () => _CustomSvcNode(segment));
    }
    node.leafServices.add(svc);
  }
  return root;
}

// ─────────────────────────────────────────────────────────────────────────────
// Page
// ─────────────────────────────────────────────────────────────────────────────

class ServicesPage extends ConsumerStatefulWidget {
  const ServicesPage({super.key, this.initialTab = 0, this.initialSubTab = 0});
  final int initialTab;
  final int initialSubTab;

  @override
  ConsumerState<ServicesPage> createState() => _ServicesPageState();
}

class _ServicesPageState extends ConsumerState<ServicesPage> {
  late int _tab; // 0 = Added Commission, 1 = Commissioned Services (inner tabs within Commissioned Services)
  late int _mainTab; // 0 = Commissioned Services, 1 = My Services
  int _myServicesTab = 0; // 0 = Custom Services, 1 = Questions, 2 = My Requests
  final Set<String> _addingIds = {};
  final Set<String> _bulkAddingKeys = {};
  final Set<String> _expandedMyParents = {};

  // Wide-only state
  String _selectedCategory = ''; // root category name filter; '' = all
  final TextEditingController _searchCtrl = TextEditingController();

  // Custom Services search (shared between wide and narrow)
  final TextEditingController _customSearchCtrl = TextEditingController();
  String _customSearch = '';

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab;
    _mainTab = widget.initialSubTab.clamp(0, 1);
    _searchCtrl.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _customSearchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.sizeOf(context).width >= 720;
    if (!isWide) return _buildNarrow();

    final catalogAsync = ref.watch(catalogServicesProvider);
    final vendorAsync = ref.watch(vendorServicesProvider);
    final catalogActive = ref.watch(catalogActiveProvider).valueOrNull ?? false;
    final requestsAsync = ref.watch(myServiceRequestsProvider);
    // nodeName → parentName map for root-category walking.
    // Falls back to {} while loading; the grouped list shows a spinner until
    // catalogAsync also resolves, so an empty map during loading is fine.
    final parentOf = ref.watch(catalogParentMapProvider).valueOrNull ?? const {};

    final vendorId = ref.watch(currentVendorUserProvider)?.id ?? '';
    final subEnabled = ref.watch(subscriptionEnabledProvider);
    final activeSub = ref.watch(mySubscriptionProvider).valueOrNull;
    final _catLimit = subEnabled ? activeSub?.plan?.maxCustomServices : null;
    final _rootCount = vendorId.isEmpty ? 0 : ref.watch(vendorRootNodeCountProvider(vendorId));
    final atCategoryLimit = _catLimit != null && _rootCount >= _catLimit;
    final pendingQuestionsCount = vendorId.isEmpty
        ? 0
        : ref
                .watch(vendorQuestionsNotifierProvider(vendorId))
                .valueOrNull
                ?.where((q) => q.isPending)
                .length ??
            0;
    final customCount =
        requestsAsync.valueOrNull?.where((r) => r.isActiveCustomService).length ?? 0;

    final allReqs = requestsAsync.valueOrNull ?? const <VendorServiceRequestModel>[];
    final vendorCats = ref.watch(myVendorCategoriesProvider).valueOrNull ?? const [];
    final catalogNodes = ref.watch(catalogTreeForVendorProvider).valueOrNull ?? const [];
    final vcnNodes = vendorId.isEmpty
        ? const <Map<String, dynamic>>[]
        : (ref.watch(_vendorCatalogTreeMapProvider(vendorId)).valueOrNull ?? const []);
    final groupedReqs = _buildVendorRequestGroups(
      all: allReqs,
      vendorCats: vendorCats,
      catalogNodes: catalogNodes,
      vcnNodes: vcnNodes,
    );
    final requestsCount = groupedReqs.length;
    final effectiveMainTab = catalogActive ? _mainTab : 1;

    return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _MainTabBar(
            selected: effectiveMainTab,
            catalogActive: catalogActive,
            commissionedCount: catalogActive ? (vendorAsync.valueOrNull?.length ?? 0) : 0,
            myServicesCount: customCount,
            onSelect: (i) => setState(() {
              _mainTab = i;
              if (i == 0) { _customSearch = ''; _customSearchCtrl.clear(); }
            }),
          ),
          if (effectiveMainTab == 0)
            _WideToolbar(
              tab: _tab,
              myCount: catalogActive ? (vendorAsync.valueOrNull?.length ?? 0) : 0,
              allCount: catalogAsync.valueOrNull?.length ?? 0,
              requestCount: 0,
              searchCtrl: _searchCtrl,
              onTabSelect: (i) => setState(() {
                _tab = i;
                _selectedCategory = '';
                _searchCtrl.clear();
              }),
              onCreateService: () => _showCreateServiceDialog(context),
              showTabs: true,
              showSearch: _tab == 0,
              showCreate: false,
            ),
          if (effectiveMainTab == 1)
            _MyServicesInnerTabBar(
              selected: _myServicesTab,
              questionsCount: pendingQuestionsCount,
              requestsCount: requestsCount,
              onSelect: (i) => setState(() {
                _myServicesTab = i;
                if (i != 0) { _customSearch = ''; _customSearchCtrl.clear(); }
              }),
              trailing: _myServicesTab == 0
                  ? Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 200,
                            height: 32,
                            child: TextField(
                              controller: _customSearchCtrl,
                              onChanged: (v) =>
                                  setState(() => _customSearch = v),
                              decoration: InputDecoration(
                                hintText: 'Search...',
                                prefixIcon: const Icon(
                                    Icons.search_rounded,
                                    size: 17),
                                isDense: true,
                                contentPadding:
                                    const EdgeInsets.symmetric(
                                        vertical: 7, horizontal: 10),
                                border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(8),
                                    borderSide: const BorderSide(
                                        color: AppColors.border)),
                                enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(8),
                                    borderSide: const BorderSide(
                                        color: AppColors.border)),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            height: 32,
                            child: OutlinedButton.icon(
                              onPressed: atCategoryLimit
                                  ? null
                                  : () => _showDodoServicesSheet(context),
                              icon: const Icon(Icons.grid_view_rounded,
                                  size: 14),
                              label: const Text('Available Services'),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppColors.textPrimary,
                                disabledForegroundColor: AppColors.textHint,
                                side: const BorderSide(
                                    color: AppColors.border),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10),
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8)),
                                textStyle: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600),
                              ),
                            ),
                          ),
                        ],
                      ),
                    )
                  : null,
            ),
          Expanded(
            child: effectiveMainTab == 0
                ? _tab == 0
                    ? _AllServicesWide(
                        catalogAsync: catalogAsync,
                        vendorAsync: vendorAsync,
                        parentOf: parentOf,
                        addingIds: _addingIds,
                        bulkAddingKeys: _bulkAddingKeys,
                        onAdd: _addService,
                        onAddAll: _addAll,
                        selectedCategory: _selectedCategory,
                        searchQuery: _searchCtrl.text.trim(),
                      )
                    : _MyServicesWide(
                        vendorAsync: catalogActive
                            ? vendorAsync
                            : const AsyncData(<AssignedService>[]),
                        onSwitchToAll: () => setState(() { _tab = 0; }),
                        expandedMyParents: _expandedMyParents,
                        onToggleMyParent: (sid) => setState(() =>
                          _expandedMyParents.contains(sid)
                            ? _expandedMyParents.remove(sid)
                            : _expandedMyParents.add(sid)),
                        onCreateService: (names, ids) =>
                            _showCreateServiceDialog(context,
                                initialPathNames: names,
                                initialPathIds: ids),
                        onBrowseAvailableServices: () =>
                            _showDodoServicesSheet(context),
                        onAddServiceToCatalogNode: ({
                          required sourceCatalogNodeId,
                          required vendorNodeId,
                          required vendorCategoryId,
                          required pathNames,
                        }) =>
                            _showCreateServiceDialog(context,
                                sourceCatalogNodeId: sourceCatalogNodeId,
                                vendorNodeId: vendorNodeId,
                                vendorCategoryId: vendorCategoryId,
                                initialPathNames: pathNames),
                        subTab: 0,
                        customSearch: '',
                      )
                : _myServicesTab == 2
                    ? _MyRequestsWide(requestsAsync: requestsAsync)
                    : _MyServicesWide(
                        vendorAsync: vendorAsync,
                        onSwitchToAll: () => setState(() { _mainTab = 0; _tab = 0; }),
                        expandedMyParents: _expandedMyParents,
                        onToggleMyParent: (sid) => setState(() =>
                          _expandedMyParents.contains(sid)
                            ? _expandedMyParents.remove(sid)
                            : _expandedMyParents.add(sid)),
                        onCreateService: (names, ids) =>
                            _showCreateServiceDialog(context,
                                initialPathNames: names,
                                initialPathIds: ids),
                        onBrowseAvailableServices: () =>
                            _showDodoServicesSheet(context),
                        onAddServiceToCatalogNode: ({
                          required sourceCatalogNodeId,
                          required vendorNodeId,
                          required vendorCategoryId,
                          required pathNames,
                        }) =>
                            _showCreateServiceDialog(context,
                                sourceCatalogNodeId: sourceCatalogNodeId,
                                vendorNodeId: vendorNodeId,
                                vendorCategoryId: vendorCategoryId,
                                initialPathNames: pathNames),
                        subTab: _myServicesTab + 1,
                        customSearch: _customSearch,
                      ),
          ),
        ],
      );
  }

  Widget _buildNarrow() {
    final requestsAsync = ref.watch(myServiceRequestsProvider);
    final vendorAsync = ref.watch(vendorServicesProvider);
    final narrowCatalogActive = ref.watch(catalogActiveProvider).valueOrNull ?? false;
    final narrowVendorId = ref.watch(currentVendorUserProvider)?.id ?? '';
    final narrowSubEnabled = ref.watch(subscriptionEnabledProvider);
    final narrowActiveSub = ref.watch(mySubscriptionProvider).valueOrNull;
    final narrowCatLimit = narrowSubEnabled ? narrowActiveSub?.plan?.maxCustomServices : null;
    final narrowRootCount = narrowVendorId.isEmpty ? 0 : ref.watch(vendorRootNodeCountProvider(narrowVendorId));
    final narrowAtCategoryLimit = narrowCatLimit != null && narrowRootCount >= narrowCatLimit;
    final narrowPendingQuestionsCount = narrowVendorId.isEmpty
        ? 0
        : ref
                .watch(vendorQuestionsNotifierProvider(narrowVendorId))
                .valueOrNull
                ?.where((q) => q.isPending)
                .length ??
            0;
    final narrowCustomCount =
        requestsAsync.valueOrNull?.where((r) => r.isActiveCustomService).length ?? 0;

    final allReqs = requestsAsync.valueOrNull ?? const <VendorServiceRequestModel>[];
    final vendorCats = ref.watch(myVendorCategoriesProvider).valueOrNull ?? const [];
    final catalogNodes = ref.watch(catalogTreeForVendorProvider).valueOrNull ?? const [];
    final vcnNodes = narrowVendorId.isEmpty
        ? const <Map<String, dynamic>>[]
        : (ref.watch(_vendorCatalogTreeMapProvider(narrowVendorId)).valueOrNull ?? const []);
    final narrowRequestsCount = _buildVendorRequestGroups(
      all: allReqs,
      vendorCats: vendorCats,
      catalogNodes: catalogNodes,
      vcnNodes: vcnNodes,
    ).length;

    final narrowEffectiveMainTab = narrowCatalogActive ? _mainTab : 1;

    return Column(
      children: [
        _MainTabBar(
          selected: narrowEffectiveMainTab,
          catalogActive: narrowCatalogActive,
          commissionedCount: narrowCatalogActive ? (vendorAsync.valueOrNull?.length ?? 0) : 0,
          myServicesCount: narrowCustomCount,
          onSelect: (i) => setState(() {
            _mainTab = i;
            if (i == 0) { _customSearch = ''; _customSearchCtrl.clear(); }
          }),
        ),
        if (narrowEffectiveMainTab == 1)
          _MyServicesInnerTabBar(
            selected: _myServicesTab,
            questionsCount: narrowPendingQuestionsCount,
            requestsCount: narrowRequestsCount,
            onSelect: (i) => setState(() {
              _myServicesTab = i;
              if (i != 0) { _customSearch = ''; _customSearchCtrl.clear(); }
            }),
          ),
        // Search bar row — shown on Commissioned Services and My Services > Services only
        if (narrowEffectiveMainTab == 0 || (narrowEffectiveMainTab == 1 && _myServicesTab == 0))
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            child: Row(
              children: [
                Expanded(
                  child: narrowEffectiveMainTab == 1
                      ? TextField(
                          controller: _customSearchCtrl,
                          onChanged: (v) =>
                              setState(() => _customSearch = v),
                          decoration: InputDecoration(
                            hintText: 'Search custom services...',
                            prefixIcon: const Icon(Icons.search_rounded,
                                size: 17, color: AppColors.textHint),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                                vertical: 10, horizontal: 12),
                            border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(100),
                                borderSide: const BorderSide(
                                    color: AppColors.border)),
                            enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(100),
                                borderSide: const BorderSide(
                                    color: AppColors.border)),
                          ),
                        )
                      : GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => showVendorSearchModal(
                            context,
                            _tab == 1
                                ? VendorSearchMode.myServices
                                : VendorSearchMode.allServices,
                          ),
                          child: Container(
                            height: 40,
                            decoration: BoxDecoration(
                              color: AppColors.background,
                              borderRadius: BorderRadius.circular(100),
                              border: Border.all(color: AppColors.border),
                            ),
                            padding:
                                const EdgeInsets.symmetric(horizontal: 12),
                            child: Row(
                              children: const [
                                Icon(Icons.search_rounded,
                                    size: 17, color: AppColors.textHint),
                                SizedBox(width: 8),
                                Text(
                                  'Search services...',
                                  style: TextStyle(
                                      fontSize: 13.5,
                                      color: AppColors.textHint),
                                ),
                              ],
                            ),
                          ),
                        ),
                ),
                if (narrowEffectiveMainTab == 1) ...[
                  const SizedBox(width: 8),
                  Opacity(
                    opacity: narrowAtCategoryLimit ? 0.4 : 1.0,
                    child: GestureDetector(
                      onTap: narrowAtCategoryLimit ? null : () => _showDodoServicesSheet(context),
                      child: Container(
                        height: 40,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(100),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: const [
                            Icon(Icons.grid_view_rounded,
                                size: 15,
                                color: AppColors.textPrimary),
                            SizedBox(width: 5),
                            Text(
                              'Available Services',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        if (narrowEffectiveMainTab == 0)
          _NarrowTabSwitcher(
              selected: _tab,
              onSelect: (i) => setState(() { _tab = i; _selectedCategory = ''; })),
        Expanded(
          child: narrowEffectiveMainTab == 0
              ? _tab == 0
                  ? _AllServicesNarrow(
                      addingIds: _addingIds,
                      bulkAddingKeys: _bulkAddingKeys,
                      onAdd: _addService,
                      onAddAll: _addAll)
                  : _MyServicesNarrow(
                      onSwitchToAllServices: () => setState(() { _mainTab = 0; _tab = 0; }),
                      onCreateService: (names, ids) =>
                          _showCreateServiceDialog(context,
                              initialPathNames: names,
                              initialPathIds: ids),
                      onBrowseAvailableServices: () =>
                          _showDodoServicesSheet(context),
                      onAddServiceToCatalogNode: ({
                        required sourceCatalogNodeId,
                        required vendorNodeId,
                        required vendorCategoryId,
                        required pathNames,
                      }) =>
                          _showCreateServiceDialog(context,
                              sourceCatalogNodeId: sourceCatalogNodeId,
                              vendorNodeId: vendorNodeId,
                              vendorCategoryId: vendorCategoryId,
                              initialPathNames: pathNames),
                      subTab: 0,
                      customSearch: '')
              : _myServicesTab == 2
                  ? _MyRequestsNarrow(requestsAsync: requestsAsync)
                  : _MyServicesNarrow(
                      onSwitchToAllServices: () => setState(() { _mainTab = 0; _tab = 0; }),
                      onCreateService: (names, ids) =>
                          _showCreateServiceDialog(context,
                              initialPathNames: names,
                              initialPathIds: ids),
                      onBrowseAvailableServices: () =>
                          _showDodoServicesSheet(context),
                      onAddServiceToCatalogNode: ({
                        required sourceCatalogNodeId,
                        required vendorNodeId,
                        required vendorCategoryId,
                        required pathNames,
                      }) =>
                          _showCreateServiceDialog(context,
                              sourceCatalogNodeId: sourceCatalogNodeId,
                              vendorNodeId: vendorNodeId,
                              vendorCategoryId: vendorCategoryId,
                              initialPathNames: pathNames),
                      subTab: _myServicesTab + 1,
                      customSearch: _customSearch),
        ),
      ],
    );
  }

  bool _guardProfileComplete(BuildContext context) => guardProfileComplete(
        context,
        ref.read(vendorProfileProvider).valueOrNull,
        actionLabel: 'adding or creating services',
      );

  Future<void> _addService(CatalogService service) async {
    if (!_guardProfileComplete(context)) return;
    final user = ref.read(currentVendorUserProvider);
    if (user == null) return;
    setState(() => _addingIds.add(service.id));
    try {
      await ref
          .read(assignServicesUseCaseProvider)
          .call(user.id, [service.id]);
      ref.invalidate(vendorServicesProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Row(children: [
            const Icon(Icons.check_circle_rounded,
                color: Colors.white, size: 16),
            const SizedBox(width: 8),
            Flexible(child: Text('"${service.name}" added to My Services')),
          ]),
          backgroundColor: AppColors.success,
          duration: const Duration(seconds: 2),
        ));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Could not add service. Please try again.'),
          backgroundColor: AppColors.error,
          duration: Duration(seconds: 3),
        ));
      }
    } finally {
      if (mounted) setState(() => _addingIds.remove(service.id));
    }
  }

  Future<void> _addAll(
    String bulkKey,
    List<CatalogService> services,
    Set<String> assignedIds,
  ) async {
    if (!_guardProfileComplete(context)) return;
    final user = ref.read(currentVendorUserProvider);
    if (user == null || _bulkAddingKeys.contains(bulkKey)) return;

    final toAdd = services
        .where((s) => s.isBookable && !assignedIds.contains(s.id))
        .toList();
    final alreadyCount = services.where((s) => s.isBookable).length - toAdd.length;

    if (toAdd.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('All services in this category are already added.'),
          duration: Duration(seconds: 2),
        ));
      }
      return;
    }

    setState(() => _bulkAddingKeys.add(bulkKey));
    try {
      await ref
          .read(assignServicesUseCaseProvider)
          .call(user.id, toAdd.map((s) => s.id).toList());
      ref.invalidate(vendorServicesProvider);
      if (mounted) {
        final msg = alreadyCount > 0
            ? '${toAdd.length} added · $alreadyCount already in My Services'
            : '${toAdd.length} service${toAdd.length == 1 ? '' : 's'} added';
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Row(children: [
            const Icon(Icons.check_circle_rounded, color: Colors.white, size: 16),
            const SizedBox(width: 8),
            Flexible(child: Text(msg)),
          ]),
          backgroundColor: AppColors.success,
          duration: const Duration(seconds: 3),
        ));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Could not add services. Please try again.'),
          backgroundColor: AppColors.error,
          duration: Duration(seconds: 3),
        ));
      }
    } finally {
      if (mounted) setState(() => _bulkAddingKeys.remove(bulkKey));
    }
  }

  Future<void> _showCreateServiceDialog(BuildContext context, {
    List<String> initialPathNames = const [],
    List<String?> initialPathIds = const [],
    String? sourceCatalogNodeId,
    String? vendorNodeId,
    String? vendorCategoryId,
  }) async {
    final sub = await ref.refresh(mySubscriptionProvider.future);
    if (!mounted) return;
    if (sub == null || !sub.isActive) {
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          titlePadding: const EdgeInsets.fromLTRB(24, 16, 8, 0),
          title: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Expanded(child: Text('Not included in your plan')),
              IconButton(
                icon: const Icon(Icons.close_rounded, size: 20),
                onPressed: () => Navigator.of(ctx).pop(),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
              ),
            ],
          ),
          content: const Text(
            'An active subscription is required to create custom services.',
          ),
          actions: [
            FilledButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                context.push(RoutePaths.browsePlans);
              },
              child: const Text('Browse Plans'),
            ),
          ],
        ),
      );
      return;
    }
    if (!_guardProfileComplete(context)) return;
    // Gate: plan must allow custom services and limit not reached
    if (sub.plan?.isMaxCustomServicesEnabled == false) {
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Plan Restriction'),
          content: const Text(
              'Custom service creation is not included in your current plan.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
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
    showDialog<void>(
      context: context,
      builder: (_) => _CreateServiceDialog(
        initialPathNames: initialPathNames,
        initialPathIds: initialPathIds,
        sourceCatalogNodeId: sourceCatalogNodeId,
        vendorNodeId: vendorNodeId,
        vendorCategoryId: vendorCategoryId,
      ),
    );
  }

  Future<void> _showDodoServicesSheet(BuildContext context) async {
    final sub = await ref.refresh(mySubscriptionProvider.future);
    if (!mounted) return;

    // Gate 1: active subscription required
    if (sub == null || !sub.isActive) {
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          titlePadding: const EdgeInsets.fromLTRB(24, 16, 8, 0),
          title: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Expanded(child: Text('Not included in your plan')),
              IconButton(
                icon: const Icon(Icons.close_rounded, size: 20),
                onPressed: () => Navigator.of(ctx).pop(),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
              ),
            ],
          ),
          content: const Text(
            'An active subscription is required to add DODO services to your catalog.',
          ),
          actions: [
            FilledButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                context.push(RoutePaths.browsePlans);
              },
              child: const Text('Browse Plans'),
            ),
          ],
        ),
      );
      return;
    }

    // Gate 2: plan must allow custom services
    if (sub.plan?.isMaxCustomServicesEnabled == false) {
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Plan Restriction'),
          content: const Text(
            'Adding DODO services to your catalog is not included in your current plan.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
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

    // Gate 3: profile must be complete before browsing DODO services
    if (!_guardProfileComplete(context)) return;

    await showDodoServicesSheet(context);
  }

}

// ─────────────────────────────────────────────────────────────────────────────
// Wide layout — toolbar
// ─────────────────────────────────────────────────────────────────────────────

class _WideToolbar extends StatelessWidget {
  const _WideToolbar({
    required this.tab,
    required this.myCount,
    required this.allCount,
    required this.requestCount,
    required this.searchCtrl,
    required this.onTabSelect,
    required this.onCreateService,
    this.showTabs = true,
    this.showCreate = true,
    this.showSearch = true,
  });

  final int tab;
  final int myCount;
  final int allCount;
  final int requestCount;
  final TextEditingController searchCtrl;
  final void Function(int) onTabSelect;
  final VoidCallback onCreateService;
  final bool showTabs;
  final bool showCreate;
  final bool showSearch;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 14, 24, 14),
      decoration: const BoxDecoration(
        color: Colors.white,
      ),
      child: Row(
        children: [
          if (showTabs) ...[
            _TabPill(
              label: 'Commissioned Services',
              count: allCount,
              isSelected: tab == 0,
              onTap: () => onTabSelect(0),
            ),
            const SizedBox(width: 8),
            _TabPill(
              label: 'My Commissioned Services',
              count: myCount,
              isSelected: tab == 1,
              onTap: () => onTabSelect(1),
            ),
          ],
          const Spacer(),
          if (showSearch) ...[
            const SizedBox(width: 8),
            SizedBox(
              width: 260,
              height: 38,
              child: TextField(
                controller: searchCtrl,
                style: const TextStyle(fontSize: 13, color: AppColors.textPrimary),
                decoration: InputDecoration(
                  hintText: 'Search services...',
                  hintStyle: const TextStyle(fontSize: 13, color: AppColors.textHint),
                  prefixIcon: const Icon(Icons.search_rounded,
                      size: 18, color: AppColors.textHint),
                  suffixIcon: ValueListenableBuilder<TextEditingValue>(
                    valueListenable: searchCtrl,
                    builder: (_, val, _) => val.text.isEmpty
                        ? const SizedBox.shrink()
                        : GestureDetector(
                            onTap: searchCtrl.clear,
                            child: const Icon(Icons.close_rounded,
                                size: 16, color: AppColors.textHint),
                          ),
                  ),
                  filled: true,
                  fillColor: AppColors.background,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: const BorderSide(color: AppColors.border),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: const BorderSide(color: AppColors.border),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: const BorderSide(color: AppColors.primary),
                  ),
                ),
              ),
            ),
          ],
          if (showTabs) const SizedBox(width: 8),
          if (showCreate)
            SizedBox(
              width: 148,
              height: 38,
              child: FilledButton.icon(
                onPressed: onCreateService,
                icon: const Icon(Icons.add_rounded, size: 16),
                label: const Text('Create Service'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                  textStyle: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _TabPill extends StatelessWidget {
  const _TabPill({
    required this.label,
    required this.count,
    required this.isSelected,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
        decoration: BoxDecoration(
          color: isSelected ? Colors.black : Colors.transparent,
          borderRadius: BorderRadius.circular(100),
          border: Border.all(
              color: isSelected ? Colors.black : AppColors.border),
        ),
        child: Text(
          count > 0 ? '$label ($count)' : label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: isSelected ? Colors.white : AppColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Wide layout — category chips (root categories)
// ─────────────────────────────────────────────────────────────────────────────

class _CategoryChipsBar extends StatelessWidget {
  const _CategoryChipsBar({
    required this.catalog,
    required this.parentOf,
    required this.selected,
    required this.onSelect,
  });

  final List<CatalogService> catalog;
  final Map<String, String?> parentOf;
  final String selected;
  final void Function(String) onSelect;

  @override
  Widget build(BuildContext context) {
    final tree = _buildCatalogTree(catalog, parentOf);
    final rootNames = tree.children.keys
        .where((n) => n != 'Other')
        .toList()
      ..sort();

    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      decoration: const BoxDecoration(
        color: Colors.white,
      ),
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          _Chip(
            label: 'All Categories',
            isSelected: selected.isEmpty,
            onTap: () => onSelect(''),
          ),
          for (final name in rootNames)
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: _Chip(
                label: name,
                isSelected: selected == name,
                onTap: () => onSelect(name),
              ),
            ),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? AppColors.textPrimary : Colors.transparent,
          borderRadius: BorderRadius.circular(100),
          border: Border.all(
              color: isSelected ? AppColors.textPrimary : AppColors.border),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
            color: isSelected ? Colors.white : AppColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Wide — All Services: recursive tree (Root → … → leaf bookable products)
// ─────────────────────────────────────────────────────────────────────────────

class _AllServicesWide extends StatelessWidget {
  const _AllServicesWide({
    required this.catalogAsync,
    required this.vendorAsync,
    required this.parentOf,
    required this.addingIds,
    required this.bulkAddingKeys,
    required this.onAdd,
    required this.onAddAll,
    required this.selectedCategory,
    required this.searchQuery,
  });

  final AsyncValue<List<CatalogService>> catalogAsync;
  final AsyncValue<List<AssignedService>> vendorAsync;
  final Map<String, String?> parentOf;
  final Set<String> addingIds;
  final Set<String> bulkAddingKeys;
  final Future<void> Function(CatalogService) onAdd;
  final Future<void> Function(String key, List<CatalogService> services, Set<String> assignedIds) onAddAll;
  final String selectedCategory;
  final String searchQuery;

  @override
  Widget build(BuildContext context) {
    return catalogAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => ErrorView(message: e.toString(), onRetry: () {}),
      data: (catalog) {
        final assigned = vendorAsync.valueOrNull ?? [];
        final directIds = assigned.map((s) => s.serviceId).toSet();
        final assignedParentNames = assigned
            .where((s) => !s.catalog.isBookable && s.catalog.childrenCount > 0)
            .map((s) => s.catalog.name)
            .toSet();
        final assignedIds = {
          ...directIds,
          if (assignedParentNames.isNotEmpty)
            ...catalog
                .where((c) =>
                    c.parentName != null &&
                    assignedParentNames.contains(c.parentName))
                .map((c) => c.id),
        };

        final q = searchQuery.toLowerCase();
        final filtered = q.isEmpty
            ? catalog
            : catalog
                .where((s) =>
                    s.name.toLowerCase().contains(q) ||
                    (s.parentName?.toLowerCase().contains(q) ?? false) ||
                    (s.description?.toLowerCase().contains(q) ?? false))
                .toList();

        final tree = _buildCatalogTree(filtered, parentOf);
        var rootEntries = tree.children.entries.toList()
          ..sort((a, b) => a.key.compareTo(b.key));

        if (selectedCategory.isNotEmpty) {
          rootEntries =
              rootEntries.where((e) => e.key == selectedCategory).toList();
        }

        if (rootEntries.isEmpty) {
          return const EmptyStateView(
            icon: Icons.inventory_2_outlined,
            title: 'No services found',
            subtitle: 'Try a different search term or category.',
          );
        }

        return RefreshIndicator(
          onRefresh: () async {},
          child: ListView.builder(
            key: const PageStorageKey<String>('vendor_services_list'),
            padding: const EdgeInsets.all(16),
            itemCount: rootEntries.length,
            itemBuilder: (_, i) {
              final entry = rootEntries[i];
              final catColor = _kCatColors[i % _kCatColors.length];
              return Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: _AllWideTreeSection(
                  node: entry.value,
                  catColor: catColor,
                  depth: 0,
                  autoExpand: q.isNotEmpty,
                  assignedIds: assignedIds,
                  addingIds: addingIds,
                  bulkAddingKeys: bulkAddingKeys,
                  onAdd: onAdd,
                  onAddAll: onAddAll,
                ),
              );
            },
          ),
        );
      },
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// All Services Wide — recursive tree section (self-managing expand state)
// ─────────────────────────────────────────────────────────────────────────────

class _AllWideTreeSection extends StatefulWidget {
  const _AllWideTreeSection({
    required this.node,
    required this.catColor,
    required this.depth,
    required this.assignedIds,
    required this.addingIds,
    required this.bulkAddingKeys,
    required this.onAdd,
    required this.onAddAll,
    this.isLast = false,
    this.autoExpand = false,
  });

  final _CatalogNode node;
  final Color catColor;
  final int depth;
  final bool isLast;
  final bool autoExpand;
  final Set<String> assignedIds;
  final Set<String> addingIds;
  final Set<String> bulkAddingKeys;
  final Future<void> Function(CatalogService) onAdd;
  final Future<void> Function(String key, List<CatalogService> services,
      Set<String> assignedIds) onAddAll;

  @override
  State<_AllWideTreeSection> createState() => _AllWideTreeSectionState();
}

class _AllWideTreeSectionState extends State<_AllWideTreeSection> {
  bool _expanded = false;

  List<_CatalogNode> get _sortedChildren {
    final entries = widget.node.children.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return entries.map((e) => e.value).toList();
  }

  Widget _buildContent() {
    final node = widget.node;
    final children = _sortedChildren;
    final hasLeaves = node.leafServices.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (int i = 0; i < children.length; i++)
          _AllWideTreeSection(
            node: children[i],
            catColor: widget.catColor,
            depth: widget.depth + 1,
            isLast: i == children.length - 1 && !hasLeaves,
            autoExpand: widget.autoExpand,
            assignedIds: widget.assignedIds,
            addingIds: widget.addingIds,
            bulkAddingKeys: widget.bulkAddingKeys,
            onAdd: widget.onAdd,
            onAddAll: widget.onAddAll,
          ),
        if (hasLeaves) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              children: const [
                Expanded(flex: 3, child: _ColHeader('SERVICE NAME')),
                Expanded(flex: 4, child: _ColHeader('DESCRIPTION')),
                SizedBox(width: 110, child: _ColHeader('PRICE')),
                SizedBox(width: 128, child: _ColHeader('ACTION')),
              ],
            ),
          ),
          const Divider(height: 1, color: AppColors.border),
          for (int i = 0; i < node.leafServices.length; i++) ...[
            _ServiceRow(
              service: node.leafServices[i],
              isAdded: widget.assignedIds.contains(node.leafServices[i].id),
              isAdding: widget.addingIds.contains(node.leafServices[i].id),
              onAdd: widget.onAdd,
            ),
            if (i < node.leafServices.length - 1)
              const Divider(
                  height: 1,
                  color: AppColors.border,
                  indent: 20,
                  endIndent: 20),
          ],
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    final totalCount = node.totalCount;
    final allLeaves = node.allLeafServices;
    final bulkKey = node.name;
    final isExpanded = widget.autoExpand || _expanded;

    if (widget.depth == 0) {
      return Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: widget.autoExpand
                        ? null
                        : () => setState(() => _expanded = !_expanded),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      child: Row(
                        children: [
                          Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              color: widget.catColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Icon(_iconForCategory(node.name),
                                size: 16, color: widget.catColor),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              node.name,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ),
                          Text(
                            '$totalCount services',
                            style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.textSecondary),
                          ),
                          const SizedBox(width: 8),
                          if (!widget.autoExpand)
                            AnimatedRotation(
                              turns: isExpanded ? 0.5 : 0,
                              duration: const Duration(milliseconds: 200),
                              child: const Icon(
                                  Icons.keyboard_arrow_down_rounded,
                                  size: 18,
                                  color: AppColors.textHint),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                _AddAllButton(
                  isBusy: widget.bulkAddingKeys.contains(bulkKey),
                  addedCount: allLeaves
                      .where((s) => widget.assignedIds.contains(s.id))
                      .length,
                  totalLeafCount: allLeaves.length,
                  onTap: () =>
                      widget.onAddAll(bulkKey, allLeaves, widget.assignedIds),
                ),
                const SizedBox(width: 8),
              ],
            ),
            if (isExpanded) ...[
              const Divider(height: 1, color: AppColors.border),
              _buildContent(),
            ],
          ],
        ),
      );
    }

    // Depth > 0: rendered inline inside the parent card
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: InkWell(
                onTap: widget.autoExpand
                    ? null
                    : () => setState(() => _expanded = !_expanded),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Row(
                    children: [
                      SizedBox(width: (widget.depth - 1) * 16.0),
                      AnimatedRotation(
                        turns: isExpanded ? 0.25 : 0,
                        duration: const Duration(milliseconds: 150),
                        child: const Icon(Icons.chevron_right,
                            size: 16, color: AppColors.textSecondary),
                      ),
                      const SizedBox(width: 6),
                      Icon(_iconForCategory(node.name),
                          size: 15, color: AppColors.textSecondary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          node.name,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ),
                      Text(
                        '$totalCount services',
                        style: const TextStyle(
                            fontSize: 11.5, color: AppColors.textSecondary),
                      ),
                      const SizedBox(width: 8),
                    ],
                  ),
                ),
              ),
            ),
            _AddAllButton(
              isBusy: widget.bulkAddingKeys.contains(bulkKey),
              addedCount: allLeaves
                  .where((s) => widget.assignedIds.contains(s.id))
                  .length,
              totalLeafCount: allLeaves.length,
              onTap: () =>
                  widget.onAddAll(bulkKey, allLeaves, widget.assignedIds),
            ),
            const SizedBox(width: 8),
          ],
        ),
        if (isExpanded) ...[
          const Divider(height: 1, color: AppColors.border),
          _buildContent(),
        ],
        if (!widget.isLast) const Divider(height: 1, color: AppColors.border),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Service row (All Services wide)
// ─────────────────────────────────────────────────────────────────────────────

class _ServiceRow extends StatefulWidget {
  const _ServiceRow({
    required this.service,
    required this.isAdded,
    required this.isAdding,
    required this.onAdd,
  });

  final CatalogService service;
  final bool isAdded;
  final bool isAdding;
  final Future<void> Function(CatalogService) onAdd;

  @override
  State<_ServiceRow> createState() => _ServiceRowState();
}

class _ServiceRowState extends State<_ServiceRow> {
  Future<void> _confirmAdd() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => ConfirmationDialog(
        title: 'Add Service',
        message: 'Add "${widget.service.name}" to your services?',
        confirmLabel: 'Add Service',
      ),
    );
    if (ok == true) widget.onAdd(widget.service);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.service;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: Container(
        color: Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // Thumbnail image
            _ServiceThumb(imageUrl: s.imageUrl, name: s.name),
            const SizedBox(width: 10),
            Expanded(
              flex: 3,
              child: Text(
                s.name,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  color: AppColors.textPrimary,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Expanded(
              flex: 4,
              child: Padding(
                padding: const EdgeInsets.only(right: 16),
                child: Text(
                  s.description?.isNotEmpty == true ? s.description! : '—',
                  style: const TextStyle(
                      fontSize: 13, color: AppColors.textSecondary),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            SizedBox(
              width: 110,
              child: Text(
                '₹${s.basePrice.toStringAsFixed(0)}',
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
            SizedBox(
              width: 128,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 30,
                    height: 30,
                    child: Tooltip(
                      message: 'View details',
                      child: InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: () =>
                            VendorServiceDetailDialog.show(context, s),
                        child: const Icon(
                          Icons.open_in_new_rounded,
                          size: 15,
                          color: AppColors.textHint,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  _buildAction(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAction() {
    if (widget.isAdding) {
      return const SizedBox(
        width: 20,
        height: 20,
        child: CircularProgressIndicator(
            strokeWidth: 2, color: AppColors.primary),
      );
    }
    if (widget.isAdded) {
      return Container(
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
            Text('Added',
                style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.success)),
          ],
        ),
      );
    }
    return GestureDetector(
      onTap: _confirmAdd,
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
            Text('Add',
                style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.primary)),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Add button rendered on a sub-category group header when a parent catalog
// node covers that group.  Taps the parent service, not individual children.
// ─────────────────────────────────────────────────────────────────────────────

// ─────────────────────────────────────────────────────────────────────────────
// Wide — My Services (DODO / Custom sub-tabs)
// ─────────────────────────────────────────────────────────────────────────────

class _MyServicesWide extends ConsumerStatefulWidget {
  const _MyServicesWide({
    required this.vendorAsync,
    required this.onSwitchToAll,
    required this.expandedMyParents,
    required this.onToggleMyParent,
    required this.onCreateService,
    this.onBrowseAvailableServices,
    this.onAddServiceToCatalogNode,
    this.subTab = 0,
    this.customSearch = '',
  });

  final AsyncValue<List<AssignedService>> vendorAsync;
  final VoidCallback onSwitchToAll;
  final Set<String> expandedMyParents;
  final void Function(String) onToggleMyParent;
  final void Function(List<String> pathNames, List<String?> pathIds) onCreateService;
  final VoidCallback? onBrowseAvailableServices;
  final void Function({
    required String? sourceCatalogNodeId,
    required String? vendorNodeId,
    required String? vendorCategoryId,
    required List<String> pathNames,
  })? onAddServiceToCatalogNode;
  final int subTab;
  final String customSearch;

  @override
  ConsumerState<_MyServicesWide> createState() => _MyServicesWideState();
}

class _MyServicesWideState extends ConsumerState<_MyServicesWide> {
  @override
  Widget build(BuildContext context) {
    final allRequests = ref.watch(myServiceRequestsProvider).valueOrNull ?? [];
    final vendorId = ref.watch(currentVendorUserProvider)?.id ?? '';
    final subEnabled = ref.watch(subscriptionEnabledProvider);
    final activeSub = ref.watch(mySubscriptionProvider).valueOrNull;
    final hasActiveSub = !subEnabled || (activeSub?.isActive == true);
    final serviceLimit = subEnabled ? activeSub?.plan?.maxCustomServices : null;
    final parentOf =
        ref.watch(catalogParentMapProvider).valueOrNull ?? const <String, String?>{};

    final customServices =
        allRequests.where((r) => r.isActiveCustomService).toList();

    final pendingActionFor = {
      // Pending price_change, slot_config, disable_request or legacy delete_service rows (via parentRequestId)
      ...allRequests
          .where((r) =>
              (r.isPriceChange ||
               r.isDeleteService ||
               r.isSlotConfig ||
               r.isDisableRequest) &&
              r.isPending)
          .map((r) => r.parentRequestId)
          .whereType<String>(),
      // Inline deletion: the service itself is pending admin review
      ...customServices.where((r) => r.isPendingDeletion).map((r) => r.id),
      // Pending new_service (cloned DODO services awaiting admin approval)
      ...allRequests.where((r) => r.isNewService && r.isPending).map((r) => r.id),
    };

    final vendorCategories =
        ref.watch(myVendorCategoriesProvider).valueOrNull ?? [];
    final catNameMap = {for (final c in vendorCategories) c.id: c.name};

    final catalogTreeNodes =
        ref.watch(catalogTreeForVendorProvider).valueOrNull ?? const [];
    final nodesById = {for (final n in catalogTreeNodes) n.id: n};

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // ── Content ─────────────────────────────────────────────────────────
        Expanded(
          child: IndexedStack(
            index: widget.subTab,
            children: [
              // ── 0: DODO Services ──────────────────────────────────────────
              widget.vendorAsync.when(
                loading: () =>
                    const Center(child: CircularProgressIndicator()),
                error: (e, _) => ErrorView(
                  message: e.toString(),
                  onRetry: () => ref.invalidate(vendorServicesProvider),
                ),
                data: (services) {
                  if (services.isEmpty) {
                    return EmptyStateView(
                      icon: Icons.home_repair_service_outlined,
                      title: 'No DODO services yet',
                      subtitle:
                          'Browse Commissioned Services to add catalog services you offer.',
                      actionLabel: 'Browse Commissioned Services',
                      action: widget.onSwitchToAll,
                    );
                  }

                  final tree = _buildMyServicesTree(services, parentOf);
                  final rootEntries = tree.children.entries.toList()
                    ..sort((a, b) {
                      if (a.key == 'Other') return 1;
                      if (b.key == 'Other') return -1;
                      return a.key.compareTo(b.key);
                    });

                  return ListView.builder(
                    padding: const EdgeInsets.all(16),
                    itemCount: rootEntries.length,
                    itemBuilder: (_, i) {
                      final entry = rootEntries[i];
                      final catColor = _kCatColors[i % _kCatColors.length];
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: _MyWideTreeSection(
                          node: entry.value,
                          catColor: catColor,
                          depth: 0,
                        ),
                      );
                    },
                  );
                },
              ),

              // ── 1: Custom Services ────────────────────────────────────────
              vendorId.isEmpty
                  ? const SizedBox.shrink()
                  : !hasActiveSub && customServices.isEmpty
                      ? const _VcsSubscriptionGate()
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (!hasActiveSub)
                              const _VcsAdminManagedBanner(),
                            _VcsUsageBanner(
                              vendorId: vendorId,
                              limit: serviceLimit,
                            ),
                            Expanded(
                              child: VendorHierarchyTree(
                                vendorId: vendorId,
                                onAddService: ({required pathNames, required pathIds}) =>
                                    widget.onCreateService(pathNames, pathIds),
                                onBrowseAvailableServices:
                                    widget.onBrowseAvailableServices,
                                onAddServiceToCatalogNode:
                                    widget.onAddServiceToCatalogNode,
                              ),
                            ),
                          ],
                        ),

              // ── 2: Questions ──────────────────────────────────────────────
              vendorId.isEmpty
                  ? const SizedBox.shrink()
                  : _VendorQuestionsPanel(vendorId: vendorId),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildWideCustomServices(
    List<VendorServiceRequestModel> services,
    Set<String> pendingActionFor,
    Map<String, String> catNameMap,
    Map<String, CatalogNode> nodesById,
  ) {
    if (services.isEmpty) {
      return EmptyStateView(
        icon: Icons.tune_rounded,
        title: 'No custom services yet',
        subtitle:
            'Use "Create Service" to submit a new custom service for admin approval.',
      );
    }

    final filtered = widget.customSearch.isEmpty
        ? services
        : services
            .where((s) => s.serviceName
                .toLowerCase()
                .contains(widget.customSearch.toLowerCase()))
            .toList();

    if (widget.customSearch.isNotEmpty) {
      if (filtered.isEmpty) {
        return const Center(
          child: Text('No matching services',
              style: TextStyle(color: AppColors.textHint)),
        );
      }
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppColors.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (int i = 0; i < filtered.length; i++) ...[
                  _CustomServiceRow(
                    service: filtered[i],
                    hasPendingAction: pendingActionFor.contains(filtered[i].id),
                  ),
                  if (i < filtered.length - 1)
                    const Divider(
                        height: 1,
                        color: AppColors.border,
                        indent: 12,
                        endIndent: 12),
                ],
              ],
            ),
          ),
        ],
      );
    }

    final tree = _buildCustomServicesTree(filtered, nodesById, catNameMap);
    final rootEntries = tree.children.entries.toList()
      ..sort((a, b) {
        if (a.key == 'Uncategorized' || a.key == 'Other') return 1;
        if (b.key == 'Uncategorized' || b.key == 'Other') return -1;
        return a.key.compareTo(b.key);
      });

    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: rootEntries.length,
      itemBuilder: (_, i) {
        final entry = rootEntries[i];
        return Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: _CustomWideTreeSection(
            node: entry.value,
            catColor: _kCatColors[i % _kCatColors.length],
            depth: 0,
            pendingActionFor: pendingActionFor,
          ),
        );
      },
    );
  }
}

class _MyServiceRow extends ConsumerStatefulWidget {
  const _MyServiceRow({required this.service});
  final AssignedService service;

  @override
  ConsumerState<_MyServiceRow> createState() => _MyServiceRowState();
}

class _MyServiceRowState extends ConsumerState<_MyServiceRow> {
  bool _removing = false;

  Future<void> _handleRemove() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => ConfirmationDialog(
        title: 'Remove Service',
        message: 'Remove "${widget.service.serviceName}" from your services?',
        confirmLabel: 'Remove',
        isDestructive: true,
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _removing = true);
    try {
      await ref
          .read(removeVendorServiceUseCaseProvider)
          .call(widget.service.id);
      ref.invalidate(vendorServicesProvider);
    } finally {
      if (mounted) setState(() => _removing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.service;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: Container(
        color: Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            Expanded(
              flex: 3,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(s.serviceName,
                      style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: AppColors.textPrimary),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                  if (!s.isActive)
                    const Text('Inactive',
                        style: TextStyle(
                            fontSize: 11, color: AppColors.textHint)),
                ],
              ),
            ),
            Expanded(
              flex: 2,
              child: Text(s.categoryName ?? '—',
                  style: const TextStyle(
                      fontSize: 13, color: AppColors.textSecondary),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
            ),
            SizedBox(
              width: 120,
              child: Text('₹${s.basePrice.toStringAsFixed(0)}',
                  style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      color: AppColors.textPrimary)),
            ),
            SizedBox(
              width: 118,
              child: _removing
                  ? const Center(
                      child: SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2)))
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        SizedBox(
                          width: 30,
                          height: 30,
                          child: Tooltip(
                            message: 'View details',
                            child: InkWell(
                              borderRadius: BorderRadius.circular(6),
                              onTap: () => VendorServiceDetailDialog.show(
                                  context, s.catalog),
                              child: const Icon(
                                Icons.open_in_new_rounded,
                                size: 15,
                                color: AppColors.textHint,
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(
                              Icons.delete_outline_rounded,
                              size: 17),
                          color: AppColors.textHint,
                          tooltip: 'Remove service',
                          onPressed: _handleRemove,
                          visualDensity: VisualDensity.compact,
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// My Services — parent group row (wide layout)
// Renders the parent node header + expandable children from the catalog.
// ─────────────────────────────────────────────────────────────────────────────

class _MyParentGroupRow extends ConsumerStatefulWidget {
  const _MyParentGroupRow({
    required this.service,
    required this.children,
    required this.assignedByCatalogId,
    required this.isExpanded,
    required this.onToggle,
  });

  final AssignedService service;
  final List<CatalogService> children;
  final Map<String, AssignedService> assignedByCatalogId;
  final bool isExpanded;
  final VoidCallback onToggle;

  @override
  ConsumerState<_MyParentGroupRow> createState() => _MyParentGroupRowState();
}

class _MyParentGroupRowState extends ConsumerState<_MyParentGroupRow> {
  bool _removing = false;

  Future<void> _handleRemove() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => ConfirmationDialog(
        title: 'Remove Service',
        message:
            'Remove "${widget.service.serviceName}" from your services?',
        confirmLabel: 'Remove',
        isDestructive: true,
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _removing = true);
    try {
      await ref
          .read(removeVendorServiceUseCaseProvider)
          .call(widget.service.id);
      ref.invalidate(vendorServicesProvider);
    } finally {
      if (mounted) setState(() => _removing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.service;
    final childCount = widget.children.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Parent header — always tappable; inner IconButton absorbs remove taps.
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: InkWell(
            onTap: widget.onToggle,
            child: Container(
              color: Colors.transparent,
              padding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                s.serviceName,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textPrimary,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(
                                '$childCount services',
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        AnimatedRotation(
                          turns: widget.isExpanded ? 0.5 : 0,
                          duration: const Duration(milliseconds: 200),
                          child: const Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 18,
                              color: AppColors.textHint),
                        ),
                        const SizedBox(width: 4),
                      ],
                    ),
                  ),
                  Expanded(
                    flex: 2,
                    child: Text(
                      s.categoryName ?? '—',
                      style: const TextStyle(
                          fontSize: 13, color: AppColors.textSecondary),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(
                    width: 120,
                    child: Text('—',
                        style: TextStyle(
                            fontSize: 13.5, color: AppColors.textHint)),
                  ),
                  SizedBox(
                    width: 88,
                    child: _removing
                        ? const Center(
                            child: SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2)))
                        : Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              IconButton(
                                icon: const Icon(
                                    Icons.delete_outline_rounded,
                                    size: 17),
                                color: AppColors.textHint,
                                tooltip: 'Remove service',
                                onPressed: _handleRemove,
                                visualDensity: VisualDensity.compact,
                              ),
                            ],
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
        // Expanded children — all catalog children; Edit/Delete shown when
        // the child is also individually registered in vendor_services.
        if (widget.isExpanded)
          for (final child in widget.children) ...[
            const Divider(
                height: 1,
                color: AppColors.border,
                indent: 20,
                endIndent: 20),
            _MyParentChildRow(
              child: child,
              assigned: widget.assignedByCatalogId[child.id],
            ),
          ],
      ],
    );
  }
}

class _MyParentChildRow extends ConsumerStatefulWidget {
  const _MyParentChildRow({
    required this.child,
    required this.assigned,
  });

  final CatalogService child;
  final AssignedService? assigned;

  @override
  ConsumerState<_MyParentChildRow> createState() => _MyParentChildRowState();
}

class _MyParentChildRowState extends ConsumerState<_MyParentChildRow> {
  bool _removing = false;

  Future<void> _handleRemove() async {
    final a = widget.assigned;
    if (a == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => ConfirmationDialog(
        title: 'Remove Service',
        message: 'Remove "${widget.child.name}" from your services?',
        confirmLabel: 'Remove',
        isDestructive: true,
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _removing = true);
    try {
      await ref.read(removeVendorServiceUseCaseProvider).call(a.id);
      ref.invalidate(vendorServicesProvider);
    } finally {
      if (mounted) setState(() => _removing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.child;
    return Container(
      color: AppColors.background.withAlpha(120),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: Row(
              children: [
                const SizedBox(width: 20),
                Container(
                  width: 5,
                  height: 5,
                  margin: const EdgeInsets.only(right: 8),
                  decoration: const BoxDecoration(
                    color: AppColors.textHint,
                    shape: BoxShape.circle,
                  ),
                ),
                Expanded(
                  child: Text(
                    c.name,
                    style: const TextStyle(
                        fontSize: 13, color: AppColors.textPrimary),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              c.parentName ?? '—',
              style: const TextStyle(
                  fontSize: 13, color: AppColors.textSecondary),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          SizedBox(
            width: 120,
            child: Text(
              '₹${c.basePrice.toStringAsFixed(0)}',
              style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: AppColors.textPrimary),
            ),
          ),
          SizedBox(
            width: 88,
            child: _removing
                ? const Center(
                    child: SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2)))
                : Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (widget.assigned != null)
                        IconButton(
                          icon: const Icon(Icons.delete_outline_rounded,
                              size: 17),
                          color: AppColors.textHint,
                          tooltip: 'Remove service',
                          onPressed: _handleRemove,
                          visualDensity: VisualDensity.compact,
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// My Services Wide — bulk-remove button (used on root and sub-cat headers)
// ─────────────────────────────────────────────────────────────────────────────

class _BulkRemoveButton extends ConsumerStatefulWidget {
  const _BulkRemoveButton({required this.services, required this.label});
  final List<AssignedService> services;
  final String label;

  @override
  ConsumerState<_BulkRemoveButton> createState() => _BulkRemoveButtonState();
}

class _BulkRemoveButtonState extends ConsumerState<_BulkRemoveButton> {
  bool _removing = false;

  Future<void> _handleRemove() async {
    final count = widget.services.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => ConfirmationDialog(
        title: 'Remove All Services',
        message:
            'Remove all $count service${count == 1 ? '' : 's'} from "${widget.label}"?',
        confirmLabel: 'Remove All',
        isDestructive: true,
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _removing = true);
    try {
      final useCase = ref.read(removeVendorServiceUseCaseProvider);
      for (final s in widget.services) {
        await useCase(s.id);
      }
      ref.invalidate(vendorServicesProvider);
    } finally {
      if (mounted) setState(() => _removing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_removing) {
      return const SizedBox(
        width: 20,
        height: 20,
        child: CircularProgressIndicator(
            strokeWidth: 2, color: AppColors.error),
      );
    }
    return IconButton(
      icon: const Icon(Icons.delete_sweep_rounded, size: 18),
      color: AppColors.textHint,
      tooltip: 'Remove all services in this group',
      onPressed: _handleRemove,
      visualDensity: VisualDensity.compact,
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// My Services Wide — recursive tree section (self-managing expand state)
// ─────────────────────────────────────────────────────────────────────────────

class _MyWideTreeSection extends StatefulWidget {
  const _MyWideTreeSection({
    required this.node,
    required this.catColor,
    required this.depth,
    this.isLast = false,
  });

  final _MyNode node;
  final Color catColor;
  final int depth;
  final bool isLast;

  @override
  State<_MyWideTreeSection> createState() => _MyWideTreeSectionState();
}

class _MyWideTreeSectionState extends State<_MyWideTreeSection> {
  bool _expanded = false;

  List<_MyNode> get _sortedChildren {
    final entries = widget.node.children.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return entries.map((e) => e.value).toList();
  }

  Widget _buildContent() {
    final node = widget.node;
    final children = _sortedChildren;
    final hasLeaves = node.leafServices.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (int i = 0; i < children.length; i++)
          _MyWideTreeSection(
            node: children[i],
            catColor: widget.catColor,
            depth: widget.depth + 1,
            isLast: i == children.length - 1 && !hasLeaves,
          ),
        if (hasLeaves) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              children: const [
                Expanded(flex: 3, child: _ColHeader('SERVICE NAME')),
                Expanded(flex: 2, child: _ColHeader('CATEGORY')),
                SizedBox(width: 120, child: _ColHeader('BASE PRICE')),
                SizedBox(width: 118, child: _ColHeader('')),
              ],
            ),
          ),
          const Divider(height: 1, color: AppColors.border),
          for (int i = 0; i < node.leafServices.length; i++) ...[
            _MyServiceRow(service: node.leafServices[i]),
            if (i < node.leafServices.length - 1)
              const Divider(
                  height: 1,
                  color: AppColors.border,
                  indent: 12,
                  endIndent: 12),
          ],
          const SizedBox(height: 4),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    final totalCount = node.totalCount;

    if (widget.depth == 0) {
      return Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: () => setState(() => _expanded = !_expanded),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      child: Row(
                        children: [
                          Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              color: widget.catColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Icon(_iconForCategory(node.name),
                                size: 16, color: widget.catColor),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              node.name,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ),
                          Text(
                            '$totalCount service${totalCount == 1 ? '' : 's'}',
                            style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.textSecondary),
                          ),
                          const SizedBox(width: 8),
                          AnimatedRotation(
                            turns: _expanded ? 0.5 : 0,
                            duration: const Duration(milliseconds: 200),
                            child: const Icon(
                                Icons.keyboard_arrow_down_rounded,
                                size: 18,
                                color: AppColors.textHint),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                _BulkRemoveButton(
                    services: node.allServices, label: node.name),
                const SizedBox(width: 8),
              ],
            ),
            if (_expanded) ...[
              const Divider(height: 1, color: AppColors.border),
              _buildContent(),
            ],
          ],
        ),
      );
    }

    // Depth > 0: rendered inline inside the parent card
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: InkWell(
                onTap: () => setState(() => _expanded = !_expanded),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Row(
                    children: [
                      SizedBox(width: (widget.depth - 1) * 16.0),
                      AnimatedRotation(
                        turns: _expanded ? 0.25 : 0,
                        duration: const Duration(milliseconds: 150),
                        child: const Icon(Icons.chevron_right,
                            size: 16, color: AppColors.textSecondary),
                      ),
                      const SizedBox(width: 6),
                      Icon(_iconForCategory(node.name),
                          size: 15, color: AppColors.textSecondary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          node.name,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ),
                      Text(
                        '$totalCount service${totalCount == 1 ? '' : 's'}',
                        style: const TextStyle(
                            fontSize: 11.5, color: AppColors.textSecondary),
                      ),
                      const SizedBox(width: 8),
                    ],
                  ),
                ),
              ),
            ),
            _BulkRemoveButton(services: node.allServices, label: node.name),
            const SizedBox(width: 8),
          ],
        ),
        if (_expanded) ...[
          const Divider(height: 1, color: AppColors.border),
          _buildContent(),
        ],
        if (!widget.isLast) const Divider(height: 1, color: AppColors.border),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Shared
// ─────────────────────────────────────────────────────────────────────────────

class _ColHeader extends StatelessWidget {
  const _ColHeader(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        fontSize: 10.5,
        fontWeight: FontWeight.w700,
        color: AppColors.textHint,
        letterSpacing: 0.5,
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Narrow layout — unchanged mobile UI
// ─────────────────────────────────────────────────────────────────────────────

class _NarrowTabSwitcher extends StatelessWidget {
  const _NarrowTabSwitcher(
      {required this.selected, required this.onSelect});

  final int selected;
  final void Function(int) onSelect;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: const BoxDecoration(
        color: Colors.white,
        border:
            Border(bottom: BorderSide(color: AppColors.border, width: 0.8)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            _NarrowTabBtn(
                label: 'Commissioned Services',
                isSelected: selected == 0,
                onTap: () => onSelect(0)),
            const SizedBox(width: 8),
            _NarrowTabBtn(
                label: 'My Commissioned Services',
                isSelected: selected == 1,
                onTap: () => onSelect(1)),
          ],
        ),
      ),
    );
  }
}

class _NarrowTabBtn extends StatelessWidget {
  const _NarrowTabBtn(
      {required this.label, required this.isSelected, required this.onTap});

  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? Colors.black : Colors.transparent,
          borderRadius: BorderRadius.circular(100),
          border: Border.all(
              color: isSelected ? Colors.black : AppColors.border),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: isSelected ? Colors.white : AppColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _MyServicesNarrow extends ConsumerStatefulWidget {
  const _MyServicesNarrow({
    required this.onSwitchToAllServices,
    required this.onCreateService,
    this.onBrowseAvailableServices,
    this.onAddServiceToCatalogNode,
    this.subTab = 0,
    this.customSearch = '',
  });
  final VoidCallback onSwitchToAllServices;
  final void Function(List<String> pathNames, List<String?> pathIds) onCreateService;
  final VoidCallback? onBrowseAvailableServices;
  final void Function({
    required String? sourceCatalogNodeId,
    required String? vendorNodeId,
    required String? vendorCategoryId,
    required List<String> pathNames,
  })? onAddServiceToCatalogNode;
  final int subTab;
  final String customSearch;

  @override
  ConsumerState<_MyServicesNarrow> createState() => _MyServicesNarrowState();
}

class _MyServicesNarrowState extends ConsumerState<_MyServicesNarrow> {
  @override
  Widget build(BuildContext context) {
    final _rawServicesAsync = ref.watch(vendorServicesProvider);
    final _narrowCatalogActive = ref.watch(catalogActiveProvider).valueOrNull ?? true;
    final servicesAsync = _narrowCatalogActive
        ? _rawServicesAsync
        : const AsyncData<List<AssignedService>>([]);
    final allRequests = ref.watch(myServiceRequestsProvider).valueOrNull ?? [];
    final vendorId = ref.watch(currentVendorUserProvider)?.id ?? '';
    final subEnabled = ref.watch(subscriptionEnabledProvider);
    final activeSub = ref.watch(mySubscriptionProvider).valueOrNull;
    final hasActiveSub = !subEnabled || (activeSub?.isActive == true);
    final serviceLimit = subEnabled ? activeSub?.plan?.maxCustomServices : null;
    final parentOf =
        ref.watch(catalogParentMapProvider).valueOrNull ?? const <String, String?>{};

    final customServices =
        allRequests.where((r) => r.isActiveCustomService).toList();

    final pendingActionFor = {
      // Pending price_change, slot_config, disable_request or legacy delete_service rows (via parentRequestId)
      ...allRequests
          .where((r) =>
              (r.isPriceChange ||
               r.isDeleteService ||
               r.isSlotConfig ||
               r.isDisableRequest) &&
              r.isPending)
          .map((r) => r.parentRequestId)
          .whereType<String>(),
      // Inline deletion: the service itself is pending admin review
      ...customServices.where((r) => r.isPendingDeletion).map((r) => r.id),
      // Pending new_service (cloned DODO services awaiting admin approval)
      ...allRequests.where((r) => r.isNewService && r.isPending).map((r) => r.id),
    };

    final vendorCategories =
        ref.watch(myVendorCategoriesProvider).valueOrNull ?? [];
    final catNameMap = {for (final c in vendorCategories) c.id: c.name};

    final catalogTreeNodes =
        ref.watch(catalogTreeForVendorProvider).valueOrNull ?? const [];
    final nodesById = {for (final n in catalogTreeNodes) n.id: n};

    return Column(
      children: [
        // ── Content ───────────────────────────────────────────────────────
        Expanded(
          child: IndexedStack(
            index: widget.subTab,
            children: [
              // ── 0: DODO Services ──────────────────────────────────────
              servicesAsync.when(
                loading: () =>
                    const Center(child: CircularProgressIndicator()),
                error: (e, _) => ErrorView(
                  message: e.toString(),
                  onRetry: () => ref.invalidate(vendorServicesProvider),
                ),
                data: (services) {
                  if (services.isEmpty) {
                    return EmptyStateView(
                      icon: Icons.home_repair_service_outlined,
                      title: 'No DODO services yet',
                      subtitle:
                          'Browse Commissioned Services to add catalog services you offer.',
                      actionLabel: 'Browse Commissioned Services',
                      action: widget.onSwitchToAllServices,
                    );
                  }

                  final tree = _buildMyServicesTree(services, parentOf);
                  final rootEntries = tree.children.entries.toList()
                    ..sort((a, b) {
                      if (a.key == 'Other') return 1;
                      if (b.key == 'Other') return -1;
                      return a.key.compareTo(b.key);
                    });

                  return RefreshIndicator(
                    onRefresh: () async =>
                        ref.invalidate(vendorServicesProvider),
                    child: ListView.builder(
                      padding: const EdgeInsets.symmetric(
                          vertical: 8, horizontal: 12),
                      itemCount: rootEntries.length,
                      itemBuilder: (_, i) {
                        final entry = rootEntries[i];
                        final catColor = _kCatColors[i % _kCatColors.length];
                        return _MyNarrowTreeSection(
                          node: entry.value,
                          catColor: catColor,
                          depth: 0,
                        );
                      },
                    ),
                  );
                },
              ),

              // ── 1: Custom Services ────────────────────────────────────
              vendorId.isEmpty
                  ? const SizedBox.shrink()
                  : !hasActiveSub && customServices.isEmpty
                      ? const _VcsSubscriptionGate()
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (!hasActiveSub)
                              const _VcsAdminManagedBanner(),
                            _VcsUsageBanner(
                              vendorId: vendorId,
                              limit: serviceLimit,
                            ),
                            Expanded(
                              child: VendorHierarchyTree(
                                vendorId: vendorId,
                                onAddService: ({required pathNames, required pathIds}) =>
                                    widget.onCreateService(pathNames, pathIds),
                                onBrowseAvailableServices:
                                    widget.onBrowseAvailableServices,
                                onAddServiceToCatalogNode:
                                    widget.onAddServiceToCatalogNode,
                              ),
                            ),
                          ],
                        ),

              // ── 2: Questions ──────────────────────────────────────────────
              vendorId.isEmpty
                  ? const SizedBox.shrink()
                  : _VendorQuestionsPanel(vendorId: vendorId),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildNarrowCustomServices(
    List<VendorServiceRequestModel> services,
    Set<String> pendingActionFor,
    Map<String, String> catNameMap,
    Map<String, CatalogNode> nodesById,
  ) {
    if (services.isEmpty) {
      return EmptyStateView(
        icon: Icons.tune_rounded,
        title: 'No custom services yet',
        subtitle:
            'Use "Create Service" to submit a new service for admin approval.',
      );
    }

    final filtered = widget.customSearch.isEmpty
        ? services
        : services
            .where((s) => s.serviceName
                .toLowerCase()
                .contains(widget.customSearch.toLowerCase()))
            .toList();

    if (widget.customSearch.isNotEmpty) {
      if (filtered.isEmpty) {
        return const Center(
          child: Text('No matching services',
              style: TextStyle(color: AppColors.textHint)),
        );
      }
      return RefreshIndicator(
        onRefresh: () async => ref.invalidate(myServiceRequestsProvider),
        child: ListView(
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: [
            for (int i = 0; i < filtered.length; i++) ...[
              _CustomServiceNarrowCard(
                service: filtered[i],
                hasPendingAction: pendingActionFor.contains(filtered[i].id),
              ),
              const Divider(
                  height: 1,
                  color: AppColors.border,
                  indent: 16,
                  endIndent: 16),
            ],
          ],
        ),
      );
    }

    final tree = _buildCustomServicesTree(filtered, nodesById, catNameMap);
    final rootEntries = tree.children.entries.toList()
      ..sort((a, b) {
        if (a.key == 'Uncategorized' || a.key == 'Other') return 1;
        if (b.key == 'Uncategorized' || b.key == 'Other') return -1;
        return a.key.compareTo(b.key);
      });

    return RefreshIndicator(
      onRefresh: () async => ref.invalidate(myServiceRequestsProvider),
      child: ListView.builder(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
        itemCount: rootEntries.length,
        itemBuilder: (_, i) {
          final entry = rootEntries[i];
          return _CustomNarrowTreeSection(
            node: entry.value,
            catColor: _kCatColors[i % _kCatColors.length],
            pendingActionFor: pendingActionFor,
            depth: 0,
          );
        },
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Main tab bar: Commissioned Services | My Services
// ─────────────────────────────────────────────────────────────────────────────

class _MainTabBar extends StatelessWidget {
  const _MainTabBar({
    required this.selected,
    required this.catalogActive,
    required this.commissionedCount,
    required this.myServicesCount,
    required this.onSelect,
  });

  final int selected;
  final bool catalogActive;
  final int commissionedCount;
  final int myServicesCount;
  final void Function(int) onSelect;

  Widget _tab(String label, int count, bool isSelected, VoidCallback onTap) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 14),
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border(
              bottom: BorderSide(
                color: isSelected ? AppColors.primary : Colors.transparent,
                width: 2,
              ),
            ),
          ),
          child: Text(
            count > 0 ? '$label ($count)' : label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: isSelected ? AppColors.primary : AppColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          if (catalogActive)
            _tab('Commissioned Services', commissionedCount, selected == 0, () => onSelect(0)),
          _tab('My Services', myServicesCount, selected == 1, () => onSelect(1)),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Inner tab bar shown within My Services: Services | Questions | Requests
// ─────────────────────────────────────────────────────────────────────────────

class _MyServicesInnerTabBar extends StatelessWidget {
  const _MyServicesInnerTabBar({
    required this.selected,
    required this.questionsCount,
    required this.requestsCount,
    required this.onSelect,
    this.trailing,
  });

  final int selected;
  final int questionsCount;
  final int requestsCount;
  final void Function(int) onSelect;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.background,
        border: Border(bottom: BorderSide(color: AppColors.border.withValues(alpha: 0.6))),
      ),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _SubTab(
                    label: 'Services',
                    count: 0,
                    isSelected: selected == 0,
                    onTap: () => onSelect(0),
                  ),
                  _SubTab(
                    label: 'Questions',
                    count: questionsCount,
                    isSelected: selected == 1,
                    onTap: () => onSelect(1),
                  ),
                  _SubTab(
                    label: 'Requests',
                    count: requestsCount,
                    isSelected: selected == 2,
                    onTap: () => onSelect(2),
                  ),
                ],
              ),
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

class _SubTab extends StatelessWidget {
  const _SubTab({
    required this.label,
    required this.count,
    required this.isSelected,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: isSelected ? AppColors.primary : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: Text(
          count > 0 ? '$label ($count)' : label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: isSelected ? AppColors.primary : AppColors.textSecondary,
          ),
        ),
      ),
    );
  }
}


// ─────────────────────────────────────────────────────────────────────────────
// Custom Services — category section (wide)
// ─────────────────────────────────────────────────────────────────────────────

class _CustomWideCategorySection extends StatefulWidget {
  const _CustomWideCategorySection({
    required this.categoryName,
    required this.catColor,
    required this.services,
    required this.pendingActionFor,
  });

  final String categoryName;
  final Color catColor;
  final List<VendorServiceRequestModel> services;
  final Set<String> pendingActionFor;

  @override
  State<_CustomWideCategorySection> createState() =>
      _CustomWideCategorySectionState();
}

class _CustomWideCategorySectionState
    extends State<_CustomWideCategorySection> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final count = widget.services.length;
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: widget.catColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Icon(Icons.tune_rounded,
                        size: 16, color: widget.catColor),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.categoryName,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  Text(
                    '$count service${count == 1 ? '' : 's'}',
                    style: const TextStyle(
                        fontSize: 12, color: AppColors.textSecondary),
                  ),
                  const SizedBox(width: 8),
                  AnimatedRotation(
                    turns: _expanded ? 0.5 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: const Icon(Icons.keyboard_arrow_down_rounded,
                        size: 18, color: AppColors.textHint),
                  ),
                ],
              ),
            ),
          ),
          if (_expanded) ...[
            const Divider(height: 1, color: AppColors.border),
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                children: const [
                  Expanded(flex: 3, child: _ColHeader('SERVICE NAME')),
                  SizedBox(width: 120, child: _ColHeader('PRICE')),
                  SizedBox(width: 160, child: _ColHeader('')),
                ],
              ),
            ),
            const Divider(height: 1, color: AppColors.border),
            for (int i = 0; i < widget.services.length; i++) ...[
              if (i > 0)
                const Divider(
                    height: 1,
                    color: AppColors.border,
                    indent: 12,
                    endIndent: 12),
              _CustomServiceRow(
                service: widget.services[i],
                hasPendingAction:
                    widget.pendingActionFor.contains(widget.services[i].id),
              ),
            ],
            const SizedBox(height: 4),
          ],
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Custom Services — wide tree section (recursive, mirrors _MyWideTreeSection)
// ─────────────────────────────────────────────────────────────────────────────

class _CustomWideTreeSection extends StatefulWidget {
  const _CustomWideTreeSection({
    required this.node,
    required this.catColor,
    required this.depth,
    required this.pendingActionFor,
    this.isLast = false,
  });

  final _CustomSvcNode node;
  final Color catColor;
  final int depth;
  final Set<String> pendingActionFor;
  final bool isLast;

  @override
  State<_CustomWideTreeSection> createState() => _CustomWideTreeSectionState();
}

class _CustomWideTreeSectionState extends State<_CustomWideTreeSection> {
  bool _expanded = false;

  List<_CustomSvcNode> get _sortedChildren {
    final entries = widget.node.children.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return entries.map((e) => e.value).toList();
  }

  Widget _buildContent() {
    final node = widget.node;
    final children = _sortedChildren;
    final hasLeaves = node.leafServices.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (int i = 0; i < children.length; i++)
          _CustomWideTreeSection(
            node: children[i],
            catColor: widget.catColor,
            depth: widget.depth + 1,
            pendingActionFor: widget.pendingActionFor,
            isLast: i == children.length - 1 && !hasLeaves,
          ),
        if (hasLeaves) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              children: const [
                Expanded(flex: 3, child: _ColHeader('SERVICE NAME')),
                SizedBox(width: 120, child: _ColHeader('PRICE')),
                SizedBox(width: 160, child: _ColHeader('')),
              ],
            ),
          ),
          const Divider(height: 1, color: AppColors.border),
          for (int i = 0; i < node.leafServices.length; i++) ...[
            if (i > 0)
              const Divider(
                  height: 1,
                  color: AppColors.border,
                  indent: 12,
                  endIndent: 12),
            _CustomServiceRow(
              service: node.leafServices[i],
              hasPendingAction:
                  widget.pendingActionFor.contains(node.leafServices[i].id),
            ),
          ],
          const SizedBox(height: 4),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    final totalCount = node.totalCount;

    if (widget.depth == 0) {
      return Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: () => setState(() => _expanded = !_expanded),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(
                  children: [
                    Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: widget.catColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Icon(_iconForCategory(node.name),
                          size: 16, color: widget.catColor),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        node.name,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                    Text(
                      '$totalCount service${totalCount == 1 ? '' : 's'}',
                      style: const TextStyle(
                          fontSize: 12, color: AppColors.textSecondary),
                    ),
                    const SizedBox(width: 8),
                    AnimatedRotation(
                      turns: _expanded ? 0.5 : 0,
                      duration: const Duration(milliseconds: 200),
                      child: const Icon(Icons.keyboard_arrow_down_rounded,
                          size: 18, color: AppColors.textHint),
                    ),
                  ],
                ),
              ),
            ),
            if (_expanded) ...[
              const Divider(height: 1, color: AppColors.border),
              _buildContent(),
            ],
          ],
        ),
      );
    }

    // Depth > 0: rendered inline inside parent card
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: () => setState(() => _expanded = !_expanded),
          child: Padding(
            padding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                SizedBox(width: (widget.depth - 1) * 16.0),
                AnimatedRotation(
                  turns: _expanded ? 0.25 : 0,
                  duration: const Duration(milliseconds: 150),
                  child: const Icon(Icons.chevron_right,
                      size: 16, color: AppColors.textSecondary),
                ),
                const SizedBox(width: 6),
                Icon(_iconForCategory(node.name),
                    size: 15, color: AppColors.textSecondary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    node.name,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
                Text(
                  '$totalCount service${totalCount == 1 ? '' : 's'}',
                  style: const TextStyle(
                      fontSize: 11.5, color: AppColors.textSecondary),
                ),
                const SizedBox(width: 8),
              ],
            ),
          ),
        ),
        if (_expanded) ...[
          const Divider(height: 1, color: AppColors.border),
          _buildContent(),
        ],
        if (!widget.isLast) const Divider(height: 1, color: AppColors.border),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Custom Services — category header (narrow)
// ─────────────────────────────────────────────────────────────────────────────

class _CustomNarrowCategoryHeader extends StatelessWidget {
  const _CustomNarrowCategoryHeader({
    required this.name,
    required this.color,
  });

  final String name;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Icon(Icons.tune_rounded, size: 14, color: color),
          ),
          const SizedBox(width: 10),
          Text(
            name,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Custom Service row — wide layout
// ─────────────────────────────────────────────────────────────────────────────

class _CustomServiceRow extends ConsumerStatefulWidget {
  const _CustomServiceRow({
    required this.service,
    required this.hasPendingAction,
  });
  final VendorServiceRequestModel service;
  final bool hasPendingAction;

  @override
  ConsumerState<_CustomServiceRow> createState() => _CustomServiceRowState();
}

class _CustomServiceRowState extends ConsumerState<_CustomServiceRow> {
  bool _busy = false;

  Future<void> _toggleActive() async {
    if (_busy) return;
    setState(() => _busy = true);
    final s = widget.service;
    final activate = !s.isActive;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(activate ? 'Activate Service?' : 'Deactivate Service?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              activate
                  ? 'Customers will be able to discover and book "${s.serviceName}".'
                  : 'Customers will no longer see "${s.serviceName}".',
            ),
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(ctx).pop(false),
                    child: const Text('Cancel'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: () => Navigator.of(ctx).pop(true),
                    style: activate
                        ? null
                        : FilledButton.styleFrom(
                            backgroundColor: AppColors.error,
                          ),
                    child: Text(activate ? 'Activate' : 'Deactivate'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) {
      if (mounted) setState(() => _busy = false);
      return;
    }
    if (!mounted) return;

    final vendor = ref.read(currentVendorUserProvider);
    if (vendor == null) {
      if (mounted) setState(() => _busy = false);
      return;
    }

    try {
      await ref.read(servicesDatasourceProvider).submitDisableRequest(
            vendorId: vendor.id,
            parentRequestId: s.id,
            serviceName: s.serviceName,
            targetActive: activate,
          );
      if (mounted) {
        ref.invalidate(myServiceRequestsProvider);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              activate
                  ? 'Activation request submitted for admin review.'
                  : 'Deactivation request submitted for admin review.',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.error),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _requestPriceChange() async {
    final s = widget.service;
    final vendor = ref.read(currentVendorUserProvider);
    if (vendor == null) return;

    final ds = ref.read(servicesDatasourceProvider);
    final existingMaxBookings = await ds.fetchMaxBookingsForService(s.id);
    if (!mounted) return;

    final result = await showDialog<_EditServiceResult>(
      context: context,
      builder: (_) => _EditCustomServiceDialog(service: s, existingMaxBookings: existingMaxBookings),
    );
    if (result == null || !mounted) return;

    setState(() => _busy = true);
    try {
      String? uploadedImageUrl;

      if (result.pickedImageBytes != null && result.pickedFile != null) {
        uploadedImageUrl = await ds.uploadServiceRequestImage(
          vendorId: vendor.id,
          bytes: result.pickedImageBytes!,
          mimeType: result.pickedFile!.mimeType ?? 'image/jpeg',
        );
        if (uploadedImageUrl == null || uploadedImageUrl.isEmpty) {
          throw Exception('Failed to upload image.');
        }
        await ds.updateServiceRequestImage(
          requestId: s.id,
          imageUrl: uploadedImageUrl,
        );
      }

      await ds.upsertMaxBookingsConfig(s.id, result.maxBookingsPerSlot);

      final nameChanged = result.name != s.serviceName;
      final priceChanged = result.price != s.activePrice;
      final maxBookingsChanged = result.maxBookingsPerSlot != existingMaxBookings;

      if (nameChanged || priceChanged) {
        await ds.submitPriceChangeRequest(
          vendorId: vendor.id,
          parentRequestId: s.id,
          serviceName: s.serviceName,
          newPrice: result.price,
          currentPrice: s.activePrice,
          newServiceName: nameChanged ? result.name : null,
          imageUrl: uploadedImageUrl ?? s.imageUrl,
        );
      }

      if (maxBookingsChanged) {
        await ds.submitSlotConfigRequest(
          vendorId: vendor.id,
          parentRequestId: s.id,
          serviceName: s.serviceName,
          oldMaxBookings: existingMaxBookings,
          newMaxBookings: result.maxBookingsPerSlot,
          currentPrice: s.activePrice,
        );
      }

      if (mounted) {
        ref.invalidate(myServiceRequestsProvider);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              (nameChanged || priceChanged || maxBookingsChanged)
                  ? 'Changes submitted.'
                  : uploadedImageUrl != null
                      ? 'Image updated.'
                      : 'No changes.',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.error),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showAvailabilityMenu() async {
    final s = widget.service;
    final ds = ref.read(servicesDatasourceProvider);
    final areasDs = ref.read(servingAreasDatasourceProvider);
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => VendorAvailabilityDialog(
        itemName: s.serviceName,
        isCategoryNode: false,
        fetchCurrentState: () => ds.fetchServiceAvailability(s.id),
        fetchAreas: () => areasDs.fetchActive(),
        fetchLocationRestrictions: () =>
            ds.fetchServiceLocationRestrictions(s.id),
        onSave: (status, message) async {
          await ds.updateAvailabilityStatus(
            requestId: s.id,
            status: status,
            message: message,
          );
        },
        onSaveLocationRestrictions: (areaIds) async {
          await ds.saveServiceLocationRestrictions(
            requestId: s.id,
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

  Future<void> _requestDeletion() async {
    final s = widget.service;
    final vendor = ref.read(currentVendorUserProvider);
    if (vendor == null) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => ConfirmationDialog(
        title: 'Request Service Deletion',
        message:
            'Send a deletion request for "${s.serviceName}" to admin? '
            'The service will only be removed after admin approval.',
        confirmLabel: 'Send Request',
        isDestructive: true,
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      await ref.read(servicesDatasourceProvider).requestDeletion(
            requestId: s.id,
            vendorId: vendor.id,
          );
      if (mounted) {
        ref.invalidate(myServiceRequestsProvider);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Deletion request submitted.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.error),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.service;
    final pending = widget.hasPendingAction;
    final sub = ref.watch(mySubscriptionProvider).valueOrNull;
    final canCustomPrice = sub != null && sub.isActive && (sub.plan?.allowCustomPrice ?? false);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          // Service name
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        s.serviceName,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: AppColors.textPrimary,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (pending) ...[
                      const SizedBox(width: 6),
                      const _PendingBadge(),
                    ],
                  ],
                ),
              ],
            ),
          ),
          // Price
          SizedBox(
            width: 120,
            child: Text(
              s.formattedActivePrice,
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
                color: AppColors.textPrimary,
              ),
            ),
          ),
          // Action buttons
          if (_busy)
            const SizedBox(
              width: 26, height: 26,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            )
          else
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _SvcActionBtn(
                  icon: s.isActive
                      ? Icons.toggle_on_rounded
                      : Icons.toggle_off_rounded,
                  tooltip: pending
                      ? 'Unavailable while deletion is pending'
                      : s.isActive ? 'Deactivate' : 'Activate',
                  onTap: pending ? null : _toggleActive,
                  iconColor: s.isActive
                      ? AppColors.success
                      : AppColors.textHint,
                  bgColor: s.isActive
                      ? const Color(0xFFE8F5E9)
                      : const Color(0xFFF0F0F0),
                  containerWidth: 38,
                  iconSize: 22,
                ),
                const SizedBox(width: 6),
                _SvcActionBtn(
                  icon: s.hasLocationRestriction && s.availabilityStatus == 'active'
                      ? Icons.location_on_rounded
                      : s.availabilityStatus == 'active'
                          ? Icons.check_circle_outline_rounded
                          : s.availabilityStatus == 'hidden'
                              ? Icons.visibility_off_outlined
                              : Icons.pause_circle_outline_rounded,
                  tooltip: s.hasLocationRestriction && s.availabilityStatus == 'active'
                      ? 'Location-wise Availability — click to change'
                      : 'Availability: ${s.availabilityStatus == 'active' ? 'Active' : s.availabilityStatus == 'hidden' ? 'Hidden' : 'Temp. Unavailable'}',
                  onTap: pending ? null : _showAvailabilityMenu,
                  iconColor: s.hasLocationRestriction && s.availabilityStatus == 'active'
                      ? const Color(0xFF6366F1)
                      : s.availabilityStatus == 'active'
                          ? AppColors.success
                          : s.availabilityStatus == 'hidden'
                              ? AppColors.textSecondary
                              : const Color(0xFFF59E0B),
                  bgColor: s.hasLocationRestriction && s.availabilityStatus == 'active'
                      ? const Color(0xFFEEF2FF)
                      : s.availabilityStatus == 'active'
                          ? const Color(0xFFE8F5E9)
                          : s.availabilityStatus == 'hidden'
                              ? const Color(0xFFF0F0F0)
                              : const Color(0xFFFFFBEB),
                ),
                const SizedBox(width: 6),
                _SvcActionBtn(
                  icon: Icons.schedule_rounded,
                  tooltip: pending ? 'Request pending' : 'Scheduling',
                  onTap: pending ? null : () => showDialog(
                    context: context,
                    builder: (_) => VendorServiceConfigDialog(
                      serviceId: s.id,
                      serviceName: s.serviceName,
                      initialTab: 5,
                    ),
                  ),
                  iconColor: const Color(0xFF0369A1),
                  bgColor: const Color(0xFFE0F2FE),
                ),
                const SizedBox(width: 6),
                _SvcActionBtn(
                  icon: Icons.tune_rounded,
                  tooltip: pending ? 'Request pending' : 'Configure service',
                  onTap: pending ? null : () => showDialog(
                    context: context,
                    builder: (_) => VendorServiceConfigDialog(
                      serviceId: s.id,
                      serviceName: s.serviceName,
                    ),
                  ),
                  iconColor: const Color(0xFF4F46E5),
                  bgColor: const Color(0xFFEEF0FD),
                ),
                const SizedBox(width: 6),
                _SvcActionBtn(
                  icon: Icons.edit_outlined,
                  tooltip: pending ? 'Request pending' : 'Edit service',
                  onTap: (pending || !canCustomPrice) ? null : _requestPriceChange,
                  iconColor: AppColors.textSecondary,
                  bgColor: const Color(0xFFF0F0F0),
                ),
                const SizedBox(width: 6),
                _SvcActionBtn(
                  icon: Icons.delete_outline_rounded,
                  tooltip: pending ? 'Request pending' : 'Request deletion',
                  onTap: pending ? null : _requestDeletion,
                  iconColor: AppColors.error,
                  bgColor: const Color(0xFFFEF2F2),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Custom Service card — narrow layout
// ─────────────────────────────────────────────────────────────────────────────

class _CustomServiceNarrowCard extends ConsumerStatefulWidget {
  const _CustomServiceNarrowCard({
    required this.service,
    required this.hasPendingAction,
  });
  final VendorServiceRequestModel service;
  final bool hasPendingAction;

  @override
  ConsumerState<_CustomServiceNarrowCard> createState() =>
      _CustomServiceNarrowCardState();
}

class _CustomServiceNarrowCardState
    extends ConsumerState<_CustomServiceNarrowCard> {
  bool _busy = false;

  Future<void> _toggleActive() async {
    if (_busy) return;
    setState(() => _busy = true);
    final s = widget.service;
    final activate = !s.isActive;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(activate ? 'Activate Service?' : 'Deactivate Service?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              activate
                  ? 'Customers will be able to discover and book "${s.serviceName}".'
                  : 'Customers will no longer see "${s.serviceName}".',
            ),
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(ctx).pop(false),
                    child: const Text('Cancel'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: () => Navigator.of(ctx).pop(true),
                    style: activate
                        ? null
                        : FilledButton.styleFrom(
                            backgroundColor: AppColors.error,
                          ),
                    child: Text(activate ? 'Activate' : 'Deactivate'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) {
      if (mounted) setState(() => _busy = false);
      return;
    }
    if (!mounted) return;

    final vendor = ref.read(currentVendorUserProvider);
    if (vendor == null) {
      if (mounted) setState(() => _busy = false);
      return;
    }

    try {
      await ref.read(servicesDatasourceProvider).submitDisableRequest(
            vendorId: vendor.id,
            parentRequestId: s.id,
            serviceName: s.serviceName,
            targetActive: activate,
          );
      if (mounted) {
        ref.invalidate(myServiceRequestsProvider);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              activate
                  ? 'Activation request submitted for admin review.'
                  : 'Deactivation request submitted for admin review.',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.error),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _requestPriceChange() async {
    final s = widget.service;
    final vendor = ref.read(currentVendorUserProvider);
    if (vendor == null) return;

    final ds = ref.read(servicesDatasourceProvider);
    final existingMaxBookings = await ds.fetchMaxBookingsForService(s.id);
    if (!mounted) return;

    final result = await showDialog<_EditServiceResult>(
      context: context,
      builder: (_) => _EditCustomServiceDialog(service: s, existingMaxBookings: existingMaxBookings),
    );
    if (result == null || !mounted) return;

    setState(() => _busy = true);
    try {
      String? uploadedImageUrl;

      if (result.pickedImageBytes != null && result.pickedFile != null) {
        uploadedImageUrl = await ds.uploadServiceRequestImage(
          vendorId: vendor.id,
          bytes: result.pickedImageBytes!,
          mimeType: result.pickedFile!.mimeType ?? 'image/jpeg',
        );
        if (uploadedImageUrl == null || uploadedImageUrl.isEmpty) {
          throw Exception('Failed to upload image.');
        }
        await ds.updateServiceRequestImage(
          requestId: s.id,
          imageUrl: uploadedImageUrl,
        );
      }

      await ds.upsertMaxBookingsConfig(s.id, result.maxBookingsPerSlot);

      final nameChanged = result.name != s.serviceName;
      final priceChanged = result.price != s.activePrice;
      final maxBookingsChanged = result.maxBookingsPerSlot != existingMaxBookings;

      if (nameChanged || priceChanged) {
        await ds.submitPriceChangeRequest(
          vendorId: vendor.id,
          parentRequestId: s.id,
          serviceName: s.serviceName,
          newPrice: result.price,
          currentPrice: s.activePrice,
          newServiceName: nameChanged ? result.name : null,
          imageUrl: uploadedImageUrl ?? s.imageUrl,
        );
      }

      if (maxBookingsChanged) {
        await ds.submitSlotConfigRequest(
          vendorId: vendor.id,
          parentRequestId: s.id,
          serviceName: s.serviceName,
          oldMaxBookings: existingMaxBookings,
          newMaxBookings: result.maxBookingsPerSlot,
          currentPrice: s.activePrice,
        );
      }

      if (mounted) {
        ref.invalidate(myServiceRequestsProvider);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              (nameChanged || priceChanged || maxBookingsChanged)
                  ? 'Changes submitted.'
                  : uploadedImageUrl != null
                      ? 'Image updated.'
                      : 'No changes.',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.error),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showAvailabilityMenu() async {
    final s = widget.service;
    final ds = ref.read(servicesDatasourceProvider);
    final areasDs = ref.read(servingAreasDatasourceProvider);
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => VendorAvailabilityDialog(
        itemName: s.serviceName,
        isCategoryNode: false,
        fetchCurrentState: () => ds.fetchServiceAvailability(s.id),
        fetchAreas: () => areasDs.fetchActive(),
        fetchLocationRestrictions: () =>
            ds.fetchServiceLocationRestrictions(s.id),
        onSave: (status, message) async {
          await ds.updateAvailabilityStatus(
            requestId: s.id,
            status: status,
            message: message,
          );
        },
        onSaveLocationRestrictions: (areaIds) async {
          await ds.saveServiceLocationRestrictions(
            requestId: s.id,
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

  Future<void> _requestDeletion() async {
    final s = widget.service;
    final vendor = ref.read(currentVendorUserProvider);
    if (vendor == null) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => ConfirmationDialog(
        title: 'Request Deletion',
        message:
            'Send a deletion request for "${s.serviceName}" to admin? '
            'The service will only be removed after approval.',
        confirmLabel: 'Send Request',
        isDestructive: true,
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      await ref.read(servicesDatasourceProvider).requestDeletion(
            requestId: s.id,
            vendorId: vendor.id,
          );
      if (mounted) {
        ref.invalidate(myServiceRequestsProvider);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Deletion request submitted.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.error),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.service;
    final pending = widget.hasPendingAction;
    final sub = ref.watch(mySubscriptionProvider).valueOrNull;
    final canCustomPrice = sub != null && sub.isActive && (sub.plan?.allowCustomPrice ?? false);

    final isVeryNarrow = MediaQuery.sizeOf(context).width < 460;
    final actionsWidget = _busy
        ? const SizedBox(
            width: 20, height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Wrap(
            spacing: 5,
            runSpacing: 5,
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _SvcActionBtn(
                icon: s.isActive
                    ? Icons.toggle_on_rounded
                    : Icons.toggle_off_rounded,
                tooltip: pending
                    ? 'Unavailable while deletion is pending'
                    : s.isActive ? 'Deactivate' : 'Activate',
                onTap: pending ? null : _toggleActive,
                iconColor: s.isActive
                    ? AppColors.success
                    : AppColors.textHint,
                bgColor: s.isActive
                    ? const Color(0xFFE8F5E9)
                    : const Color(0xFFF0F0F0),
                containerWidth: 34,
                containerHeight: 28,
                iconSize: 20,
              ),
              _SvcActionBtn(
                icon: s.hasLocationRestriction && s.availabilityStatus == 'active'
                    ? Icons.location_on_rounded
                    : s.availabilityStatus == 'active'
                        ? Icons.check_circle_outline_rounded
                        : s.availabilityStatus == 'hidden'
                            ? Icons.visibility_off_outlined
                            : Icons.pause_circle_outline_rounded,
                tooltip: s.hasLocationRestriction && s.availabilityStatus == 'active'
                    ? 'Location-wise Availability — click to change'
                    : 'Availability',
                onTap: pending ? null : _showAvailabilityMenu,
                iconColor: s.hasLocationRestriction && s.availabilityStatus == 'active'
                    ? const Color(0xFF6366F1)
                    : s.availabilityStatus == 'active'
                        ? AppColors.success
                        : s.availabilityStatus == 'hidden'
                            ? AppColors.textSecondary
                            : const Color(0xFFF59E0B),
                bgColor: s.hasLocationRestriction && s.availabilityStatus == 'active'
                    ? const Color(0xFFEEF2FF)
                    : s.availabilityStatus == 'active'
                        ? const Color(0xFFE8F5E9)
                        : s.availabilityStatus == 'hidden'
                            ? const Color(0xFFF0F0F0)
                            : const Color(0xFFFFFBEB),
                containerWidth: 28,
                containerHeight: 28,
                iconSize: 14,
              ),
              _SvcActionBtn(
                icon: Icons.schedule_rounded,
                tooltip: pending ? 'Request pending' : 'Scheduling',
                onTap: pending ? null : () => showDialog(
                  context: context,
                  builder: (_) => VendorServiceConfigDialog(
                    serviceId: s.id,
                    serviceName: s.serviceName,
                    initialTab: 5,
                  ),
                ),
                iconColor: const Color(0xFF0369A1),
                bgColor: const Color(0xFFE0F2FE),
                containerWidth: 28,
                containerHeight: 28,
                iconSize: 14,
              ),
              _SvcActionBtn(
                icon: Icons.tune_rounded,
                tooltip: pending ? 'Request pending' : 'Configure service',
                onTap: pending ? null : () => showDialog(
                  context: context,
                  builder: (_) => VendorServiceConfigDialog(
                    serviceId: s.id,
                    serviceName: s.serviceName,
                  ),
                ),
                iconColor: const Color(0xFF4F46E5),
                bgColor: const Color(0xFFEEF0FD),
                containerWidth: 28,
                containerHeight: 28,
                iconSize: 14,
              ),
              _SvcActionBtn(
                icon: Icons.edit_outlined,
                tooltip: pending ? 'Request pending' : 'Edit service',
                onTap: (pending || !canCustomPrice) ? null : _requestPriceChange,
                iconColor: AppColors.textSecondary,
                bgColor: const Color(0xFFF0F0F0),
                containerWidth: 28,
                containerHeight: 28,
                iconSize: 14,
              ),
              _SvcActionBtn(
                icon: Icons.delete_outline_rounded,
                tooltip: pending ? 'Request pending' : 'Request deletion',
                onTap: pending ? null : _requestDeletion,
                iconColor: AppColors.error,
                bgColor: const Color(0xFFFEF2F2),
                containerWidth: 28,
                containerHeight: 28,
                iconSize: 14,
              ),
            ],
          );

    final infoColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(
                s.serviceName,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (pending) ...[
              const SizedBox(width: 6),
              const _PendingBadge(),
            ],
          ],
        ),
        const SizedBox(height: 2),
        Text(
          s.formattedActivePrice,
          style: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w500,
            color: AppColors.textPrimary,
          ),
        ),
      ],
    );

    if (isVeryNarrow) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            infoColumn,
            const SizedBox(height: 8),
            Align(alignment: Alignment.centerRight, child: actionsWidget),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Expanded(child: infoColumn),
          const SizedBox(width: 8),
          actionsWidget,
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// My Services — parent group card (narrow layout)
// ─────────────────────────────────────────────────────────────────────────────

class _MyParentNarrowCard extends ConsumerStatefulWidget {
  const _MyParentNarrowCard({
    required this.service,
    required this.children,
    required this.assignedByCatalogId,
    required this.isExpanded,
    required this.onToggle,
    required this.onRemove,
  });

  final AssignedService service;
  final List<CatalogService> children;
  final Map<String, AssignedService> assignedByCatalogId;
  final bool isExpanded;
  final VoidCallback onToggle;
  final Future<void> Function() onRemove;

  @override
  ConsumerState<_MyParentNarrowCard> createState() =>
      _MyParentNarrowCardState();
}

class _MyParentNarrowCardState extends ConsumerState<_MyParentNarrowCard> {
  bool _removing = false;

  Future<void> _handleRemove() async {
    if (_removing) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => ConfirmationDialog(
        title: 'Remove Service',
        message:
            'Remove "${widget.service.serviceName}" from your services?',
        confirmLabel: 'Remove',
        isDestructive: true,
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _removing = true);
    try {
      await widget.onRemove();
    } finally {
      if (mounted) setState(() => _removing = false);
    }
  }

  Future<void> _removeChild(CatalogService cat, AssignedService a) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => ConfirmationDialog(
        title: 'Remove Service',
        message: 'Remove "${cat.name}" from your services?',
        confirmLabel: 'Remove',
        isDestructive: true,
      ),
    );
    if (confirmed != true || !mounted) return;
    await ref.read(removeVendorServiceUseCaseProvider).call(a.id);
    ref.invalidate(vendorServicesProvider);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.service;
    final theme = Theme.of(context);
    final childCount = widget.children.length;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Parent header — always tappable
          InkWell(
            onTap: widget.onToggle,
            borderRadius: widget.isExpanded
                ? const BorderRadius.vertical(top: Radius.circular(12))
                : BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s.serviceName,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '$childCount services',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  AnimatedRotation(
                    turns: widget.isExpanded ? 0.5 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: const Icon(Icons.keyboard_arrow_down_rounded,
                        size: 20, color: AppColors.textHint),
                  ),
                  if (_removing)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 12),
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  else
                    IconButton(
                      icon: const Icon(Icons.delete_outline_rounded),
                      color: AppColors.textHint,
                      tooltip: 'Remove service',
                      onPressed: _handleRemove,
                    ),
                ],
              ),
            ),
          ),
          // Expanded catalog children; Edit/Delete shown only when individually registered.
          if (widget.isExpanded) ...[
            const Divider(height: 1, color: AppColors.border),
            for (final child in widget.children) ...[
              if (child != widget.children.first)
                const Divider(
                    height: 1, color: AppColors.border, indent: 16),
              _NarrowChildTile(
                child: child,
                assigned: widget.assignedByCatalogId[child.id],
                onRemove: () async {
                  final a = widget.assignedByCatalogId[child.id];
                  if (a != null) await _removeChild(child, a);
                },
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _NarrowChildTile extends StatefulWidget {
  const _NarrowChildTile({
    required this.child,
    required this.assigned,
    required this.onRemove,
  });

  final CatalogService child;
  final AssignedService? assigned;
  final Future<void> Function() onRemove;

  @override
  State<_NarrowChildTile> createState() => _NarrowChildTileState();
}

class _NarrowChildTileState extends State<_NarrowChildTile> {
  bool _removing = false;

  Future<void> _handleRemove() async {
    if (_removing || widget.assigned == null) return;
    setState(() => _removing = true);
    try {
      await widget.onRemove();
    } finally {
      if (mounted) setState(() => _removing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.child;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 5,
            height: 5,
            margin: const EdgeInsets.only(right: 8, top: 2),
            decoration: const BoxDecoration(
              color: AppColors.textHint,
              shape: BoxShape.circle,
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  c.name,
                  style: const TextStyle(
                      fontSize: 13, color: AppColors.textPrimary),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  '₹${c.basePrice.toStringAsFixed(0)}',
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.primary),
                ),
              ],
            ),
          ),
          if (_removing)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 12),
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else if (widget.assigned != null)
            IconButton(
              icon: const Icon(Icons.delete_outline_rounded, size: 18),
              color: AppColors.textHint,
              tooltip: 'Remove service',
              onPressed: _handleRemove,
              visualDensity: VisualDensity.compact,
            ),
        ],
      ),
    );
  }
}

class _AllServicesNarrow extends ConsumerStatefulWidget {
  const _AllServicesNarrow({
    required this.addingIds,
    required this.bulkAddingKeys,
    required this.onAdd,
    required this.onAddAll,
  });

  final Set<String> addingIds;
  final Set<String> bulkAddingKeys;
  final Future<void> Function(CatalogService) onAdd;
  final Future<void> Function(String key, List<CatalogService> services, Set<String> assignedIds) onAddAll;

  @override
  ConsumerState<_AllServicesNarrow> createState() => _AllServicesNarrowState();
}

class _AllServicesNarrowState extends ConsumerState<_AllServicesNarrow> {
  @override
  Widget build(BuildContext context) {
    final catalogAsync = ref.watch(catalogServicesProvider);
    final assignedAsync = ref.watch(vendorServicesProvider);
    final parentOf =
        ref.watch(catalogParentMapProvider).valueOrNull ?? const <String, String?>{};

    return catalogAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => ErrorView(
          message: e.toString(),
          onRetry: () => ref.invalidate(catalogServicesProvider)),
      data: (catalog) {
        if (catalog.isEmpty) {
          return const EmptyStateView(
            icon: Icons.inventory_2_outlined,
            title: 'No services in catalog',
            subtitle: 'The admin has not added any services yet.',
          );
        }

        final assigned = assignedAsync.valueOrNull ?? [];
        final directIds = assigned.map((s) => s.serviceId).toSet();
        final assignedParentNames = assigned
            .where((s) => !s.catalog.isBookable && s.catalog.childrenCount > 0)
            .map((s) => s.catalog.name)
            .toSet();
        final assignedIds = {
          ...directIds,
          if (assignedParentNames.isNotEmpty)
            ...catalog
                .where((c) =>
                    c.parentName != null &&
                    assignedParentNames.contains(c.parentName))
                .map((c) => c.id),
        };

        final tree = _buildCatalogTree(catalog, parentOf);
        final rootEntries = tree.children.entries.toList()
          ..sort((a, b) {
            if (a.key == 'Other') return 1;
            if (b.key == 'Other') return -1;
            return a.key.compareTo(b.key);
          });

        return RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(catalogServicesProvider);
            ref.invalidate(vendorServicesProvider);
          },
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
            itemCount: rootEntries.length,
            itemBuilder: (_, i) {
              final entry = rootEntries[i];
              final catColor = _kCatColors[i % _kCatColors.length];
              return _AllNarrowTreeSection(
                node: entry.value,
                catColor: catColor,
                depth: 0,
                assignedIds: assignedIds,
                addingIds: widget.addingIds,
                bulkAddingKeys: widget.bulkAddingKeys,
                onAdd: widget.onAdd,
                onAddAll: widget.onAddAll,
              );
            },
          ),
        );
      },
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// My Services Narrow — recursive tree section (self-managing expand state)
// ─────────────────────────────────────────────────────────────────────────────

class _MyNarrowTreeSection extends ConsumerStatefulWidget {
  const _MyNarrowTreeSection({
    required this.node,
    required this.catColor,
    required this.depth,
    this.isLast = false,
  });

  final _MyNode node;
  final Color catColor;
  final int depth;
  final bool isLast;

  @override
  ConsumerState<_MyNarrowTreeSection> createState() =>
      _MyNarrowTreeSectionState();
}

class _MyNarrowTreeSectionState extends ConsumerState<_MyNarrowTreeSection> {
  bool _expanded = false;

  Future<void> _removeService(AssignedService s) async {
    await ref.read(removeVendorServiceUseCaseProvider).call(s.id);
    ref.invalidate(vendorServicesProvider);
  }

  List<_MyNode> get _sortedChildren {
    final entries = widget.node.children.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return entries.map((e) => e.value).toList();
  }

  Widget _buildContent() {
    final node = widget.node;
    final children = _sortedChildren;
    final hasLeaves = node.leafServices.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (int i = 0; i < children.length; i++)
          _MyNarrowTreeSection(
            node: children[i],
            catColor: widget.catColor,
            depth: widget.depth + 1,
            isLast: i == children.length - 1 && !hasLeaves,
          ),
        if (hasLeaves) ...[
          for (int i = 0; i < node.leafServices.length; i++) ...[
            ServiceCard(
              service: node.leafServices[i],
              onRemove: () => _removeService(node.leafServices[i]),
            ),
            if (i < node.leafServices.length - 1)
              const Divider(height: 1, color: AppColors.border),
          ],
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    final totalCount = node.totalCount;

    if (widget.depth == 0) {
      return Container(
        margin: const EdgeInsets.only(bottom: 4),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: () => setState(() => _expanded = !_expanded),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
                        child: Row(
                          children: [
                            Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: widget.catColor.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(9),
                              ),
                              child: Icon(_iconForCategory(node.name),
                                  size: 18, color: widget.catColor),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                node.name,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                            Text(
                              '$totalCount',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: widget.catColor,
                              ),
                            ),
                            const SizedBox(width: 4),
                            AnimatedRotation(
                              turns: _expanded ? 0.5 : 0.0,
                              duration: const Duration(milliseconds: 200),
                              child: const Icon(
                                  Icons.keyboard_arrow_down_rounded,
                                  size: 20,
                                  color: AppColors.textHint),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                _BulkRemoveButton(
                    services: node.allServices, label: node.name),
                const SizedBox(width: 10),
              ],
            ),
            if (_expanded) ...[
              const Divider(height: 1, color: AppColors.border),
              _buildContent(),
            ],
          ],
        ),
      );
    }

    // Depth > 0: rendered inline inside parent card
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: () => setState(() => _expanded = !_expanded),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 9, 8, 9),
                    child: Row(
                      children: [
                        SizedBox(width: (widget.depth - 1) * 12.0),
                        AnimatedRotation(
                          turns: _expanded ? 0.25 : 0.0,
                          duration: const Duration(milliseconds: 150),
                          child: const Icon(Icons.chevron_right,
                              size: 16, color: AppColors.textSecondary),
                        ),
                        const SizedBox(width: 6),
                        Icon(_iconForCategory(node.name),
                            size: 14, color: AppColors.textSecondary),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            node.name,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                        Text(
                          '$totalCount',
                          style: const TextStyle(
                              fontSize: 11.5, color: AppColors.textSecondary),
                        ),
                        const SizedBox(width: 6),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            _BulkRemoveButton(services: node.allServices, label: node.name),
            const SizedBox(width: 8),
          ],
        ),
        if (_expanded) ...[
          const Divider(height: 1, color: AppColors.border),
          _buildContent(),
        ],
        if (!widget.isLast) const Divider(height: 1, color: AppColors.border),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Custom Services Narrow — recursive tree section
// ─────────────────────────────────────────────────────────────────────────────

class _CustomNarrowTreeSection extends StatefulWidget {
  const _CustomNarrowTreeSection({
    required this.node,
    required this.catColor,
    required this.pendingActionFor,
    required this.depth,
    this.isLast = false,
  });

  final _CustomSvcNode node;
  final Color catColor;
  final Set<String> pendingActionFor;
  final int depth;
  final bool isLast;

  @override
  State<_CustomNarrowTreeSection> createState() =>
      _CustomNarrowTreeSectionState();
}

class _CustomNarrowTreeSectionState extends State<_CustomNarrowTreeSection> {
  bool _expanded = false;

  List<_CustomSvcNode> get _sortedChildren {
    final entries = widget.node.children.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return entries.map((e) => e.value).toList();
  }

  Widget _buildContent() {
    final node = widget.node;
    final children = _sortedChildren;
    final hasLeaves = node.leafServices.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (int i = 0; i < children.length; i++)
          _CustomNarrowTreeSection(
            node: children[i],
            catColor: widget.catColor,
            pendingActionFor: widget.pendingActionFor,
            depth: widget.depth + 1,
            isLast: i == children.length - 1 && !hasLeaves,
          ),
        if (hasLeaves)
          for (int i = 0; i < node.leafServices.length; i++) ...[
            _CustomServiceNarrowCard(
              service: node.leafServices[i],
              hasPendingAction:
                  widget.pendingActionFor.contains(node.leafServices[i].id),
            ),
            if (i < node.leafServices.length - 1)
              const Divider(height: 1, color: AppColors.border),
          ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    final totalCount = node.totalCount;

    if (widget.depth == 0) {
      return Container(
        margin: const EdgeInsets.only(bottom: 4),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () => setState(() => _expanded = !_expanded),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                  child: Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: widget.catColor.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Icon(Icons.tune_rounded,
                            size: 18, color: widget.catColor),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          node.name,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ),
                      Text(
                        '$totalCount',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: widget.catColor,
                        ),
                      ),
                      const SizedBox(width: 4),
                      AnimatedRotation(
                        turns: _expanded ? 0.5 : 0.0,
                        duration: const Duration(milliseconds: 200),
                        child: const Icon(Icons.keyboard_arrow_down_rounded,
                            size: 20, color: AppColors.textHint),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (_expanded) ...[
              const Divider(height: 1, color: AppColors.border),
              _buildContent(),
            ],
          ],
        ),
      );
    }

    // Depth > 0: inline nested header
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
              child: Row(
                children: [
                  SizedBox(width: (widget.depth - 1) * 12.0),
                  AnimatedRotation(
                    turns: _expanded ? 0.25 : 0.0,
                    duration: const Duration(milliseconds: 150),
                    child: const Icon(Icons.chevron_right,
                        size: 16, color: AppColors.textSecondary),
                  ),
                  const SizedBox(width: 6),
                  Icon(Icons.tune_rounded,
                      size: 14, color: AppColors.textSecondary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      node.name,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  Text(
                    '$totalCount',
                    style: const TextStyle(
                        fontSize: 11.5, color: AppColors.textSecondary),
                  ),
                  const SizedBox(width: 6),
                ],
              ),
            ),
          ),
        ),
        if (_expanded) ...[
          const Divider(height: 1, color: AppColors.border),
          _buildContent(),
        ],
        if (!widget.isLast) const Divider(height: 1, color: AppColors.border),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// All Services Narrow — recursive tree section (self-managing expand state)
// ─────────────────────────────────────────────────────────────────────────────

class _AllNarrowTreeSection extends StatefulWidget {
  const _AllNarrowTreeSection({
    required this.node,
    required this.catColor,
    required this.depth,
    required this.assignedIds,
    required this.addingIds,
    required this.bulkAddingKeys,
    required this.onAdd,
    required this.onAddAll,
    this.isLast = false,
  });

  final _CatalogNode node;
  final Color catColor;
  final int depth;
  final bool isLast;
  final Set<String> assignedIds;
  final Set<String> addingIds;
  final Set<String> bulkAddingKeys;
  final Future<void> Function(CatalogService) onAdd;
  final Future<void> Function(String key, List<CatalogService> services,
      Set<String> assignedIds) onAddAll;

  @override
  State<_AllNarrowTreeSection> createState() => _AllNarrowTreeSectionState();
}

class _AllNarrowTreeSectionState extends State<_AllNarrowTreeSection> {
  bool _expanded = false;

  List<_CatalogNode> get _sortedChildren {
    final entries = widget.node.children.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return entries.map((e) => e.value).toList();
  }

  Widget _buildContent() {
    final node = widget.node;
    final children = _sortedChildren;
    final hasLeaves = node.leafServices.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (int i = 0; i < children.length; i++)
          _AllNarrowTreeSection(
            node: children[i],
            catColor: widget.catColor,
            depth: widget.depth + 1,
            isLast: i == children.length - 1 && !hasLeaves,
            assignedIds: widget.assignedIds,
            addingIds: widget.addingIds,
            bulkAddingKeys: widget.bulkAddingKeys,
            onAdd: widget.onAdd,
            onAddAll: widget.onAddAll,
          ),
        if (hasLeaves) ...[
          for (int i = 0; i < node.leafServices.length; i++) ...[
            if (i > 0)
              const Divider(
                  height: 1,
                  color: AppColors.border,
                  indent: 16,
                  endIndent: 16),
            _NarrowCatalogTile(
              service: node.leafServices[i],
              isAdded: widget.assignedIds.contains(node.leafServices[i].id),
              isAdding: widget.addingIds.contains(node.leafServices[i].id),
              onAdd: (widget.assignedIds.contains(node.leafServices[i].id) ||
                      widget.addingIds.contains(node.leafServices[i].id))
                  ? null
                  : () => widget.onAdd(node.leafServices[i]),
            ),
          ],
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    final totalCount = node.totalCount;
    final allLeaves = node.allLeafServices;
    final bulkKey = node.name;

    if (widget.depth == 0) {
      return Container(
        margin: const EdgeInsets.only(bottom: 4),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: () => setState(() => _expanded = !_expanded),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
                        child: Row(
                          children: [
                            Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: widget.catColor.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(9),
                              ),
                              child: Icon(_iconForCategory(node.name),
                                  size: 18, color: widget.catColor),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                node.name,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                            Text(
                              '$totalCount',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: widget.catColor,
                              ),
                            ),
                            const SizedBox(width: 4),
                            AnimatedRotation(
                              turns: _expanded ? 0.5 : 0.0,
                              duration: const Duration(milliseconds: 200),
                              child: const Icon(
                                  Icons.keyboard_arrow_down_rounded,
                                  size: 20,
                                  color: AppColors.textHint),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                _AddAllButton(
                  isBusy: widget.bulkAddingKeys.contains(bulkKey),
                  addedCount: allLeaves
                      .where((s) => widget.assignedIds.contains(s.id))
                      .length,
                  totalLeafCount: allLeaves.length,
                  onTap: () =>
                      widget.onAddAll(bulkKey, allLeaves, widget.assignedIds),
                ),
                const SizedBox(width: 10),
              ],
            ),
            if (_expanded) ...[
              const Divider(height: 1, color: AppColors.border),
              _buildContent(),
            ],
          ],
        ),
      );
    }

    // Depth > 0: rendered inline inside parent card
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: () => setState(() => _expanded = !_expanded),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 9, 8, 9),
                    child: Row(
                      children: [
                        SizedBox(width: (widget.depth - 1) * 12.0),
                        AnimatedRotation(
                          turns: _expanded ? 0.25 : 0.0,
                          duration: const Duration(milliseconds: 150),
                          child: const Icon(Icons.chevron_right,
                              size: 16, color: AppColors.textSecondary),
                        ),
                        const SizedBox(width: 6),
                        Icon(_iconForCategory(node.name),
                            size: 14, color: AppColors.textSecondary),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            node.name,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                        Text(
                          '$totalCount',
                          style: const TextStyle(
                              fontSize: 11.5, color: AppColors.textSecondary),
                        ),
                        const SizedBox(width: 6),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            _AddAllButton(
              isBusy: widget.bulkAddingKeys.contains(bulkKey),
              addedCount: allLeaves
                  .where((s) => widget.assignedIds.contains(s.id))
                  .length,
              totalLeafCount: allLeaves.length,
              onTap: () =>
                  widget.onAddAll(bulkKey, allLeaves, widget.assignedIds),
            ),
            const SizedBox(width: 8),
          ],
        ),
        if (_expanded) ...[
          const Divider(height: 1, color: AppColors.border),
          _buildContent(),
        ],
        if (!widget.isLast) const Divider(height: 1, color: AppColors.border),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Compact "+ Add All" button used by both mobile and web hierarchy headers
// ─────────────────────────────────────────────────────────────────────────────

class _AddAllButton extends StatelessWidget {
  const _AddAllButton({
    required this.isBusy,
    required this.addedCount,
    required this.totalLeafCount,
    required this.onTap,
  });

  final bool isBusy;
  final int addedCount;
  final int totalLeafCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    if (isBusy) {
      return const SizedBox(
        height: 30,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 8),
          child: SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    final allAdded = totalLeafCount > 0 && addedCount >= totalLeafCount;
    final someAdded = addedCount > 0 && !allAdded;
    if (allAdded) {
      return Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 10),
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
            Text(
              'Added',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.success,
              ),
            ),
          ],
        ),
      );
    }
    return SizedBox(
      height: 30,
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          side: const BorderSide(color: AppColors.primary),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(6)),
          foregroundColor: AppColors.primary,
          textStyle:
              const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
        ),
        child: Text(someAdded ? '+ Add Remaining' : '+ Add All'),
      ),
    );
  }
}

class _NarrowCatalogTile extends StatelessWidget {
  const _NarrowCatalogTile({
    required this.service,
    required this.isAdded,
    required this.isAdding,
    this.onAdd,
  });

  final CatalogService service;
  final bool isAdded;
  final bool isAdding;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _ServiceThumb(imageUrl: service.imageUrl, name: service.name),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(service.name,
                    style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis),
                const SizedBox(height: 3),
                Row(
                  children: [
                    if (service.parentName != null) ...[
                      Flexible(
                          child: Text(service.parentName!,
                              style: const TextStyle(
                                  fontSize: 12,
                                  color: AppColors.textSecondary),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis)),
                      const _NarrowDot(),
                    ],
                    Text('₹${service.basePrice.toStringAsFixed(0)}',
                        style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textPrimary)),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          // View icon
          SizedBox(
            width: 28,
            height: 28,
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () => VendorServiceDetailDialog.show(context, service),
              child: const Icon(
                Icons.open_in_new_rounded,
                size: 15,
                color: AppColors.textHint,
              ),
            ),
          ),
          const SizedBox(width: 8),
          _buildAction(context),
        ],
      ),
    );
  }

  Future<void> _confirmAdd(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => ConfirmationDialog(
        title: 'Add Service',
        message: 'Add "${service.name}" to your services?',
        confirmLabel: 'Add Service',
      ),
    );
    if (ok == true) onAdd?.call();
  }

  Widget _buildAction(BuildContext context) {
    if (isAdding) {
      return const SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(
              strokeWidth: 2, color: AppColors.primary));
    }
    if (isAdded) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: AppColors.success.withAlpha(20),
          borderRadius: BorderRadius.circular(100),
          border: Border.all(color: AppColors.success.withAlpha(90)),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.check_rounded, size: 12, color: AppColors.success),
            SizedBox(width: 4),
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
      onTap: onAdd == null ? null : () => _confirmAdd(context),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: AppColors.primary,
          borderRadius: BorderRadius.circular(100),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.add_rounded, size: 13, color: Colors.white),
            SizedBox(width: 3),
            Text('Add',
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Colors.white)),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Service thumbnail — 44×44, used in both wide and narrow product rows
// ─────────────────────────────────────────────────────────────────────────────

class _ServiceThumb extends StatelessWidget {
  const _ServiceThumb({required this.imageUrl, required this.name});
  final String? imageUrl;
  final String name;

  IconData get _icon {
    final n = name.toLowerCase();
    if (n.contains('clean')) return Icons.cleaning_services_rounded;
    if (n.contains('ac') || n.contains('air')) return Icons.ac_unit_rounded;
    if (n.contains('plumb') || n.contains('tap')) return Icons.plumbing_rounded;
    if (n.contains('electric') || n.contains('fan')) return Icons.electrical_services_rounded;
    if (n.contains('paint')) return Icons.format_paint_rounded;
    if (n.contains('pest')) return Icons.bug_report_rounded;
    if (n.contains('carp')) return Icons.handyman_rounded;
    return Icons.home_repair_service_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final hasImage = imageUrl?.isNotEmpty == true;
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: 44,
        height: 44,
        child: hasImage
            ? Image.network(
                imageUrl!,
                fit: BoxFit.cover,
                loadingBuilder: (_, child, progress) =>
                    progress == null ? child : _placeholder(),
                errorBuilder: (_, __, ___) => _placeholder(),
              )
            : _placeholder(),
      ),
    );
  }

  Widget _placeholder() => Container(
        color: AppColors.primaryLight,
        child: Icon(_icon, size: 20, color: AppColors.primary),
      );
}

class _NarrowDot extends StatelessWidget {
  const _NarrowDot();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(horizontal: 5),
      child: SizedBox(
        width: 3,
        height: 3,
        child: DecoratedBox(
          decoration: BoxDecoration(
              color: AppColors.textHint, shape: BoxShape.circle),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Grouped Vendor Requests (Root Category -> View Dialog with All Services)
// ─────────────────────────────────────────────────────────────────────────────

final _vendorCatalogTreeMapProvider = FutureProvider.autoDispose
    .family<List<Map<String, dynamic>>, String>((ref, vendorId) async {
  if (vendorId.isEmpty) return const [];
  return ref
      .read(servicesDatasourceProvider)
      .fetchVendorCatalogTree(vendorId);
});

class _VendorRequestGroup {
  _VendorRequestGroup({
    required this.key,
    required this.rootName,
    required this.requestType,
    required this.status,
    required this.submittedAt,
    required this.requests,
  });

  final String key;
  final String rootName;
  final String requestType;
  final String status;
  DateTime submittedAt;
  final List<VendorServiceRequestModel> requests;

  int get serviceCount => requests.length;

  bool get isDeletionType =>
      requestType == 'delete_service' ||
      status == 'deleted' ||
      status == 'pending_deletion';

  bool get isPending =>
      status == 'pending' ||
      status == 'needs_catalog' ||
      status == 'pending_deletion';

  String get requestActionLabel => switch (requestType) {
        'delete_service' => 'Delete Request',
        'price_change' => 'Price Change Request',
        'edit_service' => 'Edit Proposal',
        'slot_config' => 'Slot Config Request',
        'config_change' => 'Config Change Request',
        'disable_request' => 'Availability Request',
        'calendar_override' => 'Calendar Override',
        _ => (status == 'deleted' || status == 'pending_deletion')
            ? 'Delete Request'
            : 'Addition Request',
      };

  String get statusLabel {
    if (requestType == 'delete_service') {
      return switch (status) {
        'pending' => 'Pending Delete Request',
        'completed' => 'Delete Approved',
        'rejected' => 'Delete Rejected',
        _ => 'Delete Request',
      };
    }
    if (requestType == 'new_service') {
      return switch (status) {
        'pending' => 'Pending Addition Request',
        'needs_catalog' => 'Needs Catalog',
        'completed' => 'Addition Approved',
        'rejected' => 'Addition Rejected',
        'pending_deletion' => 'Pending Delete Request',
        'deleted' => 'Deleted',
        _ => 'Pending Request',
      };
    }
    return switch (status) {
      'pending' => 'Pending Request',
      'completed' => 'Approved',
      'rejected' => 'Rejected',
      'deleted' => 'Deleted',
      _ => 'Pending',
    };
  }

  String get formattedDate {
    final d = submittedAt.toLocal();
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${d.day} ${months[d.month - 1]} ${d.year}';
  }
}

List<_VendorRequestGroup> _buildVendorRequestGroups({
  required List<VendorServiceRequestModel> all,
  required List<VendorCategoryModel> vendorCats,
  required List<CatalogNode> catalogNodes,
  required List<Map<String, dynamic>> vcnNodes,
}) {
  final byId = <String, VendorServiceRequestModel>{
    for (final r in all) r.id: r,
  };
  final catNameById = <String, String>{
    for (final c in vendorCats) c.id: c.name,
  };
  final catalogById = <String, CatalogNode>{
    for (final n in catalogNodes) n.id: n,
  };
  final vcnById = <String, Map<String, dynamic>>{
    for (final n in vcnNodes) (n['id'] as String): n,
  };

  // Parents that already have an explicit delete_service child request
  // don't need to be duplicated as a separate 'deleted' new_service row
  // in the same root group.
  final parentsWithDeleteChild = <String>{
    for (final r in all)
      if (r.isDeleteService && r.parentRequestId != null) r.parentRequestId!,
  };

  String resolveRootName(VendorServiceRequestModel r) {
    final parent =
        r.parentRequestId != null ? byId[r.parentRequestId!] : null;

    // 1. Direct or parent request_data vendor_category_name
    final reqDataCat =
        (r.requestData?['vendor_category_name'] as String?)?.trim() ??
            (parent?.requestData?['vendor_category_name'] as String?)?.trim();
    if (reqDataCat != null && reqDataCat.isNotEmpty) return reqDataCat;

    // 2. vendor_category_id lookup
    final catId = r.vendorCategoryId ?? parent?.vendorCategoryId;
    if (catId != null && catNameById.containsKey(catId)) {
      return catNameById[catId]!;
    }

    // 3. Walk vendor_catalog_nodes up to root
    String? vcnId = r.vendorNodeId ?? parent?.vendorNodeId;
    for (int i = 0; i < 20 && vcnId != null; i++) {
      final node = vcnById[vcnId];
      if (node == null) break;
      final pId = node['parent_id'] as String?;
      if (pId == null) {
        final name = (node['name'] as String?)?.trim();
        if (name != null && name.isNotEmpty) return name;
        break;
      }
      vcnId = pId;
    }

    // 4. Walk DODO catalog_nodes up to root
    String? srcId = r.sourceCatalogNodeId ?? parent?.sourceCatalogNodeId;
    for (int i = 0; i < 20 && srcId != null; i++) {
      final node = catalogById[srcId];
      if (node == null) break;
      if (node.parentId == null) {
        if (node.name.trim().isNotEmpty) return node.name.trim();
        break;
      }
      srcId = node.parentId;
    }

    return 'Custom Services';
  }

  // Include:
  // - All pending/needs_catalog/pending_deletion requests (including pending new_service additions!)
  // - All non-active historical requests (rejected, deleted, completed child requests)
  // Exclude:
  // - Active completed new_service rows (unless pending deletion)
  // - Deleted parent new_service rows that already have a delete_service child row
  final visibleRequests = all.where((r) {
    if (r.isNewService && r.isCompleted) return false;
    if (r.isNewService &&
        r.isDeleted &&
        parentsWithDeleteChild.contains(r.id)) {
      return false;
    }
    return true;
  }).toList();

  final groupsMap = <String, _VendorRequestGroup>{};
  for (final r in visibleRequests) {
    final rootName = resolveRootName(r);
    // Normalize deleted new_service rows and completed delete_service rows into clear group keys
    final effectiveType =
        (r.isNewService && (r.isDeleted || r.isPendingDeletion))
            ? 'delete_service'
            : r.requestType;
    final effectiveStatus = (r.isNewService && r.isDeleted)
        ? 'deleted'
        : (r.isNewService && r.isPendingDeletion)
            ? 'pending'
            : r.status;
    final groupKey = '$rootName|$effectiveType|$effectiveStatus';
    final submitted = r.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
    final existing = groupsMap[groupKey];
    if (existing == null) {
      groupsMap[groupKey] = _VendorRequestGroup(
        key: groupKey,
        rootName: rootName,
        requestType: effectiveType,
        status: effectiveStatus,
        submittedAt: submitted,
        requests: [r],
      );
    } else {
      existing.requests.add(r);
      if (submitted.isAfter(existing.submittedAt)) {
        existing.submittedAt = submitted;
      }
    }
  }

  final groups = groupsMap.values.toList()
    ..sort((a, b) {
      if (a.isPending != b.isPending) return a.isPending ? -1 : 1;
      return b.submittedAt.compareTo(a.submittedAt);
    });
  return groups;
}

void _showVendorRequestGroupDialog(
  BuildContext context,
  _VendorRequestGroup group,
) {
  showDialog<void>(
    context: context,
    builder: (_) => _VendorRequestGroupDetailDialog(group: group),
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// My Requests — wide layout (grouped by root category)
// ─────────────────────────────────────────────────────────────────────────────

class _MyRequestsWide extends ConsumerWidget {
  const _MyRequestsWide({required this.requestsAsync});

  final AsyncValue<List<VendorServiceRequestModel>> requestsAsync;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vendorId = ref.watch(currentVendorUserProvider)?.id ?? '';
    final vendorCats =
        ref.watch(myVendorCategoriesProvider).valueOrNull ?? const [];
    final catalogNodes =
        ref.watch(catalogTreeForVendorProvider).valueOrNull ?? const [];
    final vcnNodes = ref
            .watch(_vendorCatalogTreeMapProvider(vendorId))
            .valueOrNull ??
        const [];

    return requestsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => ErrorView(message: e.toString(), onRetry: () {}),
      data: (all) {
        final groups = _buildVendorRequestGroups(
          all: all,
          vendorCats: vendorCats,
          catalogNodes: catalogNodes,
          vcnNodes: vcnNodes,
        );
        if (groups.isEmpty) {
          return const EmptyStateView(
            icon: Icons.inbox_outlined,
            title: 'No requests yet',
            subtitle: 'Use "Available Services" or "Add Item" to submit a service request.',
          );
        }
        return ListView(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
          children: [
            Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.border),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    child: Row(children: [
                      Expanded(flex: 3, child: _ColHeader('ROOT CATEGORY')),
                      SizedBox(width: 170, child: _ColHeader('REQUEST TYPE')),
                      SizedBox(width: 120, child: _ColHeader('SERVICES')),
                      SizedBox(width: 130, child: _ColHeader('SUBMITTED')),
                      SizedBox(width: 190, child: _ColHeader('STATUS')),
                      SizedBox(width: 80, child: _ColHeader('ACTION')),
                    ]),
                  ),
                  const Divider(height: 1, color: AppColors.border),
                  for (int i = 0; i < groups.length; i++) ...[
                    _RequestGroupRow(
                      group: groups[i],
                      onView: () =>
                          _showVendorRequestGroupDialog(context, groups[i]),
                    ),
                    if (i < groups.length - 1)
                      const Divider(
                        height: 1,
                        color: AppColors.border,
                        indent: 16,
                        endIndent: 16,
                      ),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _RequestGroupRow extends StatelessWidget {
  const _RequestGroupRow({required this.group, required this.onView});
  final _VendorRequestGroup group;
  final VoidCallback onView;

  @override
  Widget build(BuildContext context) {
    final g = group;
    return InkWell(
      onTap: onView,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Expanded(
              flex: 3,
              child: Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: g.isDeletionType
                          ? AppColors.error.withAlpha(18)
                          : AppColors.primary.withAlpha(18),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      Icons.folder_rounded,
                      size: 16,
                      color: g.isDeletionType
                          ? AppColors.error
                          : AppColors.primary,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      g.rootName,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(
              width: 170,
              child: Align(
                alignment: Alignment.centerLeft,
                child: _RequestTypeBadge(
                  label: g.requestActionLabel,
                  isDestructive: g.isDeletionType,
                ),
              ),
            ),
            SizedBox(
              width: 120,
              child: Text(
                '${g.serviceCount} service${g.serviceCount == 1 ? '' : 's'}',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
            SizedBox(
              width: 130,
              child: Text(
                g.formattedDate,
                style: const TextStyle(
                    fontSize: 13, color: AppColors.textSecondary),
              ),
            ),
            SizedBox(
              width: 190,
              child: Align(
                alignment: Alignment.centerLeft,
                child: _RequestStatusBadge(
                  status: g.status,
                  customLabel: g.statusLabel,
                ),
              ),
            ),
            SizedBox(
              width: 80,
              child: Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: onView,
                  style: TextButton.styleFrom(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Text(
                    'View',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: g.isPending
                          ? AppColors.primary
                          : AppColors.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// My Requests — narrow layout (grouped by root category)
// ─────────────────────────────────────────────────────────────────────────────

class _MyRequestsNarrow extends ConsumerWidget {
  const _MyRequestsNarrow({required this.requestsAsync});

  final AsyncValue<List<VendorServiceRequestModel>> requestsAsync;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vendorId = ref.watch(currentVendorUserProvider)?.id ?? '';
    final vendorCats =
        ref.watch(myVendorCategoriesProvider).valueOrNull ?? const [];
    final catalogNodes =
        ref.watch(catalogTreeForVendorProvider).valueOrNull ?? const [];
    final vcnNodes = ref
            .watch(_vendorCatalogTreeMapProvider(vendorId))
            .valueOrNull ??
        const [];

    return requestsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => ErrorView(message: e.toString(), onRetry: () {}),
      data: (all) {
        final groups = _buildVendorRequestGroups(
          all: all,
          vendorCats: vendorCats,
          catalogNodes: catalogNodes,
          vcnNodes: vcnNodes,
        );
        if (groups.isEmpty) {
          return const EmptyStateView(
            icon: Icons.inbox_outlined,
            title: 'No requests yet',
            subtitle: 'Tap the + button in My Services to request a new service.',
          );
        }
        return RefreshIndicator(
          onRefresh: () async => ref.invalidate(myServiceRequestsProvider),
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(vertical: 8),
            itemCount: groups.length,
            separatorBuilder: (_, __) =>
                const Divider(height: 1, color: AppColors.border),
            itemBuilder: (_, i) => _NarrowRequestGroupTile(
              group: groups[i],
              onView: () =>
                  _showVendorRequestGroupDialog(context, groups[i]),
            ),
          ),
        );
      },
    );
  }
}

class _NarrowRequestGroupTile extends StatelessWidget {
  const _NarrowRequestGroupTile({required this.group, required this.onView});
  final _VendorRequestGroup group;
  final VoidCallback onView;

  @override
  Widget build(BuildContext context) {
    final g = group;
    return InkWell(
      onTap: onView,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: g.isDeletionType
                        ? AppColors.error.withAlpha(18)
                        : AppColors.primary.withAlpha(18),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(
                    Icons.folder_rounded,
                    size: 18,
                    color:
                        g.isDeletionType ? AppColors.error : AppColors.primary,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    g.rootName,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                _RequestStatusBadge(
                  status: g.status,
                  customLabel: g.statusLabel,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(left: 46),
              child: SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        _RequestTypeBadge(
                          label: g.requestActionLabel,
                          isDestructive: g.isDeletionType,
                        ),
                        Text(
                          '${g.serviceCount} service${g.serviceCount == 1 ? '' : 's'}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const _NarrowDot(),
                        Text(
                          g.formattedDate,
                          style: const TextStyle(
                              fontSize: 12, color: AppColors.textSecondary),
                        ),
                      ],
                    ),
                    Text(
                      'View',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: g.isPending
                            ? AppColors.primary
                            : AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _VendorRequestGroupDetailDialog extends ConsumerStatefulWidget {
  const _VendorRequestGroupDetailDialog({required this.group});
  final _VendorRequestGroup group;

  @override
  ConsumerState<_VendorRequestGroupDetailDialog> createState() =>
      _VendorRequestGroupDetailDialogState();
}

class _VendorRequestGroupDetailDialogState
    extends ConsumerState<_VendorRequestGroupDetailDialog> {
  final Set<String> _deletingIds = {};
  late List<VendorServiceRequestModel> _items;

  @override
  void initState() {
    super.initState();
    _items = List<VendorServiceRequestModel>.from(widget.group.requests);
  }

  Future<void> _deletePendingRequest(VendorServiceRequestModel r) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => const ConfirmationDialog(
        title: 'Cancel Pending Request',
        message: 'Are you sure you want to cancel this pending service request?',
        confirmLabel: 'Cancel Request',
        isDestructive: true,
      ),
    );
    if (confirmed != true || !mounted) return;
    final vendorId = ref.read(currentVendorUserProvider)?.id;
    if (vendorId == null || !mounted) return;
    setState(() => _deletingIds.add(r.id));
    try {
      await ref
          .read(servicesDatasourceProvider)
          .deleteServiceRequest(r.id, vendorId);
      if (!mounted) return;
      ref.invalidate(myServiceRequestsProvider);
      setState(() {
        _items.removeWhere((item) => item.id == r.id);
        _deletingIds.remove(r.id);
      });
      if (_items.isEmpty && mounted) {
        Navigator.of(context).pop();
      }
    } finally {
      if (mounted) setState(() => _deletingIds.remove(r.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.group;
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 620),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: g.isDeletionType
                          ? AppColors.error.withAlpha(18)
                          : AppColors.primary.withAlpha(18),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      Icons.folder_rounded,
                      size: 20,
                      color: g.isDeletionType
                          ? AppColors.error
                          : AppColors.primary,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                g.rootName,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            _RequestTypeBadge(
                              label: g.requestActionLabel,
                              isDestructive: g.isDeletionType,
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            _RequestStatusBadge(
                              status: g.status,
                              customLabel: g.statusLabel,
                            ),
                            Text(
                              '${_items.length} service${_items.length == 1 ? '' : 's'} · Submitted ${g.formattedDate}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: () => Navigator.of(context).pop(),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const Divider(height: 1, color: AppColors.border),
              const SizedBox(height: 8),
              // Services list inside this root category request group
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _items.length,
                  separatorBuilder: (_, __) =>
                      const Divider(height: 1, color: AppColors.border),
                  itemBuilder: (_, i) {
                    final r = _items[i];
                    final isDeleting = _deletingIds.contains(r.id);
                    return Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 4, vertical: 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  r.serviceName,
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                                if (r.isRejected &&
                                    r.rejectionReason != null &&
                                    r.rejectionReason!.isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Row(
                                    children: [
                                      const Icon(Icons.info_outline_rounded,
                                          size: 13, color: AppColors.error),
                                      const SizedBox(width: 4),
                                      Expanded(
                                        child: Text(
                                          r.rejectionReason!,
                                          style: const TextStyle(
                                            fontSize: 11.5,
                                            color: AppColors.error,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          Text(
                            r.isPriceChange
                                ? r.formattedNewPrice
                                : r.formattedActivePrice,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          if (r.isPending && r.isNewService) ...[
                            const SizedBox(width: 8),
                            isDeleting
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: AppColors.error),
                                  )
                                : IconButton(
                                    icon: const Icon(
                                        Icons.delete_outline_rounded,
                                        size: 18),
                                    color: AppColors.textHint,
                                    tooltip: 'Cancel pending request',
                                    onPressed: () => _deletePendingRequest(r),
                                    visualDensity: VisualDensity.compact,
                                  ),
                          ],
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Close'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RequestStatusBadge extends StatelessWidget {
  const _RequestStatusBadge({required this.status, this.customLabel});
  final String status;
  final String? customLabel;

  @override
  Widget build(BuildContext context) {
    final (defaultLabel, color) = switch (status) {
      'needs_catalog' => ('Needs Catalog', AppColors.primary),
      'completed' => ('Completed', AppColors.success),
      'rejected' => ('Rejected', AppColors.error),
      'pending_deletion' => ('Pending Delete Request', const Color(0xFFF59E0B)),
      'deleted' => ('Deleted', AppColors.error),
      _ => ('Pending Request', const Color(0xFFF59E0B)),
    };
    final label = customLabel ?? defaultLabel;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withAlpha(25),
        borderRadius: BorderRadius.circular(100),
        border: Border.all(color: color.withAlpha(90)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

class _RequestTypeBadge extends StatelessWidget {
  const _RequestTypeBadge({required this.label, this.isDestructive = false});
  final String label;
  final bool isDestructive;

  @override
  Widget build(BuildContext context) {
    final color = isDestructive ? AppColors.error : AppColors.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withAlpha(18),
        borderRadius: BorderRadius.circular(100),
        border: Border.all(color: color.withAlpha(60)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Create Service Request Dialog
// ─────────────────────────────────────────────────────────────────────────────

class _CreateServiceDialog extends ConsumerStatefulWidget {
  const _CreateServiceDialog({
    this.initialPathNames = const [],
    this.initialPathIds = const [],
    this.sourceCatalogNodeId,
    this.vendorNodeId,
    this.vendorCategoryId,
  });

  final List<String> initialPathNames;
  final List<String?> initialPathIds;
  final String? sourceCatalogNodeId;
  final String? vendorNodeId;
  final String? vendorCategoryId;

  bool get _hasDodoContext =>
      sourceCatalogNodeId != null || vendorNodeId != null;

  @override
  ConsumerState<_CreateServiceDialog> createState() =>
      _CreateServiceDialogState();
}

class _CreateServiceDialogState extends ConsumerState<_CreateServiceDialog> {
  final _nameCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _priceCtrl = TextEditingController();
  final _discountCtrl = TextEditingController();
  final _maxBookingsCtrl = TextEditingController(text: '1');
  final _minOrderCtrl = TextEditingController();
  final _picker = ImagePicker();
  XFile? _pickedFile;
  Uint8List? _pickedImageBytes;
  bool _submitting = false;
  String? _priceError;
  String? _discountError;

  // Pricing type: 'fixed' | 'duration_based'
  String _pricingType = 'fixed';
  // Discount for fixed pricing: 'none' | 'percentage' | 'fixed'
  String _discountType = 'none';

  // Inline hierarchy placement result
  HbPlacement? _hbPlacement;

  // Content state
  List<Map<String, dynamic>> _includedItems = [];
  List<Map<String, dynamic>> _excludedItems = [];
  List<Map<String, String>> _beforeAfterPairs = [];
  late final String _tempServiceId;

  bool _warrantyEnabled = false;
  final _warrantyDaysCtrl = TextEditingController();
  final _warrantyCoversCtrl = TextEditingController();
  final _warrantyExclusionsCtrl = TextEditingController();
  String? _warrantyError;
  final List<_PendingAttr> _pendingAttrs = [];
  final List<_PendingAttr> _durationOptions = [];

  @override
  void initState() {
    super.initState();
    _priceCtrl.addListener(_onPriceChanged);
    _discountCtrl.addListener(_onDiscountChanged);
    _tempServiceId = 'new_${DateTime.now().millisecondsSinceEpoch}';
    // Pre-confirm placement when opened from the hierarchy tree
    if (widget.initialPathNames.isNotEmpty) {
      _hbPlacement = (
        pathNames: widget.initialPathNames,
        pathIds: widget.initialPathIds,
        confirmed: true,
      );
    }
  }

  void _onPriceChanged() {
    final text = _priceCtrl.text;
    final String? error = text.isEmpty
        ? null
        : (double.tryParse(text.trim()) == null
            ? 'Price must contain numbers only.'
            : null);
    setState(() => _priceError = error);
  }

  void _onDiscountChanged() => setState(() {});

  @override
  void dispose() {
    _priceCtrl.removeListener(_onPriceChanged);
    _discountCtrl.removeListener(_onDiscountChanged);
    _nameCtrl.dispose();
    _descCtrl.dispose();
    _priceCtrl.dispose();
    _discountCtrl.dispose();
    _maxBookingsCtrl.dispose();
    _minOrderCtrl.dispose();
    _warrantyDaysCtrl.dispose();
    _warrantyCoversCtrl.dispose();
    _warrantyExclusionsCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickImage() async {
    final XFile? image = await _picker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 70,
      maxWidth: 1920,
    );
    if (image == null || !mounted) return;
    final bytes = await image.readAsBytes();
    if (bytes.length > 300 * 1024) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Image too large. Maximum size is 300 KB.'),
        ));
      }
      return;
    }
    if (mounted) {
      setState(() {
        _pickedFile = image;
        _pickedImageBytes = bytes;
      });
    }
  }

  // Creates any new nodes in _hbPlacement.pathNames that don't have IDs yet,
  // then returns the leaf node ID.
  Future<String?> _resolveVendorNodeId(
      ServicesRemoteDatasource ds, String vendorId) async {
    final placement = _hbPlacement;
    if (placement == null || !placement.confirmed || placement.pathNames.isEmpty) {
      return null;
    }
    String? parentId;
    for (int i = 0; i < placement.pathNames.length; i++) {
      final existingId = placement.pathIds[i];
      if (existingId != null) {
        parentId = existingId;
      } else {
        parentId = await ds.upsertVendorCatalogNode(
          vendorId: vendorId,
          name: placement.pathNames[i],
          parentId: parentId,
        );
      }
    }
    return parentId;
  }

  Future<void> _submit() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Name Required'),
          content: const Text('Please enter a name for your custom service.'),
          actions: [FilledButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('OK'))],
        ),
      );
      return;
    }

    if (!widget._hasDodoContext &&
        (_hbPlacement == null ||
            _hbPlacement!.pathNames.isEmpty ||
            !_hbPlacement!.confirmed)) {
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Category Required'),
          content: const Text(
              'Please set a category for your service. Enter a root category name, then tap "Place Service Here".'),
          actions: [
            FilledButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('OK'))
          ],
        ),
      );
      return;
    }

    if (_pricingType == 'duration_based') {
      if (_durationOptions.isEmpty) {
        setState(() => _priceError = 'Add at least one pricing option.');
        return;
      }
    } else {
      final priceText = _priceCtrl.text.trim();
      if (priceText.isEmpty || double.tryParse(priceText) == null) {
        setState(() => _priceError = 'Price must contain numbers only.');
        return;
      }
      final price = double.parse(priceText);
      if (_discountType != 'none') {
        final dv = double.tryParse(_discountCtrl.text.trim()) ?? 0;
        if (dv <= 0) {
          setState(() => _discountError = 'Enter a discount amount greater than zero.');
          return;
        }
        if (_discountType == 'percentage' && dv >= 100) {
          setState(() => _discountError = 'Percentage discount must be less than 100%.');
          return;
        }
        if (_discountType == 'fixed' && dv >= price) {
          setState(() => _discountError = 'Fixed discount cannot exceed the price.');
          return;
        }
      }
    }

    if (_warrantyEnabled) {
      final days = int.tryParse(_warrantyDaysCtrl.text.trim());
      if (days == null || days <= 0) {
        setState(() =>
            _warrantyError = 'Enter a valid warranty duration (days > 0).');
        return;
      }
    }
    setState(() => _warrantyError = null);

    final vendor = ref.read(currentVendorUserProvider);
    if (vendor == null) return;

    // ── Duplicate root-service check (before spinner) ──────────────────────
    final ds = ref.read(servicesDatasourceProvider);
    final nameExists = await ds.rootServiceNameExists(name, vendor.id);
    if (nameExists && mounted) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Service Already Exists'),
          content: Text(
            '"$name" already exists in the service catalog.\n\n'
            'Do you want to add it under the existing root service? '
            'You will configure your own pricing, availability, and other details independently.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style: FilledButton.styleFrom(backgroundColor: AppColors.primary),
              child: const Text('Yes, Add Service'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    setState(() => _submitting = true);
    try {
      // Enforce subscription gate + max_custom_services limit before inserting.
      final sub = ref.read(mySubscriptionProvider).valueOrNull;
      if (sub == null || !sub.isActive) {
        if (mounted) {
          showDialog<void>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Subscription Required'),
              content: const Text(
                  'An active subscription is required to create custom services. '
                  'Please subscribe or contact support.'),
              actions: [FilledButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('OK'))],
            ),
          );
        }
        return;
      }
      if (sub.plan?.isMaxCustomServicesEnabled == false) {
        if (mounted) {
          showDialog<void>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Plan Restriction'),
              content: const Text('Custom service creation is not included in your current plan.'),
              actions: [FilledButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('OK'))],
            ),
          );
        }
        return;
      }

      String? imageUrl;
      if (_pickedImageBytes != null && _pickedFile != null) {
        imageUrl = await ds.uploadServiceRequestImage(
          vendorId: vendor.id,
          bytes: _pickedImageBytes!,
          mimeType: _pickedFile!.mimeType ?? 'image/jpeg',
        );
      }

      double? price;
      String submittedDiscountType = 'none';
      double submittedDiscountValue = 0;
      List<_PendingAttr> attrsToInsert;

      if (_pricingType == 'duration_based') {
        price = _durationOptions.map((o) {
          if (o.discountType == 'percentage' && o.discountValue > 0) {
            return o.price * (1 - o.discountValue / 100);
          }
          if (o.discountType == 'flat' && o.discountValue > 0) {
            return (o.price - o.discountValue).clamp(0.0, double.infinity);
          }
          return o.price;
        }).reduce((a, b) => a < b ? a : b);
        attrsToInsert = _durationOptions;
      } else {
        final priceText = _priceCtrl.text.trim();
        price = priceText.isNotEmpty ? double.tryParse(priceText) : null;
        submittedDiscountType = _discountType;
        submittedDiscountValue = _discountType != 'none'
            ? (double.tryParse(_discountCtrl.text.trim()) ?? 0)
            : 0;
        attrsToInsert = _pendingAttrs;
      }

      final warrantyDays = _warrantyEnabled
          ? int.tryParse(_warrantyDaysCtrl.text.trim())
          : null;
      final requestId = await ds.submitServiceRequest(
        vendorId: vendor.id,
        serviceName: name,
        description: _descCtrl.text.trim().isNotEmpty
            ? _descCtrl.text.trim()
            : null,
        price: price,
        imageUrl: imageUrl,
        warrantyEnabled: _warrantyEnabled,
        warrantyDays: warrantyDays,
        warrantyCovers: _warrantyEnabled &&
                _warrantyCoversCtrl.text.trim().isNotEmpty
            ? _warrantyCoversCtrl.text.trim()
            : null,
        warrantyExclusions: _warrantyEnabled &&
                _warrantyExclusionsCtrl.text.trim().isNotEmpty
            ? _warrantyExclusionsCtrl.text.trim()
            : null,
        includedItems: _includedItems,
        excludedItems: _excludedItems,
        beforeAfterPairs: _beforeAfterPairs,
        vendorNodeId: widget.vendorNodeId ??
            (widget.sourceCatalogNodeId != null
                ? null
                : await _resolveVendorNodeId(ds, vendor.id)),
        sourceCatalogNodeId: widget.sourceCatalogNodeId,
        vendorCategoryId: widget.vendorCategoryId,
        pricingType: _pricingType,
        discountType: submittedDiscountType,
        discountValue: submittedDiscountValue,
        minimumOrderAmount: double.tryParse(_minOrderCtrl.text.trim()),
      );
      if (attrsToInsert.isNotEmpty) {
        await ds.insertServiceAttributes(
          requestId,
          attrsToInsert
              .map((a) => {
                    'name': a.name,
                    'price': a.price,
                    'discount_type': a.discountType,
                    'discount_value': a.discountValue,
                  })
              .toList(),
        );
      }

      final maxBookings = int.tryParse(_maxBookingsCtrl.text.trim()) ?? 1;
      await ds.saveMaxBookingsConfig(requestId, maxBookings);

      ref.invalidate(myServiceRequestsProvider);
      if (mounted) {
        final messenger = ScaffoldMessenger.of(context);
        Navigator.of(context).pop();
        messenger.showSnackBar(SnackBar(
          content: const Row(children: [
            Icon(Icons.check_circle_rounded, color: Colors.white, size: 16),
            SizedBox(width: 8),
            Text('Service request submitted successfully.'),
          ]),
          backgroundColor: AppColors.success,
          duration: const Duration(seconds: 3),
        ));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Failed to submit: $e'),
          backgroundColor: AppColors.error,
        ));
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _openAddAttr() {
    showDialog<_PendingAttr?>(
      context: context,
      builder: (_) => const _PendingAttrDialog(),
    ).then((attr) {
      if (attr != null && mounted) setState(() => _pendingAttrs.add(attr));
    });
  }

  void _openEditAttr(int index) {
    showDialog<_PendingAttr?>(
      context: context,
      builder: (_) => _PendingAttrDialog(existing: _pendingAttrs[index]),
    ).then((attr) {
      if (attr != null && mounted) setState(() => _pendingAttrs[index] = attr);
    });
  }

  void _openAddDurationOption() {
    showDialog<_PendingAttr?>(
      context: context,
      builder: (_) => const _PendingAttrDialog(isDuration: true),
    ).then((opt) {
      if (opt != null && mounted) setState(() => _durationOptions.add(opt));
    });
  }

  void _openEditDurationOption(int index) {
    showDialog<_PendingAttr?>(
      context: context,
      builder: (_) => _PendingAttrDialog(
          existing: _durationOptions[index], isDuration: true),
    ).then((opt) {
      if (opt != null && mounted) setState(() => _durationOptions[index] = opt);
    });
  }

  @override
  Widget build(BuildContext context) {
    final sub = ref.watch(mySubscriptionProvider).valueOrNull;
    final featureEnabled = sub?.plan?.isMaxCustomServicesEnabled ?? true;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Fixed headerâstays visible while content scrolls
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 8, 0),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Request a New Service',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20),
                    color: AppColors.textSecondary,
                    onPressed: () => Navigator.of(context).pop(),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
              const SizedBox(height: 4),
              const Text(
                'Submit a request to add a new service to the catalog.',
                style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
              if (!featureEnabled) ...[
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.error.withAlpha(18),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.error.withAlpha(80)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.block_rounded,
                              size: 15, color: AppColors.error),
                          const SizedBox(width: 6),
                          const Text(
                            'Not Included in Your Plan',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: AppColors.error,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Custom service creation is not included in your current subscription plan.',
                        style: TextStyle(
                            fontSize: 12, color: AppColors.textPrimary),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        sub?.isActive == true
                            ? 'You can switch to a plan that includes this feature when your current subscription expires.'
                            : 'Upgrade your plan to unlock custom service creation.',
                        style: const TextStyle(
                            fontSize: 12, color: AppColors.textSecondary),
                      ),
                      const SizedBox(height: 10),
                      GestureDetector(
                        onTap: () {
                          Navigator.of(context).pop();
                          context.push(RoutePaths.browsePlans);
                        },
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'View Plans',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: AppColors.primary,
                              ),
                            ),
                            SizedBox(width: 3),
                            Icon(Icons.arrow_forward_rounded,
                                size: 14, color: AppColors.primary),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (featureEnabled) ...[
              const SizedBox(height: 20),
              const Divider(height: 1),
              const SizedBox(height: 20),

              // ── 1: Service Details ────────────────────────────────────
              const _DialogSectionLabel('1. Service Details'),
              const SizedBox(height: 12),

              // Hierarchy placement
              _DialogFieldLabel('Category Hierarchy', required: true),
              const SizedBox(height: 6),
              if (widget._hasDodoContext) ...[
                // Pre-set context from DODO clone tree — read-only display.
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8F9FA),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.folder_rounded,
                          size: 15, color: AppColors.textSecondary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          widget.initialPathNames.isNotEmpty
                              ? widget.initialPathNames.join(' › ')
                              : 'DODO Catalog Service',
                          style: const TextStyle(
                            fontSize: 13,
                            color: AppColors.textPrimary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      const Icon(Icons.lock_outline_rounded,
                          size: 14, color: AppColors.textHint),
                    ],
                  ),
                ),
              ] else ...[
                InlineHierarchyBuilder(
                  vendorId: ref.read(currentVendorUserProvider)?.id ?? '',
                  datasource: ref.read(servicesDatasourceProvider),
                  onChanged: (p) => setState(() => _hbPlacement = p),
                  initialPathNames: widget.initialPathNames,
                  initialPathIds: widget.initialPathIds,
                  initiallyConfirmed: widget.initialPathNames.isNotEmpty,
                ),
              ],
              const SizedBox(height: 16),

              // Service Name
              _DialogFieldLabel('Service Name', required: true),
              const SizedBox(height: 6),
              _DialogTextField(
                controller: _nameCtrl,
                hint: 'e.g. Deep Sofa Cleaning',
              ),
              const SizedBox(height: 16),

              // Description
              _DialogFieldLabel('Description'),
              const SizedBox(height: 6),
              _DialogTextField(
                controller: _descCtrl,
                hint: 'Briefly describe the service...',
                maxLines: 3,
              ),
              const SizedBox(height: 16),

              // Pricing Type
              _DialogFieldLabel('Pricing Type', required: true),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      onTap: () => setState(() {
                        _pricingType = 'fixed';
                        _priceError = null;
                        _discountError = null;
                      }),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        decoration: BoxDecoration(
                          color: _pricingType == 'fixed'
                              ? AppColors.primary
                              : const Color(0xFFF7FAFC),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: _pricingType == 'fixed'
                                ? AppColors.primary
                                : const Color(0xFFCBD5E0),
                          ),
                        ),
                        child: Column(
                          children: [
                            Icon(
                              Icons.currency_rupee_rounded,
                              size: 18,
                              color: _pricingType == 'fixed'
                                  ? Colors.white
                                  : AppColors.textSecondary,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Fixed Price',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: _pricingType == 'fixed'
                                    ? Colors.white
                                    : AppColors.textPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: GestureDetector(
                      onTap: () => setState(() {
                        _pricingType = 'duration_based';
                        _priceError = null;
                        _discountError = null;
                      }),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        decoration: BoxDecoration(
                          color: _pricingType == 'duration_based'
                              ? AppColors.primary
                              : const Color(0xFFF7FAFC),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: _pricingType == 'duration_based'
                                ? AppColors.primary
                                : const Color(0xFFCBD5E0),
                          ),
                        ),
                        child: Column(
                          children: [
                            Icon(
                              Icons.timer_outlined,
                              size: 18,
                              color: _pricingType == 'duration_based'
                                  ? Colors.white
                                  : AppColors.textSecondary,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Duration-Based',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: _pricingType == 'duration_based'
                                    ? Colors.white
                                    : AppColors.textPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Price fields (conditional)
              if (_pricingType == 'fixed') ...[
                _DialogFieldLabel('Price', required: true),
                const SizedBox(height: 6),
                _DialogTextField(
                  controller: _priceCtrl,
                  hint: '0',
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  prefixText: '₹ ',
                ),
                if (_priceError != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    _priceError!,
                    style: const TextStyle(fontSize: 11.5, color: AppColors.error),
                  ),
                ],
                const SizedBox(height: 12),
                // Discount section
                const Text(
                  'DISCOUNT (OPTIONAL)',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textSecondary,
                    letterSpacing: 0.8,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    for (final (type, label) in [
                      ('none', 'No Discount'),
                      ('percentage', '% Off'),
                      ('fixed', '₹ Off'),
                    ]) ...[
                      Expanded(
                        child: GestureDetector(
                          onTap: () => setState(() {
                            _discountType = type;
                            _discountError = null;
                            if (type == 'none') _discountCtrl.clear();
                          }),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            decoration: BoxDecoration(
                              color: _discountType == type
                                  ? AppColors.primary
                                  : const Color(0xFFF7FAFC),
                              borderRadius: BorderRadius.circular(7),
                              border: Border.all(
                                color: _discountType == type
                                    ? AppColors.primary
                                    : const Color(0xFFCBD5E0),
                              ),
                            ),
                            child: Center(
                              child: Text(
                                label,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: _discountType == type
                                      ? Colors.white
                                      : AppColors.textPrimary,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (type != 'fixed') const SizedBox(width: 6),
                    ],
                  ],
                ),
                if (_discountType != 'none') ...[
                  const SizedBox(height: 10),
                  _DialogTextField(
                    controller: _discountCtrl,
                    hint: '0',
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    prefixText: _discountType == 'fixed' ? '₹ ' : null,
                    suffixText: _discountType == 'percentage' ? '%' : null,
                  ),
                  Builder(builder: (context) {
                    final basePrice = double.tryParse(_priceCtrl.text.trim()) ?? 0;
                    final dv = double.tryParse(_discountCtrl.text.trim()) ?? 0;
                    if (basePrice <= 0 || dv <= 0) return const SizedBox.shrink();
                    final double finalPrice;
                    final String badge;
                    if (_discountType == 'percentage') {
                      finalPrice = basePrice * (1 - dv / 100);
                      badge = '${dv.toStringAsFixed(0)}% off';
                    } else {
                      finalPrice = (basePrice - dv).clamp(0.0, double.infinity);
                      badge = '₹${dv.toStringAsFixed(0)} off';
                    }
                    return Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: AppColors.success.withAlpha(18),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: AppColors.success.withAlpha(60)),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '₹${basePrice.toStringAsFixed(0)}',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: AppColors.textSecondary,
                                    decoration: TextDecoration.lineThrough,
                                    decorationColor: AppColors.textSecondary,
                                  ),
                                ),
                                Text(
                                  badge,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: AppColors.success,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                            Text(
                              '₹${finalPrice.toStringAsFixed(0)}',
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: AppColors.success,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                ],
                if (_discountError != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    _discountError!,
                    style: const TextStyle(fontSize: 11.5, color: AppColors.error),
                  ),
                ],
              ] else ...[
                // Duration-based: list of pricing options
                if (_durationOptions.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      'Add duration + price options below (e.g. "60 min – ₹500").',
                      style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                    ),
                  ),
                if (_priceError != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(
                      _priceError!,
                      style: const TextStyle(fontSize: 11.5, color: AppColors.error),
                    ),
                  ),
                ..._durationOptions.asMap().entries.map((entry) {
                  final i = entry.key;
                  final opt = entry.value;
                  return _PendingAttrRow(
                    attr: opt,
                    onEdit: () => _openEditDurationOption(i),
                    onDelete: () => setState(() => _durationOptions.removeAt(i)),
                  );
                }),
                if (_durationOptions.isNotEmpty) const SizedBox(height: 4),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _openAddDurationOption,
                    icon: const Icon(Icons.add_rounded, size: 15),
                    label: const Text('Add Duration Option'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.primary,
                      side: const BorderSide(color: AppColors.primary),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),

              // Image
              _DialogFieldLabel('Service Image'),
              const SizedBox(height: 6),
              _DialogImagePicker(
                pickedBytes: _pickedImageBytes,
                onTap: _pickImage,
              ),
              const SizedBox(height: 16),
              _DialogFieldLabel('Max Bookings Per Slot', required: true),
              const SizedBox(height: 6),
              TextField(
                controller: _maxBookingsCtrl,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(
                  hintText: 'e.g. 1',
                  helperText: 'How many customers can book this slot at the same time.',
                  helperStyle: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: AppColors.border, width: 0.8)),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: AppColors.border, width: 0.8)),
                  focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: AppColors.primary, width: 1.4)),
                ),
              ),
              const SizedBox(height: 16),
              _DialogFieldLabel('Minimum Order Amount'),
              const SizedBox(height: 6),
              TextField(
                controller: _minOrderCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d*'))],
                decoration: InputDecoration(
                  hintText: 'e.g. 500',
                  prefixText: '₹ ',
                  helperText: 'Leave blank for no minimum. Customer must meet this amount to book.',
                  helperStyle: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: AppColors.border, width: 0.8)),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: AppColors.border, width: 0.8)),
                  focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: AppColors.primary, width: 1.4)),
                ),
              ),
              const SizedBox(height: 20),
              const Divider(height: 1),
              const SizedBox(height: 20),

              // ── 2: Content ────────────────────────────────────────────
              const _DialogSectionLabel('2. Content'),
              const SizedBox(height: 4),
              const Text(
                "Define what's included, excluded, and before/after photos.",
                style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 16),
              ServiceSectionHeader(
                icon: Icons.check_circle_outline_rounded,
                label: "What's Included",
                color: AppColors.success,
              ),
              const SizedBox(height: 10),
              ServiceEditableItemList(
                items: _includedItems,
                onChanged: (v) => setState(() => _includedItems = v),
                addLabel: 'Add included item',
                vendorId: ref.read(currentVendorUserProvider)?.id ?? '',
              ),
              const SizedBox(height: 20),
              ServiceSectionHeader(
                icon: Icons.cancel_outlined,
                label: "What's Excluded",
                color: AppColors.error,
              ),
              const SizedBox(height: 10),
              ServiceEditableItemList(
                items: _excludedItems,
                onChanged: (v) => setState(() => _excludedItems = v),
                addLabel: 'Add excluded item',
                vendorId: ref.read(currentVendorUserProvider)?.id ?? '',
              ),
              const SizedBox(height: 20),
              ServiceSectionHeader(
                icon: Icons.compare_rounded,
                label: 'Before & After',
                color: AppColors.accent,
              ),
              const SizedBox(height: 10),
              ServiceBeforeAfterEditor(
                pairs: _beforeAfterPairs,
                vendorId: ref.read(currentVendorUserProvider)?.id ?? '',
                onChanged: (v) => setState(() => _beforeAfterPairs = v),
              ),
              const SizedBox(height: 20),
              const Divider(height: 1),
              const SizedBox(height: 20),

              // ── 3: Warranty Coverage ──────────────────────────────────
              const _DialogSectionLabel('3. Warranty Coverage'),
              const SizedBox(height: 8),
              SwitchListTile(
                value: _warrantyEnabled,
                onChanged: (v) => setState(() {
                  _warrantyEnabled = v;
                  if (!v) {
                    _warrantyDaysCtrl.clear();
                    _warrantyCoversCtrl.clear();
                    _warrantyExclusionsCtrl.clear();
                    _warrantyError = null;
                  }
                }),
                title: const Text(
                  'Enable Warranty',
                  style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary),
                ),
                subtitle: const Text(
                  'Offer a warranty on this service',
                  style: TextStyle(
                      fontSize: 12, color: AppColors.textSecondary),
                ),
                activeThumbColor: AppColors.success,
                contentPadding: EdgeInsets.zero,
                dense: true,
              ),
              if (_warrantyEnabled) ...[
                const SizedBox(height: 12),
                _DialogFieldLabel('Warranty Duration (Days)', required: true),
                const SizedBox(height: 6),
                _DialogTextField(
                  controller: _warrantyDaysCtrl,
                  hint: 'e.g. 30',
                  keyboardType: TextInputType.number,
                ),
                const SizedBox(height: 12),
                _DialogFieldLabel('Warranty Covers'),
                const SizedBox(height: 6),
                _DialogTextField(
                  controller: _warrantyCoversCtrl,
                  hint: 'One item per line...',
                  maxLines: 3,
                ),
                const SizedBox(height: 12),
                _DialogFieldLabel('Warranty Does Not Cover'),
                const SizedBox(height: 6),
                _DialogTextField(
                  controller: _warrantyExclusionsCtrl,
                  hint: 'One item per line...',
                  maxLines: 3,
                ),
              ],
              if (_warrantyError != null) ...[
                const SizedBox(height: 4),
                Text(
                  _warrantyError!,
                  style: const TextStyle(
                      fontSize: 11.5, color: AppColors.error),
                ),
              ],
              if (_pricingType == 'fixed') ...[
              const SizedBox(height: 20),
              const Divider(height: 1),
              const SizedBox(height: 20),

              // ── 4: Attributes / Variants ──────────────────────────────
              const _DialogSectionLabel('4. Attributes / Variants'),
              const SizedBox(height: 4),
              const Text(
                'Define pricing variants for this service (e.g. "1 AC – ₹800").',
                style: TextStyle(
                    fontSize: 12, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 12),
              ..._pendingAttrs.asMap().entries.map((entry) {
                final i = entry.key;
                final attr = entry.value;
                return _PendingAttrRow(
                  attr: attr,
                  onEdit: () => _openEditAttr(i),
                  onDelete: () => setState(() => _pendingAttrs.removeAt(i)),
                );
              }),
              if (_pendingAttrs.isNotEmpty) const SizedBox(height: 4),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _openAddAttr,
                  icon: const Icon(Icons.add_rounded, size: 15),
                  label: const Text('Add Entry'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.primary,
                    side: const BorderSide(color: AppColors.primary),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    textStyle: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w500),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              ),
              ],
              const SizedBox(height: 24),

              // Actions
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      style: OutlinedButton.styleFrom(
                        fixedSize: const Size.fromHeight(44),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8)),
                      ),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: (_submitting || !featureEnabled) ? null : _submit,
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        fixedSize: const Size.fromHeight(44),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8)),
                      ),
                      child: _submitting
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white),
                            )
                          : const Text('Send Request'),
                    ),
                  ),
                ],
              ),
              ] else ...[
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: OutlinedButton.styleFrom(
                      fixedSize: const Size.fromHeight(44),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8)),
                    ),
                    child: const Text('Close'),
                  ),
                ),
              ],
            ],
          ),
        ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DialogFieldLabel extends StatelessWidget {
  const _DialogFieldLabel(this.label, {this.required = false});
  final String label;
  final bool required;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: AppColors.textPrimary,
          ),
        ),
        if (required)
          const Text(
            ' *',
            style: TextStyle(fontSize: 12.5, color: AppColors.error),
          ),
      ],
    );
  }
}

class _DialogTextField extends StatelessWidget {
  const _DialogTextField({
    required this.controller,
    required this.hint,
    this.maxLines = 1,
    this.keyboardType,
    this.prefixText,
    this.suffixText,
  });
  final TextEditingController controller;
  final String hint;
  final int maxLines;
  final TextInputType? keyboardType;
  final String? prefixText;
  final String? suffixText;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      maxLines: maxLines,
      keyboardType: keyboardType,
      style: const TextStyle(fontSize: 13, color: AppColors.textPrimary),
      decoration: InputDecoration(
        hintText: hint,
        prefixText: prefixText,
        suffixText: suffixText,
        hintStyle:
            const TextStyle(fontSize: 13, color: AppColors.textHint),
        filled: true,
        fillColor: AppColors.background,
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppColors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppColors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppColors.primary),
        ),
      ),
    );
  }
}

class _EditServiceResult {
  const _EditServiceResult({
    required this.name,
    required this.price,
    required this.maxBookingsPerSlot,
    this.pickedFile,
    this.pickedImageBytes,
  });

  final String name;
  final double price;
  final int maxBookingsPerSlot;
  final XFile? pickedFile;
  final Uint8List? pickedImageBytes;
}

class _EditCustomServiceDialog extends StatefulWidget {
  const _EditCustomServiceDialog({required this.service, this.existingMaxBookings = 1});
  final VendorServiceRequestModel service;
  final int existingMaxBookings;

  @override
  State<_EditCustomServiceDialog> createState() =>
      _EditCustomServiceDialogState();
}

class _EditCustomServiceDialogState extends State<_EditCustomServiceDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _priceCtrl;
  late final TextEditingController _maxBookingsCtrl;
  final _picker = ImagePicker();
  XFile? _pickedFile;
  Uint8List? _pickedImageBytes;
  String? _nameError;
  String? _priceError;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.service.serviceName);
    _priceCtrl = TextEditingController(
      text: widget.service.activePrice != null
          ? widget.service.activePrice!.toStringAsFixed(0)
          : '',
    );
    _maxBookingsCtrl = TextEditingController(
      text: widget.existingMaxBookings.toString(),
    );
    _nameCtrl.addListener(_onChanged);
    _priceCtrl.addListener(_onChanged);
    _maxBookingsCtrl.addListener(_onChanged);
  }

  void _onChanged() => setState(() {});

  bool get _hasChanges {
    final nameChanged = _nameCtrl.text.trim() != widget.service.serviceName;
    final originalPrice = widget.service.activePrice != null
        ? widget.service.activePrice!.toStringAsFixed(0)
        : '';
    final priceChanged = _priceCtrl.text.trim() != originalPrice;
    final maxChanged =
        _maxBookingsCtrl.text.trim() != widget.existingMaxBookings.toString();
    return nameChanged || priceChanged || maxChanged || _pickedFile != null;
  }

  @override
  void dispose() {
    _nameCtrl.removeListener(_onChanged);
    _priceCtrl.removeListener(_onChanged);
    _maxBookingsCtrl.removeListener(_onChanged);
    _nameCtrl.dispose();
    _priceCtrl.dispose();
    _maxBookingsCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickImage() async {
    final XFile? image = await _picker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 70,
      maxWidth: 1920,
    );
    if (image == null || !mounted) return;
    final bytes = await image.readAsBytes();
    if (bytes.length > 300 * 1024) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Image too large. Maximum size is 300 KB.'),
        ));
      }
      return;
    }
    if (mounted) {
      setState(() {
        _pickedFile = image;
        _pickedImageBytes = bytes;
      });
    }
  }

  void _submit() {
    final newName = _nameCtrl.text.trim();
    final newPriceStr = _priceCtrl.text.trim();
    final newPrice = double.tryParse(newPriceStr);
    final maxBookings = int.tryParse(_maxBookingsCtrl.text.trim());

    String? nameErr;
    String? priceErr;
    if (newName.isEmpty) {
      nameErr = 'Service name cannot be empty.';
    }
    if (newPrice == null || newPrice <= 0) {
      priceErr = 'Please enter a valid price greater than zero.';
    }
    if (nameErr != null || priceErr != null) {
      setState(() {
        _nameError = nameErr;
        _priceError = priceErr;
      });
      return;
    }

    Navigator.of(context).pop(
      _EditServiceResult(
        name: newName,
        price: newPrice!,
        maxBookingsPerSlot: (maxBookings != null && maxBookings > 0) ? maxBookings : 1,
        pickedFile: _pickedFile,
        pickedImageBytes: _pickedImageBytes,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Edit Service'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _nameCtrl,
                textCapitalization: TextCapitalization.words,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: 'Service Name',
                  errorText: _nameError,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _priceCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Price (₹)',
                  prefixText: '₹ ',
                  errorText: _priceError,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _maxBookingsCtrl,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(
                  labelText: 'Max Bookings Per Slot',
                  hintText: 'e.g. 1',
                  helperText: 'How many customers can book this slot at the same time.',
                  helperStyle: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
                ),
              ),
              const SizedBox(height: 16),
              const _DialogFieldLabel('Service Image'),
              const SizedBox(height: 6),
              _DialogImagePicker(
                pickedBytes: _pickedImageBytes,
                existingImageUrl: widget.service.imageUrl,
                onTap: _pickImage,
              ),
            ],
          ),
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
      actions: [
        Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 44,
                child: OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.textSecondary,
                    side: const BorderSide(color: AppColors.border),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  child: const Text('Cancel'),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: SizedBox(
                height: 44,
                child: FilledButton(
                  onPressed: _hasChanges ? _submit : null,
                  style: FilledButton.styleFrom(
                    minimumSize: Size.zero,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  child: const Text('Send Request'),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _DialogImagePicker extends StatelessWidget {
  const _DialogImagePicker({
    required this.pickedBytes,
    required this.onTap,
    this.existingImageUrl,
  });
  final Uint8List? pickedBytes;
  final VoidCallback onTap;
  final String? existingImageUrl;

  @override
  Widget build(BuildContext context) {
    if (pickedBytes != null) {
      return Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.memory(
              pickedBytes!,
              width: 72,
              height: 72,
              fit: BoxFit.cover,
            ),
          ),
          const SizedBox(width: 12),
          OutlinedButton.icon(
            onPressed: onTap,
            icon: const Icon(Icons.swap_horiz_rounded, size: 16),
            label: const Text('Change'),
            style: OutlinedButton.styleFrom(
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
            ),
          ),
        ],
      );
    }
    if (existingImageUrl != null && existingImageUrl!.isNotEmpty) {
      return Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.network(
              existingImageUrl!,
              width: 72,
              height: 72,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: AppColors.background,
                  border: Border.all(color: AppColors.border),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.broken_image_outlined,
                  color: AppColors.textSecondary,
                  size: 24,
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          OutlinedButton.icon(
            onPressed: onTap,
            icon: const Icon(Icons.swap_horiz_rounded, size: 16),
            label: const Text('Change'),
            style: OutlinedButton.styleFrom(
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
            ),
          ),
        ],
      );
    }
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: double.infinity,
          height: 72,
          decoration: BoxDecoration(
            color: AppColors.background,
            border: Border.all(color: AppColors.border),
            borderRadius: BorderRadius.circular(8),
          ),
          child: const Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.add_photo_alternate_outlined,
                  size: 20, color: AppColors.textSecondary),
              SizedBox(width: 8),
              Text(
                'Select Image',
                style: TextStyle(
                    fontSize: 13, color: AppColors.textSecondary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Vendor Questions Panel — shows customer questions for vendor's custom services
// ─────────────────────────────────────────────────────────────────────────────

class _VendorQuestionsPanel extends ConsumerStatefulWidget {
  const _VendorQuestionsPanel({required this.vendorId});
  final String vendorId;

  @override
  ConsumerState<_VendorQuestionsPanel> createState() =>
      _VendorQuestionsPanelState();
}

class _VendorQuestionsPanelState
    extends ConsumerState<_VendorQuestionsPanel> {
  @override
  Widget build(BuildContext context) {
    final questionsAsync =
        ref.watch(vendorQuestionsNotifierProvider(widget.vendorId));
    final notifier =
        ref.read(vendorQuestionsNotifierProvider(widget.vendorId).notifier);

    return questionsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline_rounded,
                color: AppColors.textSecondary, size: 40),
            const SizedBox(height: 12),
            const Text('Failed to load questions',
                style: TextStyle(color: AppColors.textSecondary)),
            const SizedBox(height: 8),
            TextButton(
              onPressed: notifier.refresh,
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
      data: (questions) {
        if (questions.isEmpty) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.help_outline_rounded,
                      size: 52, color: AppColors.textSecondary),
                  SizedBox(height: 12),
                  Text(
                    'No customer questions yet',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  SizedBox(height: 6),
                  Text(
                    'Questions from customers about your custom services will appear here.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 13, color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
          );
        }
        return RefreshIndicator(
          onRefresh: notifier.refresh,
          child: ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: questions.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (ctx, i) => _VendorQuestionTile(
              question: questions[i],
              onAnswer: () => _openAnswerSheet(ctx, notifier, questions[i]),
            ),
          ),
        );
      },
    );
  }

  Future<void> _openAnswerSheet(
    BuildContext context,
    VendorQuestionsNotifier notifier,
    CustomerQuestionModel question,
  ) async {
    final confirmed = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _VendorAnswerSheet(question: question),
    );
    if (confirmed != null && confirmed.isNotEmpty) {
      try {
        await notifier.answerQuestion(
            questionId: question.id, answer: confirmed);
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Answer published.'),
              backgroundColor: AppColors.success,
              duration: Duration(seconds: 2),
            ),
          );
        }
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Failed to publish: $e'),
              backgroundColor: AppColors.error,
            ),
          );
        }
      }
    }
  }
}

class _VendorQuestionTile extends StatelessWidget {
  const _VendorQuestionTile({
    required this.question,
    required this.onAnswer,
  });

  final CustomerQuestionModel question;
  final VoidCallback onAnswer;

  @override
  Widget build(BuildContext context) {
    final isPending = question.isPending;
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isPending
              ? const Color(0xFFF59E0B).withValues(alpha: 0.5)
              : AppColors.border,
        ),
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                isPending
                    ? Icons.help_outline_rounded
                    : Icons.check_circle_outline_rounded,
                size: 16,
                color: isPending
                    ? const Color(0xFFF59E0B)
                    : AppColors.success,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      question.question,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    if (question.customerName != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        'from ${question.customerName}',
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (isPending)
                GestureDetector(
                  onTap: onAnswer,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Text(
                      'Answer',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.primary,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          if (question.isAnswered && question.answer != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFF0FAF4),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                    color: AppColors.success.withValues(alpha: 0.3)),
              ),
              child: Text(
                question.answer!,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                  height: 1.5,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _VendorAnswerSheet extends StatefulWidget {
  const _VendorAnswerSheet({required this.question});

  final CustomerQuestionModel question;

  @override
  State<_VendorAnswerSheet> createState() => _VendorAnswerSheetState();
}

class _VendorAnswerSheetState extends State<_VendorAnswerSheet> {
  late final TextEditingController _ctrl;
  String? _error;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.question.answer ?? '');
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return Container(
      padding: EdgeInsets.fromLTRB(20, 24, 20, 24 + bottom),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Answer Question',
            style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.background,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              widget.question.question,
              style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: AppColors.textPrimary),
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _ctrl,
            maxLines: 4,
            autofocus: true,
            decoration: InputDecoration(
              hintText: 'Write your answer here…',
              hintStyle: const TextStyle(color: AppColors.textHint),
              border:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: AppColors.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: AppColors.primary),
              ),
              contentPadding: const EdgeInsets.all(12),
              errorText: _error,
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _submit,
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.primary,
                minimumSize: const Size.fromHeight(48),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
              ),
              child: const Text('Publish Answer',
                  style: TextStyle(fontWeight: FontWeight.w600)),
            ),
          ),
        ],
      ),
    );
  }

  void _submit() {
    final answer = _ctrl.text.trim();
    if (answer.isEmpty) {
      setState(() => _error = 'Please enter your answer.');
      return;
    }
    Navigator.of(context).pop(answer);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Section label (Create Service dialog)
// ─────────────────────────────────────────────────────────────────────────────

class _DialogSectionLabel extends StatelessWidget {
  const _DialogSectionLabel(this.title);
  final String title;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 3,
          height: 14,
          decoration: BoxDecoration(
            color: AppColors.primary,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          title,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Pending attribute model & row (Create Service dialog)
// ─────────────────────────────────────────────────────────────────────────────

class _PendingAttr {
  const _PendingAttr({
    required this.name,
    required this.price,
    required this.discountType,
    required this.discountValue,
  });
  final String name;
  final double price;
  final String discountType;
  final double discountValue;
}

class _PendingAttrRow extends StatelessWidget {
  const _PendingAttrRow({
    required this.attr,
    required this.onEdit,
    required this.onDelete,
  });
  final _PendingAttr attr;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  attr.name,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                    color: AppColors.textPrimary,
                  ),
                ),
                if (attr.price > 0) ...[
                  const SizedBox(height: 2),
                  Builder(builder: (_) {
                    final double finalP;
                    if (attr.discountType == 'percentage' && attr.discountValue > 0) {
                      finalP = attr.price * (1 - attr.discountValue / 100);
                    } else if (attr.discountType == 'flat' && attr.discountValue > 0) {
                      finalP = (attr.price - attr.discountValue).clamp(0.0, double.infinity);
                    } else {
                      finalP = attr.price;
                    }
                    final hasDiscount = finalP != attr.price;
                    if (!hasDiscount) {
                      return Text(
                        '₹${attr.price.toStringAsFixed(0)}',
                        style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                      );
                    }
                    return Row(children: [
                      Text(
                        '₹${attr.price.toStringAsFixed(0)}',
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppColors.textSecondary,
                          decoration: TextDecoration.lineThrough,
                          decorationColor: AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '₹${finalP.toStringAsFixed(0)}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ]);
                  }),
                ],
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.edit_outlined, size: 15),
            color: AppColors.textSecondary,
            onPressed: onEdit,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline, size: 15),
            color: AppColors.error,
            onPressed: onDelete,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Add / Edit attribute dialog (Create Service dialog)
// ─────────────────────────────────────────────────────────────────────────────

class _PendingAttrDialog extends StatefulWidget {
  const _PendingAttrDialog({this.existing, this.isDuration = false});
  final _PendingAttr? existing;
  final bool isDuration;

  @override
  State<_PendingAttrDialog> createState() => _PendingAttrDialogState();
}

class _PendingAttrDialogState extends State<_PendingAttrDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _durationAmount;
  String _durationUnit = 'min';
  late final TextEditingController _price;
  late final TextEditingController _discountValue;
  String _discountType = 'percentage';

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _name = TextEditingController(text: e?.name ?? '');
    _price = TextEditingController(
        text: (e?.price ?? 0) == 0 ? '' : e!.price.toStringAsFixed(0));
    _discountType = e?.discountType ?? 'percentage';
    _discountValue = TextEditingController(
        text: (e?.discountValue ?? 0) > 0
            ? e!.discountValue.toStringAsFixed(0)
            : '');
    if (widget.isDuration) {
      final parts = (e?.name ?? '').split(' ');
      final amount = parts.isNotEmpty ? parts[0] : '';
      final rawUnit = parts.length > 1 ? parts[1].toLowerCase() : '';
      _durationUnit = rawUnit.startsWith('hr') ? 'hr' : 'min';
      _durationAmount = TextEditingController(text: amount);
    } else {
      _durationAmount = TextEditingController();
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _durationAmount.dispose();
    _price.dispose();
    _discountValue.dispose();
    super.dispose();
  }

  InputDecoration _inputDeco(String hint) => InputDecoration(
        hintText: hint,
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppColors.border, width: 0.8),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppColors.border, width: 0.8),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppColors.primary, width: 1.4),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existing != null;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(24, 20, 16, 20),
              decoration: const BoxDecoration(
                color: AppColors.primary,
                borderRadius:
                    BorderRadius.vertical(top: Radius.circular(16)),
              ),
              child: Row(
                children: [
                  Icon(
                    isEdit
                        ? Icons.edit_rounded
                        : Icons.add_circle_outline_rounded,
                    color: Colors.white,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.isDuration
                          ? (isEdit ? 'Edit Duration Option' : 'Add Duration Option')
                          : (isEdit ? 'Edit Entry' : 'Add Entry'),
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w700),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, color: Colors.white70),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: EdgeInsets.all(
                    MediaQuery.sizeOf(context).width < 460 ? 16 : 24),
                child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (widget.isDuration) ...[
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: _durationAmount,
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly
                              ],
                              decoration: _inputDeco('e.g. 60').copyWith(
                                labelText: 'Duration *',
                              ),
                              validator: (v) {
                                if (v == null || v.trim().isEmpty) {
                                  return 'Required';
                                }
                                final n = int.tryParse(v.trim());
                                if (n == null || n <= 0) {
                                  return 'Enter a valid number';
                                }
                                return null;
                              },
                            ),
                          ),
                          const SizedBox(width: 10),
                          SizedBox(
                            height: 48,
                            child: ToggleButtons(
                              isSelected: [
                                _durationUnit == 'min',
                                _durationUnit == 'hr',
                              ],
                              onPressed: (i) => setState(
                                  () => _durationUnit = i == 0 ? 'min' : 'hr'),
                              borderRadius: BorderRadius.circular(8),
                              selectedColor: Colors.white,
                              fillColor: AppColors.primary,
                              color: AppColors.textSecondary,
                              textStyle: const TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.w600),
                              constraints: const BoxConstraints(
                                  minWidth: 56, minHeight: 48, maxHeight: 48),
                              children: const [
                                Padding(
                                  padding:
                                      EdgeInsets.symmetric(horizontal: 12),
                                  child: Text('Min'),
                                ),
                                Padding(
                                  padding:
                                      EdgeInsets.symmetric(horizontal: 12),
                                  child: Text('Hr'),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ] else ...[
                      TextFormField(
                        controller: _name,
                        decoration: _inputDeco('e.g. 2 ACs').copyWith(
                          labelText: 'Name *',
                        ),
                        textCapitalization: TextCapitalization.words,
                        validator: (v) =>
                            v == null || v.trim().isEmpty ? 'Required' : null,
                      ),
                    ],
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _price,
                      keyboardType: const TextInputType.numberWithOptions(
                          decimal: true),
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(
                            RegExp(r'^\d*\.?\d{0,2}')),
                      ],
                      decoration: _inputDeco('e.g. 2000').copyWith(
                        labelText: 'Price (₹) *',
                        prefixText: '₹ ',
                      ),
                      validator: (v) {
                        if (v == null || v.trim().isEmpty) return 'Required';
                        if (double.tryParse(v.trim()) == null) {
                          return 'Enter a valid number';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 20),
                    const Text(
                      'DISCOUNT (OPTIONAL)',
                      style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textSecondary,
                          letterSpacing: 0.8),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        SizedBox(
                          height: 48,
                          child: ToggleButtons(
                          isSelected: [
                            _discountType == 'percentage',
                            _discountType == 'flat',
                          ],
                          onPressed: (i) => setState(() =>
                              _discountType =
                                  i == 0 ? 'percentage' : 'flat'),
                          borderRadius: BorderRadius.circular(8),
                          selectedColor: Colors.white,
                          fillColor: AppColors.primary,
                          textStyle: const TextStyle(fontSize: 13),
                          constraints: const BoxConstraints(
                              minWidth: 48, minHeight: 48, maxHeight: 48),
                          children: const [
                            Padding(
                              padding:
                                  EdgeInsets.symmetric(horizontal: 10),
                              child: Text('%'),
                            ),
                            Padding(
                              padding:
                                  EdgeInsets.symmetric(horizontal: 10),
                              child: Text('₹'),
                            ),
                          ],
                        ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: SizedBox(
                            height: 48,
                            child: TextFormField(
                              controller: _discountValue,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                              inputFormatters: [
                                FilteringTextInputFormatter.allow(
                                    RegExp(r'^\d*\.?\d{0,2}')),
                              ],
                              decoration: _inputDeco('0').copyWith(
                                labelText: _discountType == 'percentage'
                                    ? 'Discount %'
                                    : 'Discount ₹',
                                prefixText:
                                    _discountType == 'percentage' ? null : '₹ ',
                                suffixText:
                                    _discountType == 'percentage' ? '%' : null,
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
            ),
            Container(
              padding: EdgeInsets.fromLTRB(
                  MediaQuery.sizeOf(context).width < 460 ? 16 : 24,
                  12,
                  MediaQuery.sizeOf(context).width < 460 ? 16 : 24,
                  16),
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: AppColors.border)),
              ),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 10,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 18, vertical: 10),
                      minimumSize: const Size(0, 44),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: () {
                      if (!_formKey.currentState!.validate()) return;
                      final resolvedName = widget.isDuration
                          ? '${_durationAmount.text.trim()} $_durationUnit'
                          : _name.text.trim();
                      Navigator.of(context).pop(_PendingAttr(
                        name: resolvedName,
                        price:
                            double.tryParse(_price.text.trim()) ?? 0.0,
                        discountType: _discountType,
                        discountValue:
                            double.tryParse(_discountValue.text.trim()) ??
                                0.0,
                      ));
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      minimumSize: const Size(0, 44),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 18, vertical: 10),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(isEdit ? 'Save Changes' : 'Add Entry'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Compact action button used on custom-service rows (both wide and narrow).
// ─────────────────────────────────────────────────────────────────────────────

class _SvcActionBtn extends StatelessWidget {
  const _SvcActionBtn({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    required this.iconColor,
    required this.bgColor,
    this.containerWidth = 30,
    this.containerHeight = 30,
    this.iconSize = 16,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final Color iconColor;
  final Color bgColor;
  final double containerWidth;
  final double containerHeight;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final disabled = onTap == null;
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor:
            disabled ? SystemMouseCursors.basic : SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            width: containerWidth,
            height: containerHeight,
            decoration: BoxDecoration(
              color: disabled ? const Color(0xFFF3F3F3) : bgColor,
              borderRadius: BorderRadius.circular(7),
            ),
            alignment: Alignment.center,
            child: Icon(
              icon,
              size: iconSize,
              color: disabled ? AppColors.textHint : iconColor,
            ),
          ),
        ),
      ),
    );
  }
}

// ── Pending approval badge ────────────────────────────────────────────────────

class _PendingBadge extends StatelessWidget {
  const _PendingBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF3CD),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: const Color(0xFFFFC107)),
      ),
      child: const Text(
        'Pending',
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: Color(0xFF856404),
        ),
      ),
    );
  }
}

// ── Custom Services — usage banner ────────────────────────────────────────────

class _VcsUsageBanner extends ConsumerWidget {
  const _VcsUsageBanner({required this.vendorId, required this.limit});

  final String vendorId;
  final int? limit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (limit == null) return const SizedBox.shrink();
    final rootCount = ref.watch(vendorRootNodeCountProvider(vendorId));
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
      fg = AppColors.info;
      bg = const Color(0xFFE8F0FE);
      icon = Icons.tune_rounded;
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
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
          if (atLimit)
            GestureDetector(
              onTap: () => context.push(RoutePaths.browsePlans),
              child: Text(
                'Upgrade',
                style: TextStyle(
                  fontSize: 13,
                  color: fg,
                  fontWeight: FontWeight.w700,
                  decoration: TextDecoration.underline,
                  decorationColor: fg,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ── Admin-managed services banner (no sub, but admin added services) ──────────

class _VcsAdminManagedBanner extends StatelessWidget {
  const _VcsAdminManagedBanner();

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF3E0),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE65100).withValues(alpha: 0.4)),
      ),
      child: const Row(
        children: [
          Icon(Icons.admin_panel_settings_outlined,
              size: 16, color: Color(0xFFE65100)),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              'These services were added by admin. Subscribe to create and manage your own services.',
              style: TextStyle(fontSize: 12, color: Color(0xFFE65100)),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Custom Services — subscription gate ───────────────────────────────────────

class _VcsSubscriptionGate extends StatelessWidget {
  const _VcsSubscriptionGate();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.lock_outline_rounded,
                size: 64, color: AppColors.textHint),
            const SizedBox(height: 20),
            const Text(
              'You have no subscription',
              style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            const Text(
              'An active subscription is required to create and manage Custom Services.',
              style: TextStyle(fontSize: 14, color: AppColors.textSecondary),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 28),
            SizedBox(
              width: 180,
              child: FilledButton(
                onPressed: () => context.push(RoutePaths.browsePlans),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
                child: const Text('Browse Plans',
                    style: TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w600)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
