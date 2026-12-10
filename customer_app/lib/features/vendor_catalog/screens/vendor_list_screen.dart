import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/search/search_scope.dart';
import '../../../core/widgets/app_header.dart';
import '../../../core/widgets/app_modal_dialog.dart';
import '../../../core/widgets/location_picker_sheet.dart' show PickedLocation;
import '../../../models/address_model.dart';
import '../../booking/modals/address_modal.dart';
import '../../cart/providers/cart_provider.dart';
import '../../home/services/home_providers.dart';
import '../../profile/utils/profile_launcher.dart';
import '../models/vcs_vendor_model.dart';
import '../providers/vcs_hierarchical_filter.dart';
import '../providers/vcs_providers.dart';
import '../widgets/hierarchical_filter_panel.dart';

class VendorListScreen extends ConsumerStatefulWidget {
  const VendorListScreen({
    super.key,
    required this.categoryId,
    required this.categoryName,
  });

  final String categoryId;
  final String categoryName;

  @override
  ConsumerState<VendorListScreen> createState() => _VendorListScreenState();
}

class _VendorListScreenState extends ConsumerState<VendorListScreen> {
  final Set<String> _selectedServiceNames = {};
  int? _minDiscount;
  RangeValues? _selectedPriceRange;
  bool _didSeedInitialCategory = false;

  static String _norm(String s) =>
      s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  @override
  void initState() {
    super.initState();
    final initial = widget.categoryName.trim();
    if (initial.isNotEmpty && initial.toLowerCase() != 'vendors') {
      _selectedServiceNames.add(initial);
      _didSeedInitialCategory = true;
    }
  }

  void _clearAll() => setState(() {
        _selectedServiceNames.clear();
        _minDiscount = null;
        _selectedPriceRange = null;
      });

  static (double, double) _sliderBounds(VcsHierarchicalFilterData? filterData) {
    final rawMin = filterData?.minPrice;
    final rawMax = filterData?.maxPrice;
    if (rawMin == null || rawMax == null) return (0.0, 1000.0);
    final sMin = rawMin < rawMax ? rawMin : 0.0;
    final sMax = rawMax > sMin ? rawMax : (sMin + 1000.0);
    return (sMin, sMax);
  }

  static bool _isPriceFilterActive(
    VcsHierarchicalFilterData? filterData,
    RangeValues? range,
  ) {
    if (range == null ||
        filterData?.minPrice == null ||
        filterData?.maxPrice == null) {
      return false;
    }
    final (sliderMin, sliderMax) = _sliderBounds(filterData);
    return range.start.round() > sliderMin.round() ||
        range.end.round() < sliderMax.round();
  }

  static RangeValues _resolvePriceRange(
    RangeValues? selected,
    double sliderMin,
    double sliderMax,
  ) {
    if (selected == null) {
      return RangeValues(sliderMin, sliderMax);
    }
    final s = selected.start.clamp(sliderMin, sliderMax);
    final e = selected.end.clamp(s, sliderMax);
    return RangeValues(s, e);
  }

  int _activeFilterCount(VcsHierarchicalFilterData? filterData) =>
      _selectedServiceNames.length +
      (_minDiscount != null ? 1 : 0) +
      (_isPriceFilterActive(filterData, _selectedPriceRange) ? 1 : 0);

  void _toggleServiceName(
      String name, VcsHierarchicalFilterData? hierarchyData) {
    setState(() {
      final normName = _norm(name);
      final hadMatch =
          _selectedServiceNames.any((s) => _norm(s) == normName);
      if (hadMatch) {
        _selectedServiceNames.removeWhere((s) => _norm(s) == normName);
      } else {
        _selectedServiceNames.add(name);
        if (hierarchyData != null) {
          final rootNode = hierarchyData.roots.entries
              .where((e) => _norm(e.key) == normName)
              .map((e) => e.value)
              .firstOrNull;
          if (rootNode != null) {
            // Root selected — remove any selected subcats under it
            for (final sub in rootNode.children.keys) {
              _selectedServiceNames.removeWhere((s) => _norm(s) == _norm(sub));
            }
          } else {
            // Subcat selected — deselect its parent root if it was selected
            for (final entry in hierarchyData.roots.entries) {
              if (entry.value.children.keys.any((k) => _norm(k) == normName)) {
                _selectedServiceNames
                    .removeWhere((s) => _norm(s) == _norm(entry.key));
                break;
              }
            }
          }
        }
      }
    });
  }

  List<VcsVendorModel> _filtered(
    List<VcsVendorModel> vendors,
    VcsHierarchicalFilterData? hierarchyData,
  ) {
    final seenVendorIds = <String>{};
    var list = vendors.where((v) => seenVendorIds.add(v.id)).toList();

    if (_selectedServiceNames.isNotEmpty && hierarchyData != null) {
      final ids = hierarchyData.resolveVendorIds(_selectedServiceNames);
      list = list.where((v) => ids.contains(v.id)).toList();
    }

    final hasDiscountFilter = _minDiscount != null;
    final hasPriceFilter =
        _isPriceFilterActive(hierarchyData, _selectedPriceRange);

    if ((hasDiscountFilter || hasPriceFilter) && hierarchyData != null) {
      final (sliderMin, sliderMax) = _sliderBounds(hierarchyData);
      final activeRange = _resolvePriceRange(
        _selectedPriceRange,
        sliderMin,
        sliderMax,
      );
      final minP = activeRange.start.round();
      final maxP = activeRange.end.round();

      // For root-level selections, cross-filter entries by root category name.
      // For subcat-level selections, skip the cross-filter (vendor is already
      // narrowed from the first pass and VcsServiceFilterEntry has no subcat field).
      final selectedRoots = hierarchyData.roots.keys
          .where((r) => _selectedServiceNames.contains(r))
          .toSet();
      final onlyRootsSelected =
          _selectedServiceNames.isNotEmpty && selectedRoots.length == _selectedServiceNames.length;

      list = list.where((v) {
        final entries =
            hierarchyData.vendorEntries[v.id] ?? const <VcsServiceFilterEntry>[];
        if (entries.isEmpty) return false;

        return entries.any((e) {
          if (onlyRootsSelected &&
              (e.rootCategoryName == null ||
                  !selectedRoots.contains(e.rootCategoryName))) {
            return false;
          }
          if (hasDiscountFilter) {
            if (!e.hasDiscount || (e.discountPercent + 1e-6) < _minDiscount!) {
              return false;
            }
          }
          if (hasPriceFilter) {
            final priceInt = e.effectivePrice.round();
            if (priceInt < minP || priceInt > maxP) {
              return false;
            }
          }
          return true;
        });
      }).toList();
    }

    return list;
  }

  void _onVendorTap(
    BuildContext context,
    VcsVendorModel vendor,
    String? resolvedCategoryName,
  ) {
    final fallbackCat = resolvedCategoryName?.trim();
    final preselectedRoot = _selectedServiceNames.isNotEmpty
        ? _selectedServiceNames.first
        : (fallbackCat != null &&
                fallbackCat.isNotEmpty &&
                fallbackCat.toLowerCase() != 'vendors'
            ? fallbackCat
            : null);
    context.push(
      '/vendor-catalog/category/${widget.categoryId}/vendor/${vendor.id}',
      extra: {
        'vendorName': vendor.businessName,
        'categoryName': resolvedCategoryName ?? widget.categoryName,
        'vendor': vendor,
        if (preselectedRoot != null)
          'selectedRootCategoryName': preselectedRoot,
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final vendorsAsync = ref.watch(vcsVendorsProvider(widget.categoryId));
    final filterDataAsync =
        ref.watch(vcsHierarchicalFilterDataProvider(widget.categoryId));
    final filterData = filterDataAsync.asData?.value;
    final vcsCategories = ref.watch(vcsCategoriesProvider).asData?.value;
    final userLocation = ref.watch(selectedLocationProvider);

    // Gate: require a location before showing vendors.
    if (userLocation == null) {
      return _LocationGate(categoryName: widget.categoryName);
    }

    final resolvedCategoryName = (widget.categoryName.trim().isNotEmpty &&
            widget.categoryName.trim().toLowerCase() != 'vendors')
        ? widget.categoryName.trim()
        : (vcsCategories
                ?.where((c) => c.id == widget.categoryId)
                .map((c) => c.name)
                .firstOrNull ??
            widget.categoryName);

    if (!_didSeedInitialCategory &&
        resolvedCategoryName.trim().isNotEmpty &&
        resolvedCategoryName.trim().toLowerCase() != 'vendors') {
      _didSeedInitialCategory = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          setState(() => _selectedServiceNames.add(resolvedCategoryName.trim()));
        }
      });
    }
    final activeCount = _activeFilterCount(filterData);
    // When exactly one category filter is active, use it as the page title.
    final activeTitle = _selectedServiceNames.length == 1
        ? _selectedServiceNames.first
        : resolvedCategoryName;
    final isWide = MediaQuery.sizeOf(context).width >= 768;

    // ── Desktop UI ────────────────────────────────────────────────────────────
    if (isWide) {
      return Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppHeader(
          onLogoTap: () => context.go('/'),
          onProfileTap: () => openProfile(context),
          searchScope: VendorListSearchScope(
            categoryId: widget.categoryId,
            categoryName: widget.categoryName,
          ),
        ),
        body: Column(
          children: [
            _CategorySubHeader(
              categoryName: activeTitle,
              vendorCount: vendorsAsync.asData?.value != null
                  ? _filtered(vendorsAsync.asData!.value, filterData).length
                  : 0,
            ),
            const Divider(height: 1, color: AppColors.border),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _FilterSidebar(
                    selectedServiceNames: _selectedServiceNames,
                    onToggleServiceName: (n) =>
                        _toggleServiceName(n, filterData),
                    minDiscount: _minDiscount,
                    onDiscountChanged: (d) =>
                        setState(() => _minDiscount = d),
                    selectedPriceRange: _selectedPriceRange,
                    onPriceRangeChanged: (r) =>
                        setState(() => _selectedPriceRange = r),
                    filterData: filterData,
                    onClearAll: _clearAll,
                  ),
                  Expanded(
                    child: vendorsAsync.when(
                      loading: () =>
                          const Center(child: CircularProgressIndicator()),
                      error: (e, _) => _ErrorState(message: e.toString()),
                      data: (vendors) {
                        final filtered = _filtered(vendors, filterData);
                        if (filtered.isEmpty) {
                          return _EmptyState(
                            hasFilters: activeCount > 0,
                            onClear: _clearAll,
                          );
                        }
                        return _VendorGrid(
                          vendors: filtered,
                          onTap: (v) =>
                              _onVendorTap(context, v, resolvedCategoryName),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    // ── Mobile UI (no desktop AppHeader, compact header with top-right Filter) ─
    final totalVendors = vendorsAsync.asData?.value;
    final filteredCount =
        totalVendors != null ? _filtered(totalVendors, filterData).length : 0;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _MobileCompactHeader(
              categoryName: activeTitle,
              vendorCount: filteredCount,
              activeFilterCount: activeCount,
              onFilterTap: () => _openMobileFilters(context, filterData),
            ),
            const Divider(height: 1, color: AppColors.border),
            Expanded(
              child: vendorsAsync.when(
                loading: () =>
                    const Center(child: CircularProgressIndicator()),
                error: (e, _) => _ErrorState(message: e.toString()),
                data: (vendors) {
                  final filtered = _filtered(vendors, filterData);
                  if (filtered.isEmpty) {
                    return _EmptyState(
                      hasFilters: activeCount > 0,
                      onClear: _clearAll,
                    );
                  }
                  return _MobileVendorGrid(
                    vendors: filtered,
                    onTap: (v) =>
                        _onVendorTap(context, v, resolvedCategoryName),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openMobileFilters(
      BuildContext context, VcsHierarchicalFilterData? filterData) {
    final Set<String> tempSelectedServices =
        Set<String>.from(_selectedServiceNames);
    int? tempMinDiscount = _minDiscount;
    RangeValues? tempPriceRange = _selectedPriceRange;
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
                    child: _FilterSidebar(
                      selectedServiceNames: tempSelectedServices,
                      onToggleServiceName: (n) => setModal(() {
                        if (tempSelectedServices.contains(n)) {
                          tempSelectedServices.remove(n);
                        } else {
                          tempSelectedServices.add(n);
                          if (filterData != null) {
                            final rootNode = filterData.roots[n];
                            if (rootNode != null) {
                              for (final sub in rootNode.children.keys) {
                                tempSelectedServices.remove(sub);
                              }
                            } else {
                              for (final entry in filterData.roots.entries) {
                                if (entry.value.children.containsKey(n)) {
                                  tempSelectedServices.remove(entry.key);
                                  break;
                                }
                              }
                            }
                          }
                        }
                      }),
                      minDiscount: tempMinDiscount,
                      onDiscountChanged: (d) =>
                          setModal(() => tempMinDiscount = d),
                      selectedPriceRange: tempPriceRange,
                      onPriceRangeChanged: (r) =>
                          setModal(() => tempPriceRange = r),
                      filterData: filterData,
                      onClearAll: () {
                        setModal(() {
                          tempSelectedServices.clear();
                          tempMinDiscount = null;
                          tempPriceRange = null;
                        });
                        _clearAll();
                      },
                      isModal: true,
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
                                tempSelectedServices.clear();
                                tempMinDiscount = null;
                                tempPriceRange = null;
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
                                _selectedServiceNames
                                  ..clear()
                                  ..addAll(tempSelectedServices);
                                _minDiscount = tempMinDiscount;
                                _selectedPriceRange = tempPriceRange;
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

// ── Mobile compact page header (Back arrow + Breadcrumb + Vendor count) ──────

class _MobileCompactHeader extends StatelessWidget {
  const _MobileCompactHeader({
    required this.categoryName,
    required this.vendorCount,
    required this.activeFilterCount,
    required this.onFilterTap,
  });

  final String categoryName;
  final int vendorCount;
  final int activeFilterCount;
  final VoidCallback onFilterTap;

  void _handleBack(BuildContext context) {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.surface,
      padding: const EdgeInsets.fromLTRB(12, 10, 16, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          GestureDetector(
            onTap: () => _handleBack(context),
            behavior: HitTestBehavior.opaque,
            child: const Padding(
              padding: EdgeInsets.all(6),
              child: Icon(
                Icons.arrow_back_rounded,
                color: AppColors.textPrimary,
                size: 20,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    GestureDetector(
                      onTap: () => _handleBack(context),
                      child: Text(
                        'Vendor Catalog',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      child: Text(
                        '→',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          color: AppColors.textHint,
                        ),
                      ),
                    ),
                    Flexible(
                      child: Text(
                        categoryName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  '$vendorCount vendor${vendorCount == 1 ? '' : 's'}',
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          GestureDetector(
            onTap: onFilterTap,
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 7,
              ),
              decoration: BoxDecoration(
                color: AppColors.primary,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.tune_rounded,
                    color: Colors.white,
                    size: 15,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    activeFilterCount > 0
                        ? 'Filter ($activeFilterCount)'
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
    );
  }
}

// ── Mobile 2-column vendor grid (compact desktop-style vendor cards) ─────────

class _MobileVendorGrid extends StatelessWidget {
  const _MobileVendorGrid({
    required this.vendors,
    required this.onTap,
  });

  final List<VcsVendorModel> vendors;
  final void Function(VcsVendorModel) onTap;

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).padding.bottom;
    return GridView.builder(
      padding: EdgeInsets.fromLTRB(12, 12, 12, 88 + bottomInset),
      physics: const AlwaysScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
        mainAxisExtent: 210,
      ),
      itemCount: vendors.length,
      itemBuilder: (ctx, i) => _VendorCard(
        vendor: vendors[i],
        onTap: () => onTap(vendors[i]),
        isMobile: true,
      ),
    );
  }
}

// ── Desktop Category sub-header with back navigation and breadcrumbs ─────────

class _CategorySubHeader extends StatelessWidget {
  const _CategorySubHeader({
    required this.categoryName,
    required this.vendorCount,
  });

  final String categoryName;
  final int vendorCount;

  void _handleBack(BuildContext context) {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.surface,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: () => _handleBack(context),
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
                // Breadcrumb trail: Vendor Catalog > Category Name
                Row(
                  children: [
                    MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: GestureDetector(
                        onTap: () => _handleBack(context),
                        child: Text(
                          'Vendor Catalog',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6),
                      child: Icon(
                        Icons.chevron_right_rounded,
                        size: 14,
                        color: AppColors.textHint,
                      ),
                    ),
                    Flexible(
                      child: Text(
                        categoryName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                if (vendorCount > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      '$vendorCount vendor${vendorCount == 1 ? '' : 's'} available',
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

// ── Filter sidebar ────────────────────────────────────────────────────────────

class _FilterSidebar extends StatelessWidget {
  const _FilterSidebar({
    required this.selectedServiceNames,
    required this.onToggleServiceName,
    required this.minDiscount,
    required this.onDiscountChanged,
    required this.selectedPriceRange,
    required this.onPriceRangeChanged,
    required this.filterData,
    required this.onClearAll,
    this.isModal = false,
  });

  final Set<String> selectedServiceNames;
  final void Function(String) onToggleServiceName;
  final int? minDiscount;
  final void Function(int?) onDiscountChanged;
  final RangeValues? selectedPriceRange;
  final void Function(RangeValues?) onPriceRangeChanged;
  final VcsHierarchicalFilterData? filterData;
  final VoidCallback onClearAll;
  final bool isModal;

  static const _discounts = [
    (10, '10% and above'),
    (20, '20% and above'),
    (30, '30% and above'),
    (40, '40% and above'),
  ];

  @override
  Widget build(BuildContext context) {
    final hierarchyRoots = filterData?.roots ?? {};
    final rawMin = filterData?.minPrice;
    final rawMax = filterData?.maxPrice;
    final hasPriceBounds = rawMin != null && rawMax != null;
    final (sliderMin, sliderMax) =
        _VendorListScreenState._sliderBounds(filterData);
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

        // ── A. Services ───────────────────────────────────────────────────────
        const SizedBox(height: 14),
        const _SectionTitle('Services'),
        const SizedBox(height: 10),
        if (hierarchyRoots.isNotEmpty)
          HierarchicalFilterPanel(
            roots: hierarchyRoots,
            selectedNames: selectedServiceNames,
            onToggle: onToggleServiceName,
          )
        else if (filterData == null)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: LinearProgressIndicator(),
          ),

        // ── B. Discount ───────────────────────────────────────────────────────
        const SizedBox(height: 14),
        const Divider(color: AppColors.border, height: 1),
        const SizedBox(height: 14),
        const _SectionTitle('Discount'),
        const SizedBox(height: 10),
        ..._discounts.map((d) => _CheckboxOption(
              label: d.$2,
              checked: minDiscount == d.$1,
              onTap: () =>
                  onDiscountChanged(minDiscount == d.$1 ? null : d.$1),
            )),

        // ── C. Price Range ────────────────────────────────────────────────────
        const SizedBox(height: 14),
        const Divider(color: AppColors.border, height: 1),
        const SizedBox(height: 14),
        const _SectionTitle('Price Range'),
        const SizedBox(height: 10),
        if (hasPriceBounds)
          _PriceRangeSection(
            sliderMin: sliderMin,
            sliderMax: sliderMax,
            selectedRange: selectedPriceRange,
            onChanged: onPriceRangeChanged,
          ),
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

// ── Desktop Vendor grid ───────────────────────────────────────────────────────

class _VendorGrid extends StatelessWidget {
  const _VendorGrid({
    required this.vendors,
    required this.onTap,
  });

  final List<VcsVendorModel> vendors;
  final void Function(VcsVendorModel) onTap;

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      padding: const EdgeInsets.all(16),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 300,
        mainAxisExtent: 230,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
      ),
      itemCount: vendors.length,
      itemBuilder: (ctx, i) => _VendorCard(
        vendor: vendors[i],
        onTap: () => onTap(vendors[i]),
      ),
    );
  }
}

// ── Vendor card (shared by desktop & mobile, scaled proportionally on mobile) ─

class _VendorCard extends StatefulWidget {
  const _VendorCard({
    required this.vendor,
    required this.onTap,
    this.isMobile = false,
  });
  final VcsVendorModel vendor;
  final VoidCallback onTap;
  final bool isMobile;

  @override
  State<_VendorCard> createState() => _VendorCardState();
}

class _VendorCardState extends State<_VendorCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final v = widget.vendor;
    final mobile = widget.isMobile;
    final borderColor =
        _hovered ? AppColors.gold.withAlpha(140) : AppColors.border;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: borderColor, width: 1.0),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withAlpha(_hovered ? 15 : 6),
                blurRadius: _hovered ? 14 : 4,
                offset: Offset(0, _hovered ? 4 : 1),
              ),
            ],
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Padding(
                padding: mobile
                    ? const EdgeInsets.fromLTRB(10, 14, 10, 10)
                    : const EdgeInsets.fromLTRB(12, 20, 12, 12),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    _VendorAvatar(
                      imageUrl: v.profileImageUrl,
                      radius: mobile ? 30 : 38,
                    ),
                    SizedBox(height: mobile ? 8 : 10),
                    Text(
                      v.businessName,
                      textAlign: TextAlign.center,
                      maxLines: mobile ? 1 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: mobile ? 12.5 : 13,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                        height: 1.3,
                      ),
                    ),
                    SizedBox(height: mobile ? 5 : 6),
                    if (v.isOnline)
                      Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: mobile ? 9 : 10,
                          vertical: mobile ? 2.5 : 3,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFDCFCE7),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 6,
                              height: 6,
                              decoration: const BoxDecoration(
                                shape: BoxShape.circle,
                                color: Color(0xFF16A34A),
                              ),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Online',
                              style: GoogleFonts.inter(
                                fontSize: mobile ? 10.5 : 11,
                                fontWeight: FontWeight.w600,
                                color: const Color(0xFF16A34A),
                              ),
                            ),
                          ],
                        ),
                      )
                    else if (mobile)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 2.5,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF3F4F6),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 6,
                              height: 6,
                              decoration: const BoxDecoration(
                                shape: BoxShape.circle,
                                color: Color(0xFF6B7280),
                              ),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Offline',
                              style: GoogleFonts.inter(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: const Color(0xFF4B5563),
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      const SizedBox(height: 20),
                    SizedBox(height: mobile ? 5 : 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.star_rounded,
                            size: 13, color: AppColors.gold),
                        const SizedBox(width: 3),
                        Text(
                          v.rating != null
                              ? v.rating!.toStringAsFixed(1)
                              : (mobile ? '0.0' : '—'),
                          style: GoogleFonts.inter(
                            fontSize: mobile ? 11.5 : 12,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        if (v.totalReviews > 0)
                          Flexible(
                            child: Text(
                              ' · ${v.totalReviews} review${v.totalReviews == 1 ? '' : 's'}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ),
                      ],
                    ),
                    SizedBox(height: mobile ? 3 : 4),
                    Text(
                      '${v.serviceCount} service${v.serviceCount == 1 ? '' : 's'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                          fontSize: 11, color: AppColors.textSecondary),
                    ),
                    if (v.minServicePrice != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        'From ₹${v.minServicePrice!.toInt()}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                            fontSize: 11, color: AppColors.textSecondary),
                      ),
                    ],
                  ],
                ),
              ),
              const Positioned(
                top: 10,
                right: 10,
                child: Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: AppColors.textHint,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Vendor avatar ─────────────────────────────────────────────────────────────

class _VendorAvatar extends StatelessWidget {
  const _VendorAvatar({this.imageUrl, required this.radius});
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
      child: Icon(Icons.storefront_rounded,
          size: radius * 0.75, color: AppColors.textHint),
    );
  }
}

// ── Empty / Error states ──────────────────────────────────────────────────────

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.hasFilters, required this.onClear});
  final bool hasFilters;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    if (!hasFilters) return const _NoVendorsCard();
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.search_off_rounded, size: 52, color: AppColors.textHint),
            const SizedBox(height: 14),
            Text(
              'No vendors match your filters',
              style: GoogleFonts.inter(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Try adjusting your filters',
              style: GoogleFonts.inter(
                  fontSize: 13, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 18),
            FilledButton(
              onPressed: onClear,
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.primary,
                minimumSize: const Size(0, 40),
                padding:
                    const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
              ),
              child: Text(
                'Clear Filters',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NoVendorsCard extends StatelessWidget {
  const _NoVendorsCard();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
        decoration: BoxDecoration(
          color: const Color(0xFFFFF9F2),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0xFFEDE5D6)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 80,
              height: 80,
              decoration: const BoxDecoration(
                color: Color(0xFFFFEDD5),
                shape: BoxShape.circle,
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  const Icon(
                    Icons.storefront_rounded,
                    size: 38,
                    color: Color(0xFFE8A020),
                  ),
                  Positioned(
                    bottom: 10,
                    right: 10,
                    child: Container(
                      width: 22,
                      height: 22,
                      decoration: const BoxDecoration(
                        color: Color(0xFFFF6B6B),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.location_off_rounded,
                        size: 13,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'No vendors nearby yet!',
              style: GoogleFonts.inter(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: const Color(0xFF1A1714),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Sorry, no vendors are currently\nserving in your selected area.',
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 13,
                color: const Color(0xFF8A8278),
                height: 1.5,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'We\'re expanding soon — stay tuned!',
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 12,
                color: const Color(0xFFE8A020),
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline_rounded,
                size: 48, color: AppColors.textHint),
            const SizedBox(height: 12),
            Text(
              'Failed to load vendors',
              style: GoogleFonts.inter(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              message,
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                  fontSize: 12, color: AppColors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Price Range section (preset chips + dual slider) ─────────────────────────

class _PriceRangeSection extends StatelessWidget {
  const _PriceRangeSection({
    required this.sliderMin,
    required this.sliderMax,
    required this.selectedRange,
    required this.onChanged,
  });

  final double sliderMin;
  final double sliderMax;
  final RangeValues? selectedRange;
  final void Function(RangeValues?) onChanged;

  static const _black = Color(0xFF171717);
  static const _presetLabels = ['All', '< ₹300', '₹300 – ₹600', '> ₹600'];

  RangeValues get _currentRange {
    if (selectedRange == null) return RangeValues(sliderMin, sliderMax);
    final s = selectedRange!.start.clamp(sliderMin, sliderMax);
    final e = selectedRange!.end.clamp(s, sliderMax);
    return RangeValues(s, e);
  }

  RangeValues _presetToRange(int idx) {
    switch (idx) {
      case 1:
        return RangeValues(sliderMin, math.min(300.0, sliderMax));
      case 2:
        return RangeValues(
          math.max(300.0, sliderMin),
          math.min(600.0, sliderMax),
        );
      case 3:
        return RangeValues(math.max(600.0, sliderMin), sliderMax);
      default:
        return RangeValues(sliderMin, sliderMax);
    }
  }

  int? get _activePreset {
    if (selectedRange == null) return 0;
    final r = _currentRange;
    if (r.start.round() <= sliderMin.round() &&
        r.end.round() >= sliderMax.round()) {
      return 0;
    }
    for (int i = 1; i <= 3; i++) {
      final pr = _presetToRange(i);
      if (r.start.round() == pr.start.round() &&
          r.end.round() == pr.end.round()) {
        return i;
      }
    }
    return null;
  }

  static String _fmt(double value) {
    final n = value.round();
    if (n >= 1000) {
      final k = n ~/ 1000;
      final rem = n % 1000;
      if (rem == 0) return '₹${k}k';
    }
    return '₹$n';
  }

  @override
  Widget build(BuildContext context) {
    final range = _currentRange;
    final activePreset = _activePreset;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // Preset chips
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: List.generate(
            _presetLabels.length,
            (i) => _PricePresetChip(
              label: _presetLabels[i],
              isSelected: activePreset == i,
              onTap: () => i == 0 ? onChanged(null) : onChanged(_presetToRange(i)),
            ),
          ),
        ),
        const SizedBox(height: 14),
        // Current min / max values above slider
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              _fmt(range.start),
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: _black,
              ),
            ),
            Text(
              _fmt(range.end),
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: _black,
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        // Dual-range slider
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            activeTrackColor: _black,
            inactiveTrackColor: const Color(0xFFE5E7EB),
            thumbColor: Colors.white,
            overlayColor: Colors.black.withAlpha(15),
            trackHeight: 3.5,
            rangeThumbShape: const _BorderedRangeThumbShape(),
          ),
          child: RangeSlider(
            values: range,
            min: sliderMin,
            max: sliderMax,
            onChanged: (r) => onChanged(r),
          ),
        ),
      ],
    );
  }
}

// ── Preset chip ───────────────────────────────────────────────────────────────

class _PricePresetChip extends StatelessWidget {
  const _PricePresetChip({
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  static const _black = Color(0xFF171717);

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
          decoration: BoxDecoration(
            color: isSelected ? _black : Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: isSelected ? _black : const Color(0xFFD1D5DB),
            ),
          ),
          child: Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: isSelected ? Colors.white : _black,
            ),
          ),
        ),
      ),
    );
  }
}

// ── Custom range slider thumb: white fill + dark border ───────────────────────

class _BorderedRangeThumbShape extends RangeSliderThumbShape {
  const _BorderedRangeThumbShape();

  static const double _r = 9.0;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) =>
      Size.fromRadius(_r);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    bool isDiscrete = false,
    bool isEnabled = false,
    bool isOnTop = false,
    required SliderThemeData sliderTheme,
    TextDirection? textDirection,
    Thumb? thumb,
    bool isPressed = false,
  }) {
    final canvas = context.canvas;
    // Drop shadow
    canvas.drawCircle(
      center.translate(0, 1),
      _r,
      Paint()
        ..color = Colors.black.withAlpha(30)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    // White fill
    canvas.drawCircle(center, _r, Paint()..color = Colors.white);
    // Dark border
    canvas.drawCircle(
      center,
      _r - 0.75,
      Paint()
        ..color = const Color(0xFF171717)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }
}

// ── Location gate: immediately opens picker dialog, no full-page content ──────

class _LocationGate extends ConsumerStatefulWidget {
  const _LocationGate({required this.categoryName});
  final String categoryName;

  @override
  ConsumerState<_LocationGate> createState() => _LocationGateState();
}

class _LocationGateState extends ConsumerState<_LocationGate> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _openPicker());
  }

  Future<void> _openPicker() async {
    if (!mounted) return;
    final addr = await AppModalDialog.show<AddressModel>(
      context: context,
      child: const AddressModal(),
    );
    if (!mounted) return;
    final picked = addr == null
        ? null
        : PickedLocation(lat: addr.latitude ?? 0, lng: addr.longitude ?? 0, label: addr.label);
    if (picked != null) {
      await ref.read(selectedLocationProvider.notifier).setLocation(picked);
    } else if (context.canPop()) {
      context.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.sizeOf(context).width >= 768;
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: isWide
          ? AppHeader(
              onLogoTap: () => context.go('/'),
              onProfileTap: () => openProfile(context),
            )
          : AppBar(
              backgroundColor: AppColors.background,
              elevation: 0,
              leading: const BackButton(color: AppColors.textPrimary),
            ),
    );
  }
}

