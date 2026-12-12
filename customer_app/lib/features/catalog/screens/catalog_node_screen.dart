import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/utils/service_image_registry.dart';
import '../../../core/widgets/horizontal_carousel.dart';
import '../../../models/faq_model.dart';
import '../../../models/service_attribute_model.dart';
import '../../../models/addon_model.dart';
import '../../cart/models/cart_item.dart';
import '../../cart/providers/cart_provider.dart';
import '../../cart/providers/global_cart_addons_provider.dart';
import '../../cart/utils/cart_launcher.dart';
import '../../category/services/category_providers.dart';
import '../../reviews/widgets/service_reviews_section.dart';
import '../../service/widgets/faq_section.dart';
// service_attribute_section removed — replaced by _AttributeOptionCardsSection
import '../../wishlist/widgets/heart_button.dart';
import '../../loyalty/providers/loyalty_providers.dart';
import '../../loyalty/utils/loyalty_utils.dart';
import '../../address/services/address_providers.dart';
import '../../amc/providers/amc_provider.dart';
import '../models/catalog_node_model.dart';
import '../widgets/warranty_badge.dart';
import '../providers/catalog_providers.dart';
import '../utils/catalog_launcher.dart';
import '../widgets/catalog_unavailability_widgets.dart';
import 'category_explorer_screen.dart';

void _showNewCartStartedSnackBar(BuildContext context) {
  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(
      content: Text('New cart started — previous cart saved'),
      duration: Duration(seconds: 3),
    ),
  );
}

// ── Design tokens (from handoff) ──────────────────────────────────────────────
const _kInk = Color(0xFF1A1714);
const _kMuted = Color(0xFF6E6A64);
const _kMuted2 = Color(0xFF9A948C);
const _kGold = Color(0xFFF4A81D);
const _kBorder = Color(0xFFECE7DE);
const _kBg = Color(0xFFFBF8F3);
const _kAmcPopularBg = Color(0xFFFDF2D9);

// ── Striped placeholder painter (for image areas with no real photo) ──────────
class _StripedBox extends StatelessWidget {
  const _StripedBox({this.width, this.height});
  final double? width;
  final double? height;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFEAE3D4), Color(0xFFE1DAC9)],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════════
// CatalogNodeScreen
// ═══════════════════════════════════════════════════════════════════════════════

class CatalogNodeScreen extends ConsumerStatefulWidget {
  const CatalogNodeScreen({
    super.key,
    required this.node,
    this.parentNodeId,
    this.rootCategoryId,
    this.inModal = false,
    this.inSheet = false,
  });

  final CatalogNodeModel node;
  final String? parentNodeId;
  final String? rootCategoryId;
  final bool inModal;

  /// When true, renders as a draggable bottom-sheet body (no Scaffold/AppBar).
  /// Use with [showModalBottomSheet] + isScrollControlled + useSafeArea.
  final bool inSheet;

  @override
  ConsumerState<CatalogNodeScreen> createState() => _CatalogNodeScreenState();
}

class _CatalogNodeScreenState extends ConsumerState<CatalogNodeScreen> {
  final Map<String, String> _selections = {};
  double _priceAdjustment = 0.0;
  // Non-global addon quantities: addonId → qty (presence = selected).
  final Map<String, int> _addonQuantities = {};
  AmcPlanModel? _selectedAmcPlan;
  // Tracks the explicitly chosen attribute variant (null = auto-select first on load).
  String? _selectedAttrId;
  // Per-variant quantity controlled by the chip stepper.
  final Map<String, int> _quantities = {};
  CatalogNodeModel get node => widget.node;

  int _qtyFor(String attrId) => _quantities[attrId] ?? 1;

  void _setQty(String attrId, int qty) {
    if (qty < 1) return;
    setState(() => _quantities[attrId] = qty);
  }

  void _onOptionSelected(
    String attrId,
    String optId,
    List<ServiceAttributeModel> attrs,
  ) {
    setState(() {
      _selections[attrId] = optId;
      _priceAdjustment = attrs.fold(0.0, (sum, attr) {
        final sel = _selections[attr.id];
        if (sel == null) return sum;
        final opt = attr.options.where((o) => o.id == sel).firstOrNull;
        return sum + (opt?.finalPrice ?? 0.0);
      });
    });
  }

  void _onAddonToggled(String addonId, bool selected) {
    // Routing for global addons happens inside _InlineAddonCards /
    // _WebAddonsGrid via globalCartAddonsProvider. This callback handles
    // non-global addons only.
    setState(() {
      if (selected) {
        _addonQuantities[addonId] = _addonQuantities[addonId] ?? 1;
      } else {
        _addonQuantities.remove(addonId);
      }
    });
  }

  void _onAddonQtyChanged(String addonId, int qty) {
    setState(() {
      if (qty <= 0) {
        _addonQuantities.remove(addonId);
      } else {
        _addonQuantities[addonId] = qty;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final isWeb = width >= 768;

    // Root is this node when it has no parents; otherwise inherited from caller.
    // When not provided (e.g. opened from search/home), auto-resolve by fetching
    // the parent node so we can walk up the 3-level hierarchy.
    final parentForRoot =
        (!node.isRoot && widget.rootCategoryId == null && node.parentId != null)
            ? ref.watch(catalogNodeProvider(node.parentId!)).valueOrNull
            : null;
    final String? effectiveRootId;
    if (node.isRoot) {
      effectiveRootId = node.id;
    } else if (widget.rootCategoryId != null) {
      effectiveRootId = widget.rootCategoryId;
    } else if (parentForRoot != null) {
      // Parent is root → use it; otherwise parent's parent is root (3-level tree).
      effectiveRootId =
          parentForRoot.isRoot ? parentForRoot.id : parentForRoot.parentId;
    } else {
      effectiveRootId = null;
    }

    final children =
        ref.watch(catalogNodeChildrenProvider(node.id)).valueOrNull ?? [];
    final attrsAsync = node.isLeafBookable
        ? ref.watch(serviceAttributesProvider(node.id))
        : const AsyncData(<ServiceAttributeModel>[]);
    final attrs = attrsAsync.valueOrNull ?? <ServiceAttributeModel>[];
    final attrsLoading = attrsAsync.isLoading;
    final addOns = node.isLeafBookable
        ? (ref.watch(nodeAddonsProvider(node.id)).valueOrNull ?? [])
        : <AddOnModel>[];
    final faqs = node.isLeafBookable
        ? (ref
                  .watch(
                    catalogNodeFaqsProvider((
                      nodeId: node.id,
                      parentNodeId: widget.parentNodeId,
                    )),
                  )
                  .valueOrNull ??
              [])
        : <FaqModel>[];

    final addresses = ref.watch(addressNotifierProvider).valueOrNull ?? [];
    final defaultAddress =
        addresses.where((a) => a.isDefault).firstOrNull ??
        (addresses.isNotEmpty ? addresses.first : null);

    // For shared nodes without a known parentNodeId, do NOT fall back to the
    // canonical parent: it could be a different, active edge and would cause
    // check_node_availability to return 'active' even though the actual
    // relationship that was navigated is paused. Pass null so the RPC checks
    // node-scoped availability only; relAvailabilityStatus (set by the children
    // query for the specific edge) remains the relationship-scoped signal.
    final effectiveParentId =
        widget.parentNodeId ?? (node.isShared ? null : node.parentId);
    final availAsync = ref.watch(
      nodeAvailabilityProvider((
        nodeId: node.id,
        parentId: effectiveParentId,
        lat: defaultAddress?.latitude,
        lng: defaultAddress?.longitude,
      )),
    );
    final avail = availAsync.valueOrNull;
    // relAvailabilityStatus is a permanent floor: a paused relationship must
    // never become bookable regardless of what the async check returns (it
    // might have been called with a different or null parent).
    final isUnavailable =
        avail?.status == 'unavailable' ||
        node.relAvailabilityStatus == 'unavailable';
    final isEffectivelyHidden =
        avail?.status == 'hidden' || node.relAvailabilityStatus == 'hidden';
    // While the async availability check is still in-flight, treat the node
    // as unavailable so the booking bar is not interactive before we know
    // whether the service can actually be booked.
    final availChecking =
        availAsync.isLoading &&
        node.relAvailabilityStatus != 'unavailable' &&
        node.relAvailabilityStatus != 'hidden';

    // Effective addon quantities: non-global from local state, global from provider.
    final globalAddonState = ref.watch(globalCartAddonsProvider);
    final effectiveQuantities = <String, int>{
      ..._addonQuantities,
      ...globalAddonState.map((k, v) => MapEntry(k, v.quantity)),
    };
    final effectiveSelectedIds = effectiveQuantities.keys.toSet();

    // addonsTotal for booking-bar price: only non-global addons (global are cart-wide).
    final nonGlobalAddOns = addOns.where((a) => !a.isGlobal).toList();
    final addonsTotal = totalAddonsPrice(
      buildSelectedAddons(
        nonGlobalAddOns,
        _addonQuantities.keys.toSet(),
        quantities: _addonQuantities,
      ),
    );
    // Flat-model attribute variants: auto-select first on load.
    final attrEntries = attrs.where((a) => a.options.isNotEmpty).toList();
    final effectiveAttrId =
        _selectedAttrId ??
        (attrEntries.isNotEmpty ? attrEntries.first.id : null);
    final selectedAttr = effectiveAttrId != null
        ? attrEntries.where((a) => a.id == effectiveAttrId).firstOrNull
        : null;
    final selectedAttrPrice = selectedAttr?.options.first.finalPrice;
    final selectedAttrOriginalPrice =
        (selectedAttr?.options.first.hasDiscount == true)
        ? selectedAttr?.options.first.priceAdjustment
        : null;

    // Lowest attr option price across all variants — used as the static header label.
    final startsAtPrice = attrEntries.isNotEmpty
        ? attrEntries
              .map((a) => a.options.first.finalPrice)
              .reduce((a, b) => a < b ? a : b)
        : null;

    // Quantity for the currently-selected variant chip (defaults to 1).
    final effectiveQty = effectiveAttrId != null ? _qtyFor(effectiveAttrId) : 1;

    final displayPrice = _selectedAmcPlan != null
        ? _selectedAmcPlan!.finalPrice
        : selectedAttrPrice != null
        ? selectedAttrPrice + addonsTotal
        : (node.finalPrice ?? node.basePrice ?? 0.0) +
              _priceAdjustment +
              addonsTotal;
    final hasAdjustment = _priceAdjustment > 0 || addonsTotal > 0;

    final heroUrl = node.hasChildren
        ? ServiceImageRegistry.resolve(node.imageUrl, node.name)
        : node.imageUrl;
    final hasHero = heroUrl != null && heroUrl.isNotEmpty;

    // ── Web ──────────────────────────────────────────────────────────────────
    if (isWeb) {
      return _WebScaffold(
        node: node,
        heroUrl: heroUrl,
        hasHero: hasHero,
        children: children,
        attrs: attrs,
        addOns: addOns,
        faqs: faqs,
        displayPrice: displayPrice,
        hasAdjustment: hasAdjustment,
        isUnavailable: isUnavailable,
        isEffectivelyHidden: isEffectivelyHidden,
        avail: avail,
        availChecking: availChecking,
        priceAdjustment: _priceAdjustment,
        addonsTotal: addonsTotal,
        parentNodeId: widget.parentNodeId,
        rootCategoryId: effectiveRootId,
        selections: _selections,
        selectedAddonIds: effectiveSelectedIds,
        addonQuantities: effectiveQuantities,
        selectedAmcPlan: _selectedAmcPlan,
        onOptionSelected: _onOptionSelected,
        onAddonToggled: _onAddonToggled,
        onAddonQtyChanged: _onAddonQtyChanged,
        onAmcPlanSelected: (plan) => setState(() => _selectedAmcPlan = plan),
        effectiveAttrId: effectiveAttrId,
        onAttrSelected: (id) => setState(() {
          _selectedAttrId = id;
          _addonQuantities.clear();
        }),
        selectedAttrPrice: selectedAttrPrice,
        selectedAttrOriginalPrice: selectedAttrOriginalPrice,
        startsAtPrice: startsAtPrice,
        inModal: widget.inModal,
        quantities: _quantities,
        onQtyChanged: _setQty,
        effectiveAttrQty: effectiveQty,
      );
    }

    // ── Mobile bottom-sheet mode ─────────────────────────────────────────────
    if (widget.inSheet) {
      return ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.92,
        ),
        child: Material(
          color: _kBg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          child: ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Sheet header: drag handle centred, heart + X close at far right
                Padding(
                  padding: const EdgeInsets.fromLTRB(0, 8, 12, 8),
                  child: Row(
                    children: [
                      const Spacer(),
                      Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: const Color(0xFFDDD8D0),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      Expanded(
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            if (node.isLeafBookable) ...[
                              Container(
                                width: 36,
                                height: 36,
                                decoration: BoxDecoration(
                                  color: AppColors.surfaceVariant,
                                  shape: BoxShape.circle,
                                ),
                                child: Center(
                                  child: HeartButton(
                                    serviceId: node.id,
                                    mini: true,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                            ],
                            GestureDetector(
                              onTap: () => Navigator.of(context).maybePop(),
                              child: Container(
                                width: 36,
                                height: 36,
                                decoration: BoxDecoration(
                                  color: AppColors.surfaceVariant,
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(
                                  Icons.close_rounded,
                                  size: 18,
                                  color: _kInk,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                // Scrollable content
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (hasHero) _SheetHero(imageUrl: heroUrl!, node: node),
                        if (hasHero && node.isLeafBookable)
                          _ServiceContentBlock(
                            node: node,
                            displayPrice: displayPrice,
                            hasAdjustment: hasAdjustment,
                            startsAtPrice: startsAtPrice,
                          ),
                        if (hasHero && !node.isLeafBookable)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  node.name,
                                  style: GoogleFonts.inter(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w700,
                                    color: _kInk,
                                  ),
                                ),
                                if (node.childrenCount > 0)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Text(
                                      '${node.childrenCount} services available',
                                      style: const TextStyle(
                                        fontSize: 13,
                                        color: _kMuted2,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        if (!hasHero) ...[
                          _Breadcrumb(
                            parentName: node.parentName ?? '',
                            nodeName: node.name,
                            onParentTap: () => Navigator.of(context).maybePop(),
                          ),
                          _NodeInfoHeader(
                            node: node,
                            displayPrice: displayPrice,
                            hasAdjustment: hasAdjustment,
                            startsAtPrice: startsAtPrice,
                          ),
                        ],
                        if (node.isLeafBookable && attrEntries.isNotEmpty)
                          _AttributeVariantSection(
                            attrs: attrEntries,
                            selectedAttrId: effectiveAttrId,
                            onAttrSelected: (id) => setState(() {
                              _selectedAttrId = id;
                              _addonQuantities.clear();
                            }),
                            quantities: _quantities,
                            onQtyChanged: _setQty,
                          ),
                        if (node.hasChildren)
                          (isUnavailable || isEffectivelyHidden)
                              ? CatalogUnavailabilityBanner(
                                  message: isUnavailable
                                      ? (avail?.message ??
                                            node.relUnavailabilityMessage)
                                      : null,
                                  isHidden: isEffectivelyHidden,
                                )
                              : _ChildrenSection(
                                  node: node,
                                  children: children,
                                  rootCategoryId: effectiveRootId,
                                ),
                        if (node.isLeafBookable && addOns.isNotEmpty) ...[
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 24, 20, 12),
                            child: _SectionHeaderRow(
                              title: 'Suggested Add-ons',
                            ),
                          ),
                          _InlineAddonCards(
                            addOns: addOns,
                            selectedIds: effectiveSelectedIds,
                            quantities: effectiveQuantities,
                            onToggle: _onAddonToggled,
                            onQtyChanged: _onAddonQtyChanged,
                            isWeb: false,
                          ),
                        ],
                        if (node.isLeafBookable)
                          Consumer(
                            builder: (ctx, ref, _) {
                              final plans = ref
                                  .watch(amcPlansProvider(node.id))
                                  .valueOrNull;
                              if (plans == null || plans.isEmpty) {
                                return const SizedBox.shrink();
                              }
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      20,
                                      24,
                                      20,
                                      12,
                                    ),
                                    child: _SectionHeaderRow(
                                      title: 'AMC Plans',
                                    ),
                                  ),
                                  _InlineAmcPlans(
                                    serviceId: node.id,
                                    selectedPlan: _selectedAmcPlan,
                                    onPlanSelected: (plan) =>
                                        setState(() => _selectedAmcPlan = plan),
                                    regularPrice: node.basePrice,
                                    isWeb: false,
                                  ),
                                ],
                              );
                            },
                          ),
                        if (node.isLeafBookable &&
                            node.includedItems.isNotEmpty)
                          _IncludedSection(items: node.includedItems),
                        if (node.isLeafBookable &&
                            node.excludedItems.isNotEmpty)
                          _ExcludedSection(items: node.excludedItems),
                        if (node.isLeafBookable &&
                            node.beforeAfterPairs.isNotEmpty)
                          _BeforeAfterSection(pairs: node.beforeAfterPairs),
                        if (node.isLeafBookable &&
                            node.contentBlocks.isNotEmpty)
                          _ContentBlocksSection(blocks: node.contentBlocks),
                        if (node.isLeafBookable) ...[
                          const SizedBox(height: 24),
                          _AccordionSection(
                            label: 'About this service',
                            isFirst: true,
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(0, 4, 0, 14),
                              child: Text(
                                node.description?.isNotEmpty == true
                                    ? node.description!
                                    : 'No description available.',
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: _kMuted,
                                  height: 1.6,
                                ),
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
                            child: Text(
                              'FAQs',
                              style: GoogleFonts.inter(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: _kInk,
                              ),
                            ),
                          ),
                          if (faqs.isEmpty) ...[
                            const Padding(
                              padding: EdgeInsets.fromLTRB(20, 0, 20, 4),
                              child: Text(
                                'No FAQs yet.',
                                style: TextStyle(fontSize: 13, color: _kMuted),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.only(left: 20, top: 2),
                              child: AskQuestionLink(
                                serviceId: node.id,
                                parentId: widget.parentNodeId,
                              ),
                            ),
                            const SizedBox(height: 8),
                          ] else ...[
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                              ),
                              child: FaqSection(faqs: faqs),
                            ),
                            Padding(
                              padding: const EdgeInsets.only(left: 20, top: 6),
                              child: AskQuestionLink(
                                serviceId: node.id,
                                parentId: widget.parentNodeId,
                              ),
                            ),
                            const SizedBox(height: 8),
                          ],
                          _AccordionSection(
                            label: node.reviewCount > 0
                                ? 'Reviews (${node.reviewCount})'
                                : 'Reviews',
                            isLast: true,
                            child: ServiceReviewsSection(
                              serviceId: node.id,
                              showHeader: false,
                            ),
                          ),
                        ],
                        if (!node.hasChildren && !node.isBookable)
                          const _ComingSoonBanner(),
                        SizedBox(height: node.isLeafBookable ? 100 : 40),
                      ],
                    ),
                  ),
                ),
                // Sticky booking bar
                if (node.isLeafBookable)
                  (availChecking || isUnavailable || isEffectivelyHidden)
                      ? CatalogUnavailabilityBar(
                          message: isUnavailable
                              ? (avail?.message ??
                                    node.relUnavailabilityMessage)
                              : null,
                          isChecking: availChecking,
                        )
                      : _NodeBookingBar(
                          node: node,
                          displayPrice: displayPrice,
                          priceAdjustment: _priceAdjustment,
                          addonsTotal: addonsTotal,
                          parentNodeId: widget.parentNodeId,
                          rootCategoryId: effectiveRootId,
                          attrs: attrs,
                          selections: _selections,
                          addOns: addOns,
                          selectedAddonIds: _addonQuantities.keys.toSet(),
                          addonQuantities: _addonQuantities,
                          amcPlan: _selectedAmcPlan,
                          amcQuantity: 1,
                          attrOptionPrice: selectedAttrPrice,
                          attrOptionOriginalPrice: selectedAttrOriginalPrice,
                          selectedAttributeLabel: selectedAttr?.name,
                          attrsLoading: attrsLoading,
                          attrQty: effectiveQty,
                          isUnavailable: isUnavailable,
                        ),
              ],
            ),
          ),
        ),
      );
    }

    // ── Mobile ───────────────────────────────────────────────────────────────
    return Scaffold(
      backgroundColor: _kBg,
      extendBodyBehindAppBar: hasHero,
      appBar: hasHero
          ? AppBar(
              backgroundColor: Colors.transparent,
              elevation: 0,
              scrolledUnderElevation: 0,
              surfaceTintColor: Colors.transparent,
              automaticallyImplyLeading: false,
            )
          : AppBar(
              title: Text(
                node.name,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 17,
                  color: _kInk,
                ),
              ),
              backgroundColor: _kBg,
              foregroundColor: _kInk,
              elevation: 0,
              scrolledUnderElevation: 1,
              surfaceTintColor: Colors.transparent,
              actions: [
                if (node.isLeafBookable)
                  HeartButton(serviceId: node.id, mini: false),
                const SizedBox(width: 4),
              ],
            ),
      body: CustomScrollView(
        slivers: [
          const SliverToBoxAdapter(child: SizedBox(height: 16)),
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // ── Hero photo ─────────────────────────────────────────────
                if (hasHero)
                  _MobileHero(
                    imageUrl: heroUrl!,
                    node: node,
                    showHeart: node.isLeafBookable,
                  ),

                // ── Service content header ─────────────────────────────────
                if (hasHero && node.isLeafBookable)
                  _ServiceContentBlock(
                    node: node,
                    displayPrice: displayPrice,
                    hasAdjustment: hasAdjustment,
                    startsAtPrice: startsAtPrice,
                  ),

                // ── Category hero fallback ─────────────────────────────────
                if (hasHero && !node.isLeafBookable)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 4),
                    child: Text(
                      node.name,
                      style: GoogleFonts.inter(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: _kInk,
                      ),
                    ),
                  ),

                // ── No-hero path ───────────────────────────────────────────
                if (!hasHero) ...[
                  if (!node.isRoot)
                    _Breadcrumb(
                      parentName: node.parentName ?? '',
                      nodeName: node.name,
                      onParentTap: () => context.pop(),
                    ),
                  _NodeInfoHeader(
                    node: node,
                    displayPrice: displayPrice,
                    hasAdjustment: hasAdjustment,
                    startsAtPrice: startsAtPrice,
                  ),
                ],

                // ── Attribute selection ────────────────────────────────────
                if (node.isLeafBookable && attrEntries.isNotEmpty)
                  _AttributeVariantSection(
                    attrs: attrEntries,
                    selectedAttrId: effectiveAttrId,
                    onAttrSelected: (id) => setState(() {
                      _selectedAttrId = id;
                      _addonQuantities.clear();
                    }),
                    quantities: _quantities,
                    onQtyChanged: _setQty,
                  ),

                // ── Children (category navigation) ─────────────────────────
                if (node.hasChildren)
                  (isUnavailable || isEffectivelyHidden)
                      ? CatalogUnavailabilityBanner(
                          message: isUnavailable
                              ? (avail?.message ??
                                    node.relUnavailabilityMessage)
                              : null,
                          isHidden: isEffectivelyHidden,
                        )
                      : _ChildrenSection(
                          node: node,
                          children: children,
                          rootCategoryId: effectiveRootId,
                        ),

                // ── Suggested Add-ons ──────────────────────────────────────
                if (node.isLeafBookable && addOns.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 24, 20, 12),
                    child: _SectionHeaderRow(title: 'Suggested Add-ons'),
                  ),
                  _InlineAddonCards(
                    addOns: addOns,
                    selectedIds: effectiveSelectedIds,
                    quantities: effectiveQuantities,
                    onToggle: _onAddonToggled,
                    onQtyChanged: _onAddonQtyChanged,
                    isWeb: false,
                  ),
                ],

                // ── AMC Plans ──────────────────────────────────────────────
                if (node.isLeafBookable)
                  Consumer(
                    builder: (ctx, ref, _) {
                      final plans = ref
                          .watch(amcPlansProvider(node.id))
                          .valueOrNull;
                      if (plans == null || plans.isEmpty) {
                        return const SizedBox.shrink();
                      }
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 24, 20, 12),
                            child: _SectionHeaderRow(title: 'AMC Plans'),
                          ),
                          _InlineAmcPlans(
                            serviceId: node.id,
                            selectedPlan: _selectedAmcPlan,
                            onPlanSelected: (plan) =>
                                setState(() => _selectedAmcPlan = plan),
                            regularPrice: node.basePrice,
                            isWeb: false,
                          ),
                        ],
                      );
                    },
                  ),

                // ── What's Included ───────────────────────────────────────
                if (node.isLeafBookable && node.includedItems.isNotEmpty)
                  _IncludedSection(items: node.includedItems),

                // ── What's Excluded ───────────────────────────────────────
                if (node.isLeafBookable && node.excludedItems.isNotEmpty)
                  _ExcludedSection(items: node.excludedItems),

                // ── Before & After ────────────────────────────────────────
                if (node.isLeafBookable && node.beforeAfterPairs.isNotEmpty)
                  _BeforeAfterSection(pairs: node.beforeAfterPairs),

                // ── Customer Content blocks ───────────────────────────────
                if (node.isLeafBookable && node.contentBlocks.isNotEmpty)
                  _ContentBlocksSection(blocks: node.contentBlocks),

                // ── Accordion: About / FAQs / Reviews ─────────────────────
                if (node.isLeafBookable) ...[
                  const SizedBox(height: 24),
                  _AccordionSection(
                    label: 'About this service',
                    isFirst: true,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(0, 4, 0, 14),
                      child: Text(
                        node.description?.isNotEmpty == true
                            ? node.description!
                            : 'No description available.',
                        style: const TextStyle(
                          fontSize: 13,
                          color: _kMuted,
                          height: 1.6,
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
                    child: Text(
                      'FAQs',
                      style: GoogleFonts.inter(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: _kInk,
                      ),
                    ),
                  ),
                  if (faqs.isEmpty) ...[
                    const Padding(
                      padding: EdgeInsets.fromLTRB(20, 0, 20, 4),
                      child: Text(
                        'No FAQs yet.',
                        style: TextStyle(fontSize: 13, color: _kMuted),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(left: 20, top: 2),
                      child: AskQuestionLink(
                        serviceId: node.id,
                        parentId: widget.parentNodeId,
                      ),
                    ),
                    const SizedBox(height: 8),
                  ] else ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: FaqSection(faqs: faqs),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(left: 20, top: 6),
                      child: AskQuestionLink(
                        serviceId: node.id,
                        parentId: widget.parentNodeId,
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  _AccordionSection(
                    label: node.reviewCount > 0
                        ? 'Reviews (${node.reviewCount})'
                        : 'Reviews',
                    isLast: true,
                    child: ServiceReviewsSection(
                      serviceId: node.id,
                      showHeader: false,
                    ),
                  ),
                ],

                // ── Coming Soon ────────────────────────────────────────────
                if (!node.hasChildren && !node.isBookable)
                  const _ComingSoonBanner(),

                SizedBox(height: node.isLeafBookable ? 100 : 40),
              ],
            ),
          ),
        ],
      ),

      // ── Sticky booking bar ────────────────────────────────────────────────
      bottomNavigationBar: node.isLeafBookable
          ? (availChecking || isUnavailable || isEffectivelyHidden)
                ? CatalogUnavailabilityBar(
                    message: isUnavailable
                        ? (avail?.message ?? node.relUnavailabilityMessage)
                        : null,
                    isChecking: availChecking,
                  )
                : _NodeBookingBar(
                    node: node,
                    displayPrice: displayPrice,
                    priceAdjustment: _priceAdjustment,
                    addonsTotal: addonsTotal,
                    parentNodeId: widget.parentNodeId,
                    rootCategoryId: effectiveRootId,
                    attrs: attrs,
                    selections: _selections,
                    addOns: addOns,
                    selectedAddonIds: _addonQuantities.keys.toSet(),
                    addonQuantities: _addonQuantities,
                    amcPlan: _selectedAmcPlan,
                    amcQuantity: 1,
                    attrOptionPrice: selectedAttrPrice,
                    attrOptionOriginalPrice: selectedAttrOriginalPrice,
                    selectedAttributeLabel: selectedAttr?.name,
                    attrsLoading: attrsLoading,
                    attrQty: effectiveQty,
                    isUnavailable: isUnavailable,
                  )
          : null,
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════════
// Deep-link recovery
// ═══════════════════════════════════════════════════════════════════════════════

class CatalogNodeFetchScreen extends ConsumerStatefulWidget {
  const CatalogNodeFetchScreen({super.key, required this.nodeId});
  final String nodeId;

  @override
  ConsumerState<CatalogNodeFetchScreen> createState() =>
      _CatalogNodeFetchScreenState();
}

class _CatalogNodeFetchScreenState
    extends ConsumerState<CatalogNodeFetchScreen> {
  bool _modalOpened = false;
  CatalogNodeModel? _node;

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(catalogNodeProvider(widget.nodeId));

    // Mobile: keep existing full-screen behavior unchanged.
    if (!kIsWeb) {
      return async.when(
        loading: () =>
            const Scaffold(body: Center(child: CircularProgressIndicator())),
        error: (_, _) => Scaffold(
          appBar: AppBar(),
          body: const Center(child: Text('Service not found.')),
        ),
        data: (node) {
          if (node == null) {
            return Scaffold(
              appBar: AppBar(),
              body: const Center(child: Text('Service not found.')),
            );
          }
          return CatalogNodeScreen(node: node);
        },
      );
    }

    // Web: use the same floating modal as the normal catalog View Details flow.
    // CategoryExplorerScreen provides the app background; the modal opens on top.
    if (!_modalOpened && async.hasValue && async.value != null) {
      _node = async.value;
      _modalOpened = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_node!.isLeafBookable) openCatalogNode(context, _node!);
        // Non-bookable: CategoryExplorerScreen(initialNode: _node) already renders the correct UI.
      });
    }

    if (_node != null) {
      return CategoryExplorerScreen(initialNode: _node);
    }

    return const Scaffold(body: Center(child: CircularProgressIndicator()));
  }
}

// ═══════════════════════════════════════════════════════════════════════════════
// Sheet hero: 220px photo + close + optional heart (used inside inSheet mode)
// ═══════════════════════════════════════════════════════════════════════════════

class _SheetHero extends StatelessWidget {
  const _SheetHero({required this.imageUrl, required this.node});
  final String imageUrl;
  final CatalogNodeModel node;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 220,
      child: Stack(
        fit: StackFit.expand,
        children: [
          _HeroImage(url: imageUrl),
          if (node.isLeafBookable)
            Positioned(
              top: 14,
              right: 14,
              child: Container(
                width: 36,
                height: 36,
                decoration: const BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: HeartButton(serviceId: node.id, mini: true),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════════
// Mobile hero: 260px photo + overlay buttons
// ═══════════════════════════════════════════════════════════════════════════════

class _MobileHero extends StatelessWidget {
  const _MobileHero({
    required this.imageUrl,
    required this.node,
    required this.showHeart,
  });

  final String imageUrl;
  final CatalogNodeModel node;
  final bool showHeart;

  @override
  Widget build(BuildContext context) {
    final statusBarH = MediaQuery.of(context).padding.top;
    final totalH = statusBarH + 260.0;

    return SizedBox(
      height: totalH,
      child: Stack(
        fit: StackFit.expand,
        children: [
          _HeroImage(url: imageUrl),

          // Back
          Positioned(
            top: statusBarH + 16,
            left: 16,
            child: _CircleNavBtn(
              icon: Icons.arrow_back_rounded,
              onTap: () => Navigator.of(context).maybePop(),
            ),
          ),

          // Heart (shifted left to make room for X close button)
          if (showHeart)
            Positioned(
              top: statusBarH + 16,
              right: 58,
              child: Container(
                width: 36,
                height: 36,
                decoration: const BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: HeartButton(serviceId: node.id, mini: true),
                ),
              ),
            ),

          // X close button — top-right, bookable services only
          if (showHeart)
            Positioned(
              top: statusBarH + 16,
              right: 16,
              child: _CircleNavBtn(
                icon: Icons.close_rounded,
                onTap: () => Navigator.of(context).maybePop(),
              ),
            ),

          // Counter pill
          Positioned(
            bottom: 14,
            right: 16,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
              decoration: BoxDecoration(
                color: const Color(0xFF1A1714).withAlpha(166),
                borderRadius: BorderRadius.circular(100),
              ),
              child: const Text(
                '1/6',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  height: 1.4,
                ),
              ),
            ),
          ),

          // Dot indicators
          Positioned(
            bottom: 16,
            left: 0,
            right: 0,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 16,
                  height: 4,
                  decoration: BoxDecoration(
                    color: _kGold,
                    borderRadius: BorderRadius.circular(100),
                  ),
                ),
                const SizedBox(width: 5),
                Container(
                  width: 4,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white.withAlpha(180),
                    borderRadius: BorderRadius.circular(100),
                  ),
                ),
                const SizedBox(width: 5),
                Container(
                  width: 4,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white.withAlpha(180),
                    borderRadius: BorderRadius.circular(100),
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

class _CircleNavBtn extends StatelessWidget {
  const _CircleNavBtn({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 36,
          height: 36,
          decoration: const BoxDecoration(
            color: Colors.white,
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 18, color: _kInk),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════════
// Service content block (below hero on mobile)
// badge → title → rating → description → price row
// ═══════════════════════════════════════════════════════════════════════════════

class _ServiceContentBlock extends StatelessWidget {
  const _ServiceContentBlock({
    required this.node,
    required this.displayPrice,
    required this.hasAdjustment,
    this.startsAtPrice,
  });

  final CatalogNodeModel node;
  final double displayPrice;
  final bool hasAdjustment;
  final double? startsAtPrice;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Category badge
          if (node.parentName?.isNotEmpty == true) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: _kInk,
                borderRadius: BorderRadius.circular(100),
              ),
              child: Text(
                node.parentName!,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  height: 1.3,
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],

          // Title
          Text(
            node.name,
            style: GoogleFonts.inter(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: _kInk,
              height: 1.2,
            ),
          ),
          const SizedBox(height: 6),

          // Rating row
          if (node.rating > 0)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  const Text(
                    '★',
                    style: TextStyle(color: _kGold, fontSize: 13),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    node.rating.toStringAsFixed(1),
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: _kInk,
                    ),
                  ),
                  if (node.reviewCount > 0) ...[
                    const SizedBox(width: 4),
                    Text(
                      '(${node.reviewCount} reviews)',
                      style: const TextStyle(fontSize: 13, color: _kMuted2),
                    ),
                  ],
                ],
              ),
            ),

          // Price row
          if (node.basePrice != null || startsAtPrice != null)
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  startsAtPrice != null ? 'Starts at' : 'From',
                  style: const TextStyle(fontSize: 13, color: _kMuted2),
                ),
                const SizedBox(width: 8),
                Text(
                  '₹${(startsAtPrice ?? displayPrice).toInt()}',
                  style: GoogleFonts.inter(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: _kInk,
                    height: 1.0,
                  ),
                ),
                if (node.hasDiscount && startsAtPrice == null) ...[
                  const SizedBox(width: 8),
                  Text(
                    '₹${node.basePrice!.toInt()}',
                    style: const TextStyle(
                      fontSize: 14,
                      color: _kMuted2,
                      decoration: TextDecoration.lineThrough,
                      decorationColor: _kMuted2,
                    ),
                  ),
                ],
                if (hasAdjustment && startsAtPrice == null) ...[
                  const SizedBox(width: 8),
                  const Text(
                    'incl. add-ons',
                    style: TextStyle(fontSize: 12, color: _kMuted2),
                  ),
                ],
              ],
            ),
          if (node.warrantyEnabled && node.warrantyDays != null) ...[
            const SizedBox(height: 10),
            WarrantyBadge(
              warrantyDays: node.warrantyDays!,
              warrantyCovers: node.warrantyCovers,
              warrantyExclusions: node.warrantyExclusions,
            ),
          ],
          const SizedBox(height: 4),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════════
// Section header row
// ═══════════════════════════════════════════════════════════════════════════════

class _SectionHeaderRow extends StatelessWidget {
  const _SectionHeaderRow({required this.title});
  final String title;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          title,
          style: GoogleFonts.inter(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: _kInk,
          ),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════════
// Inline add-on cards
// Mobile: horizontal scroll, 110px cards with image-top design
// Web: 4-column grid with thumbnail-left design
// ═══════════════════════════════════════════════════════════════════════════════

class _InlineAddonCards extends ConsumerWidget {
  const _InlineAddonCards({
    required this.addOns,
    required this.selectedIds,
    required this.quantities,
    required this.onToggle,
    required this.onQtyChanged,
    required this.isWeb,
  });

  final List<AddOnModel> addOns;
  final Set<String> selectedIds;
  // Unified qty map: non-global from parent, global from globalCartAddonsProvider.
  final Map<String, int> quantities;
  final void Function(String, bool) onToggle;
  final void Function(String, int) onQtyChanged;
  final bool isWeb;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (isWeb) {
      return Column(
        children: addOns
            .map(
              (a) => _AddonWebRow(
                addOn: a,
                isSelected: selectedIds.contains(a.id),
                quantity: quantities[a.id] ?? 1,
                onToggle: (sel) {
                  if (a.isGlobal) {
                    ref.read(globalCartAddonsProvider.notifier).toggle(a);
                  } else {
                    onToggle(a.id, sel);
                  }
                },
                onQtyChanged: (qty) {
                  if (a.isGlobal) {
                    ref
                        .read(globalCartAddonsProvider.notifier)
                        .setQuantity(a.id, qty);
                  } else {
                    onQtyChanged(a.id, qty);
                  }
                },
              ),
            )
            .toList(),
      );
    }

    return HorizontalCarousel(
      height: 230,
      itemCount: addOns.length,
      scrollStep: 3 * (160.0 + 12.0),
      padding: const EdgeInsets.symmetric(horizontal: 20),
      itemBuilder: (_, i) => Padding(
        padding: EdgeInsets.only(right: i < addOns.length - 1 ? 12 : 0),
        child: _AddonMobileCard(
          addOn: addOns[i],
          isSelected: selectedIds.contains(addOns[i].id),
          quantity: quantities[addOns[i].id] ?? 1,
          onToggle: (sel) {
            if (addOns[i].isGlobal) {
              ref.read(globalCartAddonsProvider.notifier).toggle(addOns[i]);
            } else {
              onToggle(addOns[i].id, sel);
            }
          },
          onQtyChanged: (qty) {
            if (addOns[i].isGlobal) {
              ref
                  .read(globalCartAddonsProvider.notifier)
                  .setQuantity(addOns[i].id, qty);
            } else {
              onQtyChanged(addOns[i].id, qty);
            }
          },
        ),
      ),
    );
  }
}

// Mobile add-on card: 160px wide, image top
class _AddonMobileCard extends StatefulWidget {
  const _AddonMobileCard({
    required this.addOn,
    required this.isSelected,
    required this.quantity,
    required this.onToggle,
    required this.onQtyChanged,
  });

  final AddOnModel addOn;
  final bool isSelected;
  final int quantity;
  final ValueChanged<bool> onToggle;
  final ValueChanged<int> onQtyChanged;

  @override
  State<_AddonMobileCard> createState() => _AddonMobileCardState();
}

class _AddonMobileCardState extends State<_AddonMobileCard> {
  @override
  Widget build(BuildContext context) {
    final sel = widget.isSelected;
    final qty = widget.quantity;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () => widget.onToggle(!sel),
        child: SizedBox(
          width: 160,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Image area
              AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                height: 120,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: sel
                      ? Border.all(color: _kGold, width: 1.5)
                      : Border.all(color: _kBorder, width: 0.8),
                  color: sel
                      ? const Color(0xFFFDF2D9)
                      : const Color(0xFFEAE3D4),
                  gradient: sel
                      ? null
                      : const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFFF1ECE1), Color(0xFFEAE3D4)],
                        ),
                ),
                child: sel
                    ? const Center(
                        child: Icon(
                          Icons.check_rounded,
                          color: _kGold,
                          size: 28,
                        ),
                      )
                    : null,
              ),
              const SizedBox(height: 6),

              // Name
              Text(
                widget.addOn.name,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: _kInk,
                  height: 1.3,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 4),

              // Price + toggle/qty row
              if (sel)
                Row(
                  children: [
                    Text(
                      '₹${(widget.addOn.finalPrice * qty).toInt()}',
                      style: const TextStyle(fontSize: 11, color: _kMuted),
                    ),
                    const Spacer(),
                    _MiniQtyStepper(
                      qty: qty,
                      onDecrement: () => widget.onQtyChanged(qty - 1),
                      onIncrement: () => widget.onQtyChanged(qty + 1),
                    ),
                  ],
                )
              else
                Row(
                  children: [
                    Text(
                      '₹${widget.addOn.finalPrice.toInt()}',
                      style: const TextStyle(fontSize: 11, color: _kMuted),
                    ),
                    if (widget.addOn.hasDiscount) ...[
                      const SizedBox(width: 4),
                      Text(
                        '₹${widget.addOn.price.toInt()}',
                        style: const TextStyle(
                          fontSize: 10,
                          color: _kMuted2,
                          decoration: TextDecoration.lineThrough,
                          decorationColor: _kMuted2,
                        ),
                      ),
                    ],
                    const Spacer(),
                    MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: GestureDetector(
                        onTap: () => widget.onToggle(true),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 150),
                          width: 20,
                          height: 20,
                          decoration: const BoxDecoration(
                            color: Color(0xFFECE7DE),
                            shape: BoxShape.circle,
                          ),
                          child: const Center(
                            child: Icon(
                              Icons.add_rounded,
                              size: 12,
                              color: _kInk,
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
      ),
    );
  }
}

// Compact inline qty stepper for catalog node cards
class _MiniQtyStepper extends StatelessWidget {
  final int qty;
  final VoidCallback onDecrement;
  final VoidCallback onIncrement;

  const _MiniQtyStepper({
    required this.qty,
    required this.onDecrement,
    required this.onIncrement,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          onTap: onDecrement,
          child: Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              color: _kGold.withAlpha(30),
              shape: BoxShape.circle,
            ),
            child: const Center(
              child: Icon(Icons.remove_rounded, size: 10, color: _kGold),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5),
          child: Text(
            '$qty',
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: _kInk,
            ),
          ),
        ),
        GestureDetector(
          onTap: onIncrement,
          child: Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              color: _kGold.withAlpha(30),
              shape: BoxShape.circle,
            ),
            child: const Center(
              child: Icon(Icons.add_rounded, size: 10, color: _kGold),
            ),
          ),
        ),
      ],
    );
  }
}

// Web add-on row: [thumbnail 44px | name+price | qty controls / "+" button]
class _AddonWebRow extends StatelessWidget {
  const _AddonWebRow({
    required this.addOn,
    required this.isSelected,
    required this.quantity,
    required this.onToggle,
    required this.onQtyChanged,
  });

  final AddOnModel addOn;
  final bool isSelected;
  final int quantity;
  final ValueChanged<bool> onToggle;
  final ValueChanged<int> onQtyChanged;

  @override
  Widget build(BuildContext context) {
    final qty = quantity;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        children: [
          // Thumbnail
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFFF1ECE1), Color(0xFFEAE3D4)],
              ),
            ),
          ),
          const SizedBox(width: 10),

          // Name + price
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  addOn.name,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: _kInk,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (addOn.hasDiscount)
                  Text(
                    '₹${addOn.price.toInt()}',
                    style: const TextStyle(
                      fontSize: 11,
                      color: _kMuted2,
                      decoration: TextDecoration.lineThrough,
                      decorationColor: _kMuted2,
                    ),
                  ),
                Text(
                  isSelected
                      ? '₹${(addOn.finalPrice * qty).toInt()}'
                      : '₹${addOn.finalPrice.toInt()}',
                  style: const TextStyle(fontSize: 12, color: _kMuted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),

          // Qty stepper when selected, "+" circle when not
          if (isSelected)
            _MiniQtyStepper(
              qty: qty,
              onDecrement: () => onQtyChanged(qty - 1),
              onIncrement: () => onQtyChanged(qty + 1),
            )
          else
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () => onToggle(true),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  width: 22,
                  height: 22,
                  decoration: const BoxDecoration(
                    color: Color(0xFFECE7DE),
                    shape: BoxShape.circle,
                  ),
                  child: const Center(
                    child: Icon(Icons.add_rounded, size: 13, color: _kInk),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════════
// Inline AMC plan cards (replaces bottom-sheet trigger)
// ═══════════════════════════════════════════════════════════════════════════════

class _InlineAmcPlans extends ConsumerWidget {
  const _InlineAmcPlans({
    required this.serviceId,
    required this.selectedPlan,
    required this.onPlanSelected,
    this.regularPrice,
    required this.isWeb,
  });

  final String serviceId;
  final AmcPlanModel? selectedPlan;
  final void Function(AmcPlanModel?) onPlanSelected;
  final double? regularPrice;
  final bool isWeb;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final amcAsync = ref.watch(amcPlansProvider(serviceId));

    return amcAsync.when(
      loading: () => const SizedBox.shrink(),
      error: (_, _) => const SizedBox.shrink(),
      data: (plans) {
        if (plans.isEmpty) return const SizedBox.shrink();

        final padding = isWeb
            ? const EdgeInsets.symmetric(horizontal: 0)
            : const EdgeInsets.symmetric(horizontal: 20);

        return Padding(
          padding: padding,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: plans
                .take(2)
                .map((plan) {
                  final isSelected = selectedPlan?.id == plan.id;
                  final isFirst = plans.indexOf(plan) == 0;
                  return [
                    Expanded(
                      child: _AmcPlanCard(
                        plan: plan,
                        isSelected: isSelected,
                        isPopular: isFirst,
                        onTap: () => onPlanSelected(isSelected ? null : plan),
                      ),
                    ),
                    if (plan != plans.take(2).last) const SizedBox(width: 12),
                  ];
                })
                .expand((w) => w)
                .toList(),
          ),
        );
      },
    );
  }
}

class _AmcPlanCard extends StatelessWidget {
  const _AmcPlanCard({
    required this.plan,
    required this.isSelected,
    required this.isPopular,
    required this.onTap,
  });

  final AmcPlanModel plan;
  final bool isSelected;
  final bool isPopular;
  final VoidCallback onTap;

  List<String> get _features {
    final f = <String>[
      '✓ ${plan.numVisits} ${plan.numVisits == 1 ? 'Visit' : 'Visits'} / ${plan.packageDurationLabel}',
      '✓ ${plan.serviceIntervalLabel} schedule',
    ];
    if (plan.discountValue > 0) {
      if (plan.discountType == 'percentage') {
        f.add('✓ ${plan.discountValue.toInt()}% off on repairs');
      } else {
        f.add('✓ ₹${plan.discountValue.toInt()} discount');
      }
    }
    return f;
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: isSelected ? _kAmcPopularBg : Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: isSelected
                    ? Border.all(color: _kGold, width: 1.5)
                    : Border.all(color: _kBorder, width: 1),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Space for "Popular" badge
                  if (isPopular) const SizedBox(height: 4),

                  // Title + selection indicator
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          plan.planName,
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: _kInk,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      isSelected
                          ? Container(
                              width: 18,
                              height: 18,
                              decoration: const BoxDecoration(
                                color: _kInk,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.check_rounded,
                                size: 10,
                                color: Colors.white,
                              ),
                            )
                          : Container(
                              width: 18,
                              height: 18,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(color: _kBorder, width: 1.5),
                              ),
                            ),
                    ],
                  ),

                  // Features
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: _features
                          .map(
                            (f) => Text(
                              f,
                              style: const TextStyle(
                                fontSize: 11,
                                color: _kMuted,
                                height: 1.7,
                              ),
                            ),
                          )
                          .toList(),
                    ),
                  ),

                  // Price
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (plan.discountAmount > 0)
                        Text(
                          '₹${plan.originalTotal.toInt()}',
                          style: const TextStyle(
                            fontSize: 11,
                            color: _kMuted2,
                            decoration: TextDecoration.lineThrough,
                            decorationColor: _kMuted2,
                          ),
                        ),
                      RichText(
                        text: TextSpan(
                          children: [
                            TextSpan(
                              text: '₹${plan.finalPrice.toInt()}',
                              style: GoogleFonts.inter(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: _kInk,
                              ),
                            ),
                            TextSpan(
                              text: ' / ${plan.packageDurationLabel}',
                              style: const TextStyle(
                                fontSize: 11,
                                color: _kMuted2,
                                fontWeight: FontWeight.w400,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            // "Popular" badge
            if (isPopular)
              Positioned(
                top: -9,
                left: 14,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: _kGold,
                    borderRadius: BorderRadius.circular(100),
                  ),
                  child: const Text(
                    'Popular',
                    style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                      color: _kInk,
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

// ═══════════════════════════════════════════════════════════════════════════════
// Accordion section
// ═══════════════════════════════════════════════════════════════════════════════

class _AccordionSection extends StatefulWidget {
  const _AccordionSection({
    required this.label,
    required this.child,
    this.isFirst = false,
    this.isLast = false,
  });

  final String label;
  final Widget child;
  final bool isFirst;
  final bool isLast;

  @override
  State<_AccordionSection> createState() => _AccordionSectionState();
}

class _AccordionSectionState extends State<_AccordionSection> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: () => setState(() => _open = !_open),
              behavior: HitTestBehavior.opaque,
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 14),
                decoration: BoxDecoration(
                  border: Border(
                    top: const BorderSide(color: _kBorder, width: 1),
                    bottom: widget.isLast && !_open
                        ? const BorderSide(color: _kBorder, width: 1)
                        : BorderSide.none,
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.label,
                        style: GoogleFonts.inter(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: _kInk,
                        ),
                      ),
                    ),
                    AnimatedRotation(
                      turns: _open ? 0.5 : 0.0,
                      duration: const Duration(milliseconds: 180),
                      child: const Text(
                        '⌄',
                        style: TextStyle(
                          fontSize: 18,
                          color: _kMuted2,
                          height: 1,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          AnimatedCrossFade(
            alignment: Alignment.topLeft,
            firstChild: const SizedBox.shrink(),
            secondChild: Container(
              decoration: widget.isLast
                  ? const BoxDecoration(
                      border: Border(
                        bottom: BorderSide(color: _kBorder, width: 1),
                      ),
                    )
                  : null,
              child: widget.child,
            ),
            crossFadeState: _open
                ? CrossFadeState.showSecond
                : CrossFadeState.showFirst,
            duration: const Duration(milliseconds: 200),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════════
// Hero image
// ═══════════════════════════════════════════════════════════════════════════════

class _HeroImage extends StatelessWidget {
  const _HeroImage({required this.url});
  final String url;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Image.network(
          url,
          fit: BoxFit.cover,
          loadingBuilder: (_, child, p) =>
              p == null ? child : const ColoredBox(color: Color(0xFFEAE3D4)),
          errorBuilder: (_, _, _) => const _StripedBox(),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Container(
            height: 80,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.transparent, Colors.black.withAlpha(80)],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════════
// Breadcrumb (no-hero path)
// ═══════════════════════════════════════════════════════════════════════════════

class _Breadcrumb extends StatelessWidget {
  const _Breadcrumb({
    required this.parentName,
    required this.nodeName,
    required this.onParentTap,
  });
  final String parentName;
  final String nodeName;
  final VoidCallback onParentTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
      child: Row(
        children: [
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: onParentTap,
              child: Text(
                parentName,
                style: const TextStyle(
                  fontSize: 12,
                  color: _kMuted2,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 6),
            child: Icon(Icons.chevron_right_rounded, size: 14, color: _kMuted2),
          ),
          Expanded(
            child: Text(
              nodeName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                color: _kInk,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════════
// Node info header (no-hero path)
// ═══════════════════════════════════════════════════════════════════════════════

class _NodeInfoHeader extends StatelessWidget {
  const _NodeInfoHeader({
    required this.node,
    required this.displayPrice,
    required this.hasAdjustment,
    this.startsAtPrice,
  });
  final CatalogNodeModel node;
  final double displayPrice;
  final double? startsAtPrice;
  final bool hasAdjustment;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (node.parentName?.isNotEmpty == true) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: _kInk,
                borderRadius: BorderRadius.circular(100),
              ),
              child: Text(
                node.parentName!,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],
          Text(
            node.name,
            style: GoogleFonts.inter(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              color: _kInk,
              height: 1.2,
            ),
          ),
          const SizedBox(height: 8),
          if (node.rating > 0)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                children: [
                  const Text(
                    '★',
                    style: TextStyle(color: _kGold, fontSize: 13),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    node.rating.toStringAsFixed(1),
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: _kInk,
                    ),
                  ),
                  if (node.reviewCount > 0) ...[
                    const SizedBox(width: 4),
                    Text(
                      '(${node.reviewCount})',
                      style: const TextStyle(fontSize: 12, color: _kMuted2),
                    ),
                  ],
                ],
              ),
            ),
          if (node.isLeafBookable &&
              (node.basePrice != null || startsAtPrice != null))
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  startsAtPrice != null ? 'Starts at' : 'From',
                  style: const TextStyle(fontSize: 13, color: _kMuted2),
                ),
                const SizedBox(width: 8),
                Text(
                  '₹${(startsAtPrice ?? displayPrice).toInt()}',
                  style: GoogleFonts.inter(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: _kInk,
                    height: 1.0,
                  ),
                ),
                if (node.hasDiscount && startsAtPrice == null) ...[
                  const SizedBox(width: 8),
                  Text(
                    '₹${node.basePrice!.toInt()}',
                    style: const TextStyle(
                      fontSize: 14,
                      color: _kMuted2,
                      decoration: TextDecoration.lineThrough,
                      decorationColor: _kMuted2,
                    ),
                  ),
                ],
                if (hasAdjustment && startsAtPrice == null) ...[
                  const SizedBox(width: 8),
                  const Text(
                    'incl. add-ons',
                    style: TextStyle(fontSize: 12, color: _kMuted2),
                  ),
                ],
              ],
            ),
          if (node.warrantyEnabled && node.warrantyDays != null) ...[
            const SizedBox(height: 10),
            WarrantyBadge(
              warrantyDays: node.warrantyDays!,
              warrantyCovers: node.warrantyCovers,
              warrantyExclusions: node.warrantyExclusions,
            ),
          ],
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════════
// Children section (category navigation)
// ═══════════════════════════════════════════════════════════════════════════════

class _ChildrenSection extends StatelessWidget {
  const _ChildrenSection({
    required this.node,
    required this.children,
    this.rootCategoryId,
  });
  final CatalogNodeModel node;
  final List<CatalogNodeModel> children;
  final String? rootCategoryId;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 28, 20, 4),
          child: Text(
            node.isRoot ? 'All Services' : 'Browse ${node.name}',
            style: GoogleFonts.inter(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: _kInk,
            ),
          ),
        ),
        if (children.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            child: Text(
              'Loading...',
              style: TextStyle(color: _kMuted2, fontSize: 13),
            ),
          )
        else
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            itemCount: children.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (ctx, i) => _ChildListItem(
              node: children[i],
              parentNodeId: node.id,
              onTap: () => openCatalogNode(
                ctx,
                children[i],
                parentId: node.id,
                rootCategoryId: node.isRoot ? node.id : rootCategoryId,
              ),
            ),
          ),
        const SizedBox(height: 8),
      ],
    );
  }
}

// ── Child list item ───────────────────────────────────────────────────────────

class _ChildListItem extends StatefulWidget {
  const _ChildListItem({
    required this.node,
    required this.onTap,
    this.parentNodeId,
  });
  final CatalogNodeModel node;
  final VoidCallback onTap;
  final String? parentNodeId;

  @override
  State<_ChildListItem> createState() => _ChildListItemState();
}

class _ChildListItemState extends State<_ChildListItem> {
  bool _pressed = false;
  bool _navigating = false;

  void _navigate() {
    if (_navigating) return;
    _navigating = true;
    widget.onTap();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _navigating = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    final imageUrl = ServiceImageRegistry.resolve(node.imageUrl, node.name);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: _navigate,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _kBorder, width: 0.8),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withAlpha(_pressed ? 8 : 14),
                blurRadius: _pressed ? 4 : 12,
                offset: Offset(0, _pressed ? 1 : 4),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(15),
            child: Row(
              children: [
                SizedBox(
                  width: 90,
                  height: 90,
                  child: imageUrl != null
                      ? Image.network(
                          imageUrl,
                          fit: BoxFit.cover,
                          loadingBuilder: (_, child, p) => p == null
                              ? child
                              : const ColoredBox(color: Color(0xFFEEEEEE)),
                          errorBuilder: (_, _, _) => Container(
                            color: AppColors.goldLight,
                            alignment: Alignment.center,
                            child: const Icon(
                              Icons.home_repair_service_rounded,
                              size: 28,
                              color: AppColors.gold,
                            ),
                          ),
                        )
                      : Container(
                          color: AppColors.goldLight,
                          alignment: Alignment.center,
                          child: const Icon(
                            Icons.home_repair_service_rounded,
                            size: 28,
                            color: AppColors.gold,
                          ),
                        ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 14,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          node.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: _kInk,
                            height: 1.3,
                          ),
                        ),
                        if (node.relAvailabilityStatus == 'unavailable') ...[
                          const SizedBox(height: 3),
                          const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.pause_circle_outline_rounded,
                                size: 11,
                                color: Color(0xFFF59E0B),
                              ),
                              SizedBox(width: 3),
                              Text(
                                'Temporarily unavailable',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFFF59E0B),
                                ),
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            if (node.isLeafBookable &&
                                node.basePrice != null) ...[
                              Text(
                                '₹${node.basePrice!.toInt()}',
                                style: GoogleFonts.inter(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                  color: _kInk,
                                ),
                              ),
                              const SizedBox(width: 4),
                              const Text(
                                'onwards',
                                style: TextStyle(fontSize: 11, color: _kMuted2),
                              ),
                            ] else if (node.hasChildren)
                              Text(
                                '${node.childrenCount} ${node.childrenCount == 1 ? 'option' : 'options'}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: _kMuted,
                                ),
                              ),
                            if (node.estimatedDuration != null) ...[
                              const SizedBox(width: 8),
                              const Icon(
                                Icons.schedule_rounded,
                                size: 12,
                                color: _kMuted2,
                              ),
                              const SizedBox(width: 2),
                              Text(
                                '${node.estimatedDuration} min',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: _kMuted2,
                                ),
                              ),
                            ],
                          ],
                        ),
                        if (node.isLeafBookable && node.loyaltyEarnEnabled)
                          Consumer(
                            builder: (_, ref, _) {
                              final settings = ref
                                  .watch(loyaltySettingsProvider)
                                  .valueOrNull;
                              if (settings == null ||
                                  !settings.isEnabled ||
                                  !settings.earnEnabled) {
                                return const SizedBox.shrink();
                              }
                              final cfgAsync = ref.watch(
                                resolvedLoyaltyConfigProvider((
                                  serviceId: node.id,
                                  parentNodeId:
                                      widget.parentNodeId ?? node.parentId,
                                  customServiceId: null,
                                )),
                              );
                              if (!cfgAsync.hasValue) {
                                return const SizedBox.shrink();
                              }
                              final pts = computeLoyaltyPoints(
                                cfgAsync.valueOrNull,
                                settings,
                                node.basePrice ?? 0,
                              );
                              if (pts <= 0) return const SizedBox.shrink();
                              return Padding(
                                padding: const EdgeInsets.only(top: 5),
                                child: _LoyaltyEarnBadge(points: pts),
                              );
                            },
                          ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 14),
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: AppColors.surfaceVariant,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.chevron_right_rounded,
                      size: 20,
                      color: _kMuted,
                    ),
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

// ── Loyalty earn badge ────────────────────────────────────────────────────────

class _LoyaltyEarnBadge extends StatelessWidget {
  final int points;
  const _LoyaltyEarnBadge({required this.points});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: AppColors.gold.withAlpha(22),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.gold.withAlpha(60), width: 0.5),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.workspace_premium_rounded,
            size: 10,
            color: AppColors.gold,
          ),
          const SizedBox(width: 3),
          Text(
            'Earn $points Loyalty Points',
            style: const TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w700,
              color: AppColors.gold,
              height: 1.2,
              letterSpacing: 0.1,
            ),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════════
// Coming Soon
// ═══════════════════════════════════════════════════════════════════════════════

class _ComingSoonBanner extends StatelessWidget {
  const _ComingSoonBanner();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 32, 20, 8),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 20),
        decoration: BoxDecoration(
          color: AppColors.goldLight,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: AppColors.gold.withAlpha(60)),
        ),
        child: const Column(
          children: [
            Icon(Icons.schedule_rounded, size: 36, color: AppColors.gold),
            SizedBox(height: 12),
            Text(
              'Coming Soon',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: _kInk,
              ),
            ),
            SizedBox(height: 6),
            Text(
              'This service is not yet available for booking.\nCheck back soon.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: _kMuted, height: 1.55),
            ),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════════
// Sticky booking bar — gold pill CTA
// ═══════════════════════════════════════════════════════════════════════════════

class _NodeBookingBar extends ConsumerWidget {
  const _NodeBookingBar({
    required this.node,
    required this.displayPrice,
    required this.priceAdjustment,
    required this.addonsTotal,
    this.parentNodeId,
    this.rootCategoryId,
    required this.attrs,
    required this.selections,
    required this.addOns,
    required this.selectedAddonIds,
    this.addonQuantities = const {},
    this.amcPlan,
    this.amcQuantity = 1,
    this.attrOptionPrice,
    this.attrOptionOriginalPrice,
    this.selectedAttributeLabel,
    this.attrsLoading = false,
    this.attrQty = 1,
    required this.isUnavailable,
  });

  final CatalogNodeModel node;
  final double displayPrice;
  final double priceAdjustment;
  final double addonsTotal;
  final String? parentNodeId;
  final String? rootCategoryId;
  final List<ServiceAttributeModel> attrs;
  final Map<String, String> selections;
  final List<AddOnModel> addOns;
  // Non-global selected addon IDs only (global addons tracked separately).
  final Set<String> selectedAddonIds;
  final Map<String, int> addonQuantities;
  final AmcPlanModel? amcPlan;
  final int amcQuantity;
  // Non-null when the service has attribute variants and one is selected.
  final double? attrOptionPrice;
  final double? attrOptionOriginalPrice;
  // Name of the selected attribute variant (e.g. "Excess Cooling").
  final String? selectedAttributeLabel;
  // True while serviceAttributesProvider is still loading — prevents premature add-to-cart.
  final bool attrsLoading;
  // Quantity from the chip stepper for the selected variant (1 when no variants).
  final int attrQty;
  final bool isUnavailable;

  void _addToCart(BuildContext context, WidgetRef ref) {
    if (isUnavailable || attrsLoading) return;
    if (amcPlan == null &&
        attrOptionPrice == null &&
        node.basePrice == null &&
        node.finalPrice == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Price not set for this service')),
      );
      return;
    }
    // Only non-global addons go into the cart item.
    final nonGlobalAddOns = addOns.where((a) => !a.isGlobal).toList();
    final CartAddResult result;
    if (attrOptionPrice != null) {
      final selAddons = buildSelectedAddons(
        nonGlobalAddOns,
        selectedAddonIds,
        quantities: addonQuantities,
      );
      result = ref
          .read(cartProvider.notifier)
          .addToCart(
            node,
            unitPriceOverride: attrOptionPrice! + totalAddonsPrice(selAddons),
            originalUnitPrice: attrOptionOriginalPrice,
            addons: selAddons,
            parentNodeId: parentNodeId,
            rootCategoryId: rootCategoryId,
            amcPlan: amcPlan,
            amcQuantity: amcQuantity,
            selectedAttributeLabel: selectedAttributeLabel,
            quantity: attrQty,
          );
    } else if (amcPlan != null) {
      result = ref
          .read(cartProvider.notifier)
          .addToCart(
            node,
            priceAdjustment: 0.0,
            parentNodeId: parentNodeId,
            rootCategoryId: rootCategoryId,
            amcPlan: amcPlan,
            amcQuantity: amcQuantity,
          );
    } else {
      // Normal service: unitPriceOverride = discounted base + attr adj + non-global addons.
      final selAddons = buildSelectedAddons(
        nonGlobalAddOns,
        selectedAddonIds,
        quantities: addonQuantities,
      );
      result = ref
          .read(cartProvider.notifier)
          .addToCart(
            node,
            unitPriceOverride:
                (node.finalPrice ?? node.basePrice ?? 0.0) +
                priceAdjustment +
                totalAddonsPrice(selAddons),
            originalUnitPrice: node.hasDiscount ? node.basePrice : null,
            addons: selAddons,
            parentNodeId: parentNodeId,
            rootCategoryId: rootCategoryId,
          );
    }
    if (result == CartAddResult.newCartStarted)
      _showNewCartStartedSnackBar(context);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cartItems = ref.watch(cartProvider);

    // Determine whether the CURRENT configuration is already in the cart.
    final CartItem? cartItem;
    if (amcPlan != null) {
      cartItem = cartItems
          .where(
            (i) =>
                i.serviceId == node.id &&
                i.isAmc &&
                i.amcPlanId == amcPlan!.id &&
                (parentNodeId == null ||
                    i.parentNodeId == null ||
                    i.parentNodeId == parentNodeId),
          )
          .firstOrNull;
    } else if (attrOptionPrice != null) {
      // Attr service: effectiveBase = attrOptionPrice; selectedAddonIds = non-global only.
      cartItem = findMatchingCartItem(
        cartItems,
        serviceId: node.id,
        isAmc: false,
        addonIds: selectedAddonIds,
        effectiveBasePrice: attrOptionPrice!,
        parentNodeId: parentNodeId,
      );
    } else {
      cartItem = findMatchingCartItem(
        cartItems,
        serviceId: node.id,
        isAmc: false,
        addonIds: selectedAddonIds,
        effectiveBasePrice:
            (node.finalPrice ?? node.basePrice ?? 0.0) + priceAdjustment,
        parentNodeId: parentNodeId,
      );
    }
    final inCart = cartItem != null;

    return Container(
      padding: EdgeInsets.fromLTRB(
        20,
        14,
        20,
        14 + MediaQuery.of(context).padding.bottom,
      ),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: _kBorder, width: 1)),
      ),
      child: Row(
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                inCart ? 'Total' : 'From',
                style: const TextStyle(fontSize: 10, color: _kMuted2),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    attrOptionPrice != null
                        ? '₹${(displayPrice * attrQty).toInt()}'
                        : '₹${displayPrice.toInt()}',
                    style: GoogleFonts.inter(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: _kInk,
                      height: 1.1,
                    ),
                  ),
                  if (node.hasDiscount &&
                      attrOptionPrice == null &&
                      amcPlan == null) ...[
                    const SizedBox(width: 6),
                    Text(
                      '₹${node.basePrice!.toInt()}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: _kMuted2,
                        decoration: TextDecoration.lineThrough,
                        decorationColor: _kMuted2,
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
          const SizedBox(width: 12),
          Expanded(
            child: MouseRegion(
              cursor: attrsLoading
                  ? SystemMouseCursors.basic
                  : SystemMouseCursors.click,
              child: GestureDetector(
                onTap: attrsLoading
                    ? null
                    : inCart
                        ? () => openCheckout(context, ref)
                        : () => _addToCart(context, ref),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  decoration: BoxDecoration(
                    color: attrsLoading ? _kMuted2 : _kInk,
                    borderRadius: BorderRadius.circular(100),
                  ),
                  child: Center(
                    child: attrsLoading
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Text(
                            inCart ? '🛒  Proceed to Checkout' : '🛒  Add to Cart',
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════════
// Web scaffold — modal card layout
// ═══════════════════════════════════════════════════════════════════════════════

class _WebScaffold extends ConsumerWidget {
  const _WebScaffold({
    required this.node,
    required this.heroUrl,
    required this.hasHero,
    required this.children,
    required this.attrs,
    required this.addOns,
    required this.faqs,
    required this.displayPrice,
    required this.hasAdjustment,
    required this.isUnavailable,
    required this.isEffectivelyHidden,
    required this.avail,
    required this.availChecking,
    required this.priceAdjustment,
    required this.addonsTotal,
    required this.parentNodeId,
    this.rootCategoryId,
    required this.selections,
    required this.selectedAddonIds,
    required this.addonQuantities,
    required this.selectedAmcPlan,
    required this.onOptionSelected,
    required this.onAddonToggled,
    required this.onAddonQtyChanged,
    required this.onAmcPlanSelected,
    this.effectiveAttrId,
    this.onAttrSelected,
    this.selectedAttrPrice,
    this.selectedAttrOriginalPrice,
    this.startsAtPrice,
    this.inModal = false,
    this.quantities = const {},
    this.onQtyChanged,
    this.effectiveAttrQty = 1,
  });

  final CatalogNodeModel node;
  final String? heroUrl;
  final bool hasHero;
  final List<CatalogNodeModel> children;
  final List<ServiceAttributeModel> attrs;
  final List<AddOnModel> addOns;
  final List<FaqModel> faqs;
  final double displayPrice;
  final bool hasAdjustment;
  final bool isUnavailable;
  final bool isEffectivelyHidden;
  final dynamic avail;
  final bool availChecking;
  final double priceAdjustment;
  final double addonsTotal;
  final String? parentNodeId;
  final String? rootCategoryId;
  final Map<String, String> selections;
  final Set<String> selectedAddonIds;
  final Map<String, int> addonQuantities;
  final AmcPlanModel? selectedAmcPlan;
  final void Function(String, String, List<ServiceAttributeModel>)
  onOptionSelected;
  final void Function(String, bool) onAddonToggled;
  final void Function(String, int) onAddonQtyChanged;
  final void Function(AmcPlanModel?) onAmcPlanSelected;
  final String? effectiveAttrId;
  final void Function(String)? onAttrSelected;
  final double? selectedAttrPrice;
  final double? selectedAttrOriginalPrice;
  final double? startsAtPrice;
  final bool inModal;
  final Map<String, int> quantities;
  final void Function(String, int)? onQtyChanged;
  final int effectiveAttrQty;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cart = ref.watch(cartProvider);

    // Cart matching: for attr services match by unitPrice = selectedAttrPrice;
    // for normal services use the full effectiveBasePrice match.
    // Only non-global addons are stored in cart items.
    final nonGlobalAddonIds = selectedAddonIds
        .where((id) => addOns.any((a) => a.id == id && !a.isGlobal))
        .toSet();
    final nonGlobalQuantities = Map.fromEntries(
      addonQuantities.entries.where((e) => nonGlobalAddonIds.contains(e.key)),
    );
    final selectedAddons = buildSelectedAddons(
      addOns.where((a) => !a.isGlobal).toList(),
      nonGlobalAddonIds,
      quantities: nonGlobalQuantities,
    );
    final CartItem? cartItem;
    if (selectedAmcPlan != null) {
      cartItem = cart
          .where(
            (i) =>
                i.serviceId == node.id &&
                i.isAmc &&
                i.amcPlanId == selectedAmcPlan!.id &&
                (parentNodeId == null ||
                    i.parentNodeId == null ||
                    i.parentNodeId == parentNodeId),
          )
          .firstOrNull;
    } else if (selectedAttrPrice != null) {
      // Attr service: effectiveBase = selectedAttrPrice (addons embedded in unitPrice,
      // so item.effectiveBase = unitPrice - addonsTotal = selectedAttrPrice).
      cartItem = findMatchingCartItem(
        cart,
        serviceId: node.id,
        isAmc: false,
        addonIds: nonGlobalAddonIds,
        effectiveBasePrice: selectedAttrPrice!,
        parentNodeId: parentNodeId,
      );
    } else {
      cartItem = findMatchingCartItem(
        cart,
        serviceId: node.id,
        isAmc: false,
        addonIds: nonGlobalAddonIds,
        effectiveBasePrice:
            (node.finalPrice ?? node.basePrice ?? 0.0) + priceAdjustment,
        parentNodeId: parentNodeId,
      );
    }
    final inCart = cartItem != null;
    final cartQty = cartItem?.quantity ?? 1;

    void addToCart() {
      if (isUnavailable || availChecking) return;
      if (selectedAmcPlan == null &&
          selectedAttrPrice == null &&
          node.basePrice == null &&
          node.finalPrice == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Price not set for this service')),
        );
        return;
      }
      final CartAddResult result;
      if (selectedAttrPrice != null) {
        // Attribute service: embed non-global addons in unitPrice only.
        result = ref
            .read(cartProvider.notifier)
            .addToCart(
              node,
              unitPriceOverride: selectedAttrPrice! + addonsTotal,
              originalUnitPrice: selectedAttrOriginalPrice,
              addons: selectedAddons,
              parentNodeId: parentNodeId,
              rootCategoryId: rootCategoryId,
              amcPlan: selectedAmcPlan,
              amcQuantity: 1,
              quantity: effectiveAttrQty,
            );
      } else if (selectedAmcPlan != null) {
        result = ref
            .read(cartProvider.notifier)
            .addToCart(
              node,
              priceAdjustment: 0.0,
              parentNodeId: parentNodeId,
              rootCategoryId: rootCategoryId,
              amcPlan: selectedAmcPlan,
              amcQuantity: 1,
            );
      } else {
        // Normal service: unitPriceOverride = discounted base + attr adj + addons.
        result = ref
            .read(cartProvider.notifier)
            .addToCart(
              node,
              unitPriceOverride:
                  (node.finalPrice ?? node.basePrice ?? 0.0) +
                  priceAdjustment +
                  addonsTotal,
              originalUnitPrice: node.hasDiscount ? node.basePrice : null,
              addons: selectedAddons,
              parentNodeId: parentNodeId,
              rootCategoryId: rootCategoryId,
            );
      }
      if (result == CartAddResult.newCartStarted)
        _showNewCartStartedSnackBar(context);
    }

    final screenH = MediaQuery.sizeOf(context).height;

    final cardDecoration = BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
    );

    final header = _WebHeader(
      node: node,
      heroUrl: heroUrl,
      hasHero: hasHero,
      displayPrice: displayPrice,
      hasAdjustment: hasAdjustment,
      startsAtPrice: startsAtPrice,
      onClose: () => Navigator.of(context).maybePop(),
      showClose: !inModal,
    );

    final middleSections = <Widget>[
      if (node.isLeafBookable && attrs.any((a) => a.options.isNotEmpty))
        _AttributeVariantSection(
          attrs: attrs.where((a) => a.options.isNotEmpty).toList(),
          selectedAttrId: effectiveAttrId,
          onAttrSelected: onAttrSelected ?? (_) {},
          horizontalPadding: 28,
          quantities: quantities,
          onQtyChanged: onQtyChanged ?? (_, _) {},
        ),

      if (node.isLeafBookable && addOns.isNotEmpty)
        Container(
          padding: const EdgeInsets.fromLTRB(28, 24, 28, 24),
          decoration: const BoxDecoration(
            border: Border(
              top: BorderSide(color: _kBorder),
              bottom: BorderSide(color: _kBorder),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _SectionHeaderRow(title: 'Suggested Add-ons'),
              const SizedBox(height: 14),
              _WebAddonsGrid(
                addOns: addOns,
                selectedIds: selectedAddonIds,
                quantities: addonQuantities,
                onToggle: onAddonToggled,
                onQtyChanged: onAddonQtyChanged,
              ),
            ],
          ),
        ),

      Padding(
        padding: const EdgeInsets.fromLTRB(28, 24, 28, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (node.isLeafBookable)
              Consumer(
                builder: (ctx, ref, _) {
                  final plans = ref
                      .watch(amcPlansProvider(node.id))
                      .valueOrNull;
                  if (plans == null || plans.isEmpty) {
                    return const SizedBox.shrink();
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _SectionHeaderRow(title: 'AMC Plans'),
                      const SizedBox(height: 12),
                      _InlineAmcPlans(
                        serviceId: node.id,
                        selectedPlan: selectedAmcPlan,
                        onPlanSelected: onAmcPlanSelected,
                        regularPrice: node.basePrice,
                        isWeb: true,
                      ),
                      const SizedBox(height: 26),
                    ],
                  );
                },
              ),

            if (node.isLeafBookable) ...[
              Text(
                'About this service',
                style: GoogleFonts.inter(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: _kInk,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                node.description?.isNotEmpty == true
                    ? node.description!
                    : 'No description available.',
                style: const TextStyle(
                  fontSize: 13,
                  color: _kMuted,
                  height: 1.6,
                ),
              ),
              const SizedBox(height: 18),

              if (node.includedItems.isNotEmpty)
                _IncludedSection(items: node.includedItems),
              if (node.excludedItems.isNotEmpty)
                _ExcludedSection(items: node.excludedItems),
              if (node.beforeAfterPairs.isNotEmpty)
                _BeforeAfterSection(pairs: node.beforeAfterPairs),

              if (node.contentBlocks.isNotEmpty)
                _ContentBlocksSection(blocks: node.contentBlocks),

              Text(
                'FAQs',
                style: GoogleFonts.inter(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: _kInk,
                ),
              ),
              const SizedBox(height: 12),
              if (faqs.isEmpty) ...[
                const Text(
                  'No FAQs yet.',
                  style: TextStyle(fontSize: 13, color: _kMuted),
                ),
                const SizedBox(height: 6),
                AskQuestionLink(serviceId: node.id, parentId: parentNodeId),
                const SizedBox(height: 8),
              ] else ...[
                FaqSection(faqs: faqs),
                const SizedBox(height: 6),
                AskQuestionLink(serviceId: node.id, parentId: parentNodeId),
                const SizedBox(height: 12),
              ],

              const SizedBox(height: 8),
              Text(
                node.reviewCount > 0
                    ? 'Reviews (${node.reviewCount})'
                    : 'Reviews',
                style: GoogleFonts.inter(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: _kInk,
                ),
              ),
              const SizedBox(height: 12),
              ServiceReviewsSection(serviceId: node.id, showHeader: false),
              const SizedBox(height: 16),
            ],

            if (node.hasChildren)
              (isUnavailable || isEffectivelyHidden)
                  ? CatalogUnavailabilityBanner(
                      message: isUnavailable
                          ? (avail?.message ?? node.relUnavailabilityMessage)
                          : null,
                      isHidden: isEffectivelyHidden,
                    )
                  : _ChildrenSection(
                      node: node,
                      children: children,
                      rootCategoryId: rootCategoryId,
                    ),

            if (!node.hasChildren && !node.isBookable)
              const _ComingSoonBanner(),
          ],
        ),
      ),
    ];

    final footer = node.isLeafBookable
        ? (availChecking || isUnavailable || isEffectivelyHidden)
              ? CatalogUnavailabilityBar(
                  message: isUnavailable
                      ? (avail?.message ?? node.relUnavailabilityMessage)
                      : null,
                  isChecking: availChecking,
                )
              : Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 28,
                    vertical: 18,
                  ),
                  decoration: const BoxDecoration(
                    border: Border(top: BorderSide(color: _kBorder)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (inCart && cartItem.addons.isNotEmpty) ...[
                        ...cartItem.addons.map(
                          (a) => Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Row(
                              children: [
                                Text(
                                  '+ ${a.addonName}',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: _kMuted,
                                  ),
                                ),
                                const Spacer(),
                                Text(
                                  '₹${a.addonPrice.toInt()}',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: _kMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],
                      Row(
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                inCart ? 'Total' : 'From',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: _kMuted2,
                                ),
                              ),
                              Text(
                                selectedAttrPrice != null
                                    ? '₹${(displayPrice * effectiveAttrQty).toInt()}'
                                    : '₹${(displayPrice * cartQty).toInt()}',
                                style: GoogleFonts.inter(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800,
                                  color: _kInk,
                                  height: 1.1,
                                ),
                              ),
                            ],
                          ),
                          const Spacer(),
                          // When variants present, chip stepper handles qty — hide web stepper.
                          if (inCart && selectedAttrPrice == null) ...[
                            _WebQtyStepper(
                              quantity: cartQty,
                              onDecrement: () => ref
                                  .read(cartProvider.notifier)
                                  .updateQuantity(
                                    cartItem!.bookingId,
                                    cartQty - 1,
                                  ),
                              onIncrement: () => ref
                                  .read(cartProvider.notifier)
                                  .updateQuantity(
                                    cartItem!.bookingId,
                                    cartQty + 1,
                                  ),
                            ),
                            const SizedBox(width: 12),
                          ],
                          if (inCart && selectedAttrPrice == null)
                            MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: GestureDetector(
                                onTap: () => Navigator.of(context).maybePop(),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 24,
                                    vertical: 13,
                                  ),
                                  decoration: BoxDecoration(
                                    color: _kInk,
                                    borderRadius: BorderRadius.circular(100),
                                  ),
                                  child: Text(
                                    'Done',
                                    style: GoogleFonts.inter(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                            )
                          else
                            MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: GestureDetector(
                                onTap: addToCart,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 24,
                                    vertical: 13,
                                  ),
                                  decoration: BoxDecoration(
                                    color: _kInk,
                                    borderRadius: BorderRadius.circular(100),
                                  ),
                                  child: Text(
                                    inCart && selectedAttrPrice != null
                                        ? '🛒  Update Cart'
                                        : '🛒  Add to Cart',
                                    style: GoogleFonts.inter(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                )
        : null;

    if (inModal) {
      return Material(
        type: MaterialType.transparency,
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 920,
                maxHeight: screenH - 48,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 20,
                ),
                child: Stack(
                  children: [
                    Container(
                      decoration: cardDecoration,
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: SingleChildScrollView(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [header, ...middleSections],
                              ),
                            ),
                          ),
                          ?footer,
                        ],
                      ),
                    ),
                    if (node.isLeafBookable)
                      Positioned(
                        top: 12,
                        right: 54,
                        child: Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: const Color(0xFFF2EFE9),
                            borderRadius: BorderRadius.circular(100),
                          ),
                          child: Center(
                            child: HeartButton(serviceId: node.id, mini: true),
                          ),
                        ),
                      ),
                    Positioned(
                      top: 12,
                      right: 12,
                      child: MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: GestureDetector(
                          onTap: () => Navigator.of(context).maybePop(),
                          child: Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: const Color(0xFFF2EFE9),
                              borderRadius: BorderRadius.circular(100),
                            ),
                            child: const Icon(
                              Icons.close_rounded,
                              size: 16,
                              color: _kInk,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: _kBg,
      body: SafeArea(
        child: SingleChildScrollView(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 920),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 24,
                ),
                child: Container(
                  decoration: cardDecoration,
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [header, ...middleSections, ?footer],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ── Web quantity stepper (- qty +) used in the web footer when in-cart ────────

class _WebQtyStepper extends StatelessWidget {
  const _WebQtyStepper({
    required this.quantity,
    required this.onDecrement,
    required this.onIncrement,
  });

  final int quantity;
  final VoidCallback onDecrement;
  final VoidCallback onIncrement;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: _kBorder),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _WebStepBtn(icon: Icons.remove_rounded, onTap: onDecrement),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Text(
              '$quantity',
              style: GoogleFonts.inter(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: _kInk,
              ),
            ),
          ),
          _WebStepBtn(icon: Icons.add_rounded, onTap: onIncrement),
        ],
      ),
    );
  }
}

class _WebStepBtn extends StatelessWidget {
  const _WebStepBtn({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          child: Icon(icon, size: 16, color: _kInk),
        ),
      ),
    );
  }
}

// ── Web 4-column add-ons grid ─────────────────────────────────────────────────

class _WebAddonsGrid extends ConsumerWidget {
  const _WebAddonsGrid({
    required this.addOns,
    required this.selectedIds,
    required this.quantities,
    required this.onToggle,
    required this.onQtyChanged,
  });

  final List<AddOnModel> addOns;
  final Set<String> selectedIds;
  final Map<String, int> quantities;
  final void Function(String, bool) onToggle;
  final void Function(String, int) onQtyChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return LayoutBuilder(
      builder: (_, constraints) {
        const cols = 4;
        const gap = 16.0;
        final itemW = (constraints.maxWidth - gap * (cols - 1)) / cols;

        final rows = <List<AddOnModel>>[];
        for (var i = 0; i < addOns.length; i += cols) {
          rows.add(
            addOns.sublist(
              i,
              i + cols > addOns.length ? addOns.length : i + cols,
            ),
          );
        }

        return Column(
          children: rows.map((row) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Row(
                children: row
                    .asMap()
                    .entries
                    .map((e) {
                      final a = e.value;
                      final isSelected = selectedIds.contains(a.id);
                      final qty = quantities[a.id] ?? 1;
                      return [
                        SizedBox(
                          width: itemW,
                          child: Row(
                            children: [
                              Container(
                                width: 44,
                                height: 44,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(10),
                                  gradient: const LinearGradient(
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                    colors: [
                                      Color(0xFFF1ECE1),
                                      Color(0xFFEAE3D4),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      a.name,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: _kInk,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.baseline,
                                      textBaseline: TextBaseline.alphabetic,
                                      children: [
                                        Text(
                                          isSelected
                                              ? '₹${(a.finalPrice * qty).toInt()}'
                                              : '₹${a.finalPrice.toInt()}',
                                          style: const TextStyle(
                                            fontSize: 12,
                                            color: _kMuted,
                                          ),
                                        ),
                                        if (a.hasDiscount && !isSelected) ...[
                                          const SizedBox(width: 5),
                                          Text(
                                            '₹${a.price.toInt()}',
                                            style: const TextStyle(
                                              fontSize: 11,
                                              color: _kMuted2,
                                              decoration:
                                                  TextDecoration.lineThrough,
                                              decorationColor: _kMuted2,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              if (isSelected)
                                _MiniQtyStepper(
                                  qty: qty,
                                  onDecrement: () {
                                    if (a.isGlobal) {
                                      ref
                                          .read(
                                            globalCartAddonsProvider.notifier,
                                          )
                                          .setQuantity(a.id, qty - 1);
                                    } else {
                                      onQtyChanged(a.id, qty - 1);
                                    }
                                  },
                                  onIncrement: () {
                                    if (a.isGlobal) {
                                      ref
                                          .read(
                                            globalCartAddonsProvider.notifier,
                                          )
                                          .setQuantity(a.id, qty + 1);
                                    } else {
                                      onQtyChanged(a.id, qty + 1);
                                    }
                                  },
                                )
                              else
                                MouseRegion(
                                  cursor: SystemMouseCursors.click,
                                  child: GestureDetector(
                                    onTap: () {
                                      if (a.isGlobal) {
                                        ref
                                            .read(
                                              globalCartAddonsProvider.notifier,
                                            )
                                            .toggle(a);
                                      } else {
                                        onToggle(a.id, true);
                                      }
                                    },
                                    child: AnimatedContainer(
                                      duration: const Duration(
                                        milliseconds: 150,
                                      ),
                                      width: 22,
                                      height: 22,
                                      decoration: const BoxDecoration(
                                        color: Color(0xFFECE7DE),
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Center(
                                        child: Icon(
                                          Icons.add_rounded,
                                          size: 13,
                                          color: _kInk,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (e.key < row.length - 1) const SizedBox(width: gap),
                      ];
                    })
                    .expand((w) => w)
                    .toList(),
              ),
            );
          }).toList(),
        );
      },
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════════
// Shared: striped image placeholder for included/excluded items
// ═══════════════════════════════════════════════════════════════════════════════

class _ItemPhotoPh extends StatelessWidget {
  const _ItemPhotoPh({this.size = 110});
  final double size;
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _StripePainter(),
        child: Center(
          child: Text('photo',
              style: TextStyle(
                  fontSize: size * 0.13,
                  color: const Color(0xFF9CA3AF),
                  letterSpacing: 0.5)),
        ),
      ),
    );
  }
}

class _StripePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFE9EAEC));
    final p = Paint()
      ..color = const Color(0xFFD5D7DA)
      ..strokeWidth = 7
      ..style = PaintingStyle.stroke;
    const step = 14.0;
    for (double i = -size.height; i < size.width + size.height; i += step) {
      canvas.drawLine(Offset(i, 0), Offset(i + size.height, size.height), p);
    }
  }
  @override
  bool shouldRepaint(_StripePainter _) => false;
}

// ═══════════════════════════════════════════════════════════════════════════════
// What's Included
// ═══════════════════════════════════════════════════════════════════════════════

class _IncludedSection extends StatelessWidget {
  const _IncludedSection({required this.items});
  final List<Map<String, dynamic>> items;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text("What's Included",
              style: GoogleFonts.inter(
                  fontSize: 15, fontWeight: FontWeight.w700, color: _kInk)),
          const SizedBox(height: 12),
          ...List.generate(items.length, (i) {
            final item = items[i];
            final name = item['name'] as String? ?? '';
            final imgUrl = (item['image_url'] as String?)?.trim();
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      const Icon(Icons.check_circle_rounded,
                          size: 16, color: Color(0xFF22C55E)),
                      const SizedBox(width: 10),
                      if (imgUrl != null && imgUrl.isNotEmpty) ...[
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.network(imgUrl, width: 110, height: 110,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) =>
                                  const _ItemPhotoPh()),
                        ),
                        const SizedBox(width: 14),
                      ],
                      Expanded(
                        child: Text(name,
                            style: const TextStyle(
                                fontSize: 13, color: _kInk, height: 1.5)),
                      ),
                    ],
                  ),
                ),
                if (i < items.length - 1)
                  const Divider(
                      height: 1, thickness: 0.5, color: Color(0xFFE5E7EB)),
              ],
            );
          }),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════════
// What's Excluded
// ═══════════════════════════════════════════════════════════════════════════════

class _ExcludedSection extends StatelessWidget {
  const _ExcludedSection({required this.items});
  final List<Map<String, dynamic>> items;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text("What's Excluded",
              style: GoogleFonts.inter(
                  fontSize: 15, fontWeight: FontWeight.w700, color: _kInk)),
          const SizedBox(height: 12),
          ...List.generate(items.length, (i) {
            final item = items[i];
            final name = item['name'] as String? ?? '';
            final imgUrl = (item['image_url'] as String?)?.trim();
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      const Icon(Icons.cancel_rounded,
                          size: 16, color: Color(0xFFEF4444)),
                      const SizedBox(width: 10),
                      if (imgUrl != null && imgUrl.isNotEmpty) ...[
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.network(imgUrl, width: 110, height: 110,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) =>
                                  const _ItemPhotoPh()),
                        ),
                        const SizedBox(width: 14),
                      ],
                      Expanded(
                        child: Text(name,
                            style: const TextStyle(
                                fontSize: 13, color: _kMuted, height: 1.5)),
                      ),
                    ],
                  ),
                ),
                if (i < items.length - 1)
                  const Divider(
                      height: 1, thickness: 0.5, color: Color(0xFFE5E7EB)),
              ],
            );
          }),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════════
// Before & After — 2-column image pairs
// ═══════════════════════════════════════════════════════════════════════════════

class _BeforeAfterSection extends StatelessWidget {
  const _BeforeAfterSection({required this.pairs});
  final List<Map<String, String>> pairs;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Before & After',
            style: GoogleFonts.inter(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: _kInk,
            ),
          ),
          const SizedBox(height: 12),
          ...pairs.map((pair) {
            final beforeUrl = pair['before_url'] ?? '';
            final afterUrl = pair['after_url'] ?? '';
            if (beforeUrl.isEmpty && afterUrl.isEmpty)
              return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                children: [
                  if (beforeUrl.isNotEmpty)
                    Expanded(
                      child: _BAPhoto(url: beforeUrl, label: 'Before'),
                    ),
                  if (beforeUrl.isNotEmpty && afterUrl.isNotEmpty)
                    const SizedBox(width: 8),
                  if (afterUrl.isNotEmpty)
                    Expanded(
                      child: _BAPhoto(url: afterUrl, label: 'After'),
                    ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }
}

class _BAPhoto extends StatelessWidget {
  const _BAPhoto({required this.url, required this.label});
  final String url;
  final String label;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Stack(
        children: [
          SizedBox(
            height: 150,
            width: double.infinity,
            child: Image.network(
              url,
              fit: BoxFit.cover,
              loadingBuilder: (_, child, p) => p == null
                  ? child
                  : const ColoredBox(color: Color(0xFFEAE3D4)),
              errorBuilder: (_, _, _) => Container(
                color: const Color(0xFFF1ECE1),
                alignment: Alignment.center,
                child: const Icon(
                  Icons.broken_image_outlined,
                  color: _kMuted2,
                  size: 28,
                ),
              ),
            ),
          ),
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 6),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.transparent, Colors.black.withAlpha(150)],
                ),
              ),
              child: Center(
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ContentBlocksSection extends StatelessWidget {
  const _ContentBlocksSection({required this.blocks});
  final List<Map<String, dynamic>> blocks;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: blocks.map<Widget>(_buildBlock).toList(),
      ),
    );
  }

  Widget _buildBlock(Map<String, dynamic> block) {
    final type = (block['type'] as String?) ?? 'text';
    final text = ((block['text'] as String?) ?? '').trim();
    final imageUrl = ((block['image_url'] as String?) ?? '').trim();

    Widget imageWidget(String url) => ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Image.network(
        url,
        width: double.infinity,
        fit: BoxFit.cover,
        loadingBuilder: (_, child, p) =>
            p == null ? child : const ColoredBox(color: Color(0xFFEAE3D4)),
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      ),
    );

    Widget? content;

    if (type == 'image') {
      if (imageUrl.isEmpty) return const SizedBox.shrink();
      content = imageWidget(imageUrl);
    } else if (type == 'image_text') {
      if (imageUrl.isEmpty && text.isEmpty) return const SizedBox.shrink();
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (imageUrl.isNotEmpty) imageWidget(imageUrl),
          if (imageUrl.isNotEmpty && text.isNotEmpty)
            const SizedBox(height: 10),
          if (text.isNotEmpty)
            Text(
              text,
              style: const TextStyle(fontSize: 13, color: _kMuted, height: 1.6),
            ),
        ],
      );
    } else {
      if (text.isEmpty) return const SizedBox.shrink();
      content = Text(
        text,
        style: const TextStyle(fontSize: 13, color: _kMuted, height: 1.6),
      );
    }

    return Padding(padding: const EdgeInsets.only(bottom: 16), child: content);
  }
}

// ═══════════════════════════════════════════════════════════════════════════════
// Attribute variant selector — single-select chips; booking bar handles cart
// ═══════════════════════════════════════════════════════════════════════════════

class _AttributeVariantSection extends StatelessWidget {
  const _AttributeVariantSection({
    required this.attrs,
    required this.selectedAttrId,
    required this.onAttrSelected,
    this.horizontalPadding = 20.0,
    this.quantities = const {},
    required this.onQtyChanged,
  });

  // Pre-filtered: only attrs with options.isNotEmpty
  final List<ServiceAttributeModel> attrs;
  final String? selectedAttrId;
  final void Function(String attrId) onAttrSelected;
  final double horizontalPadding;
  final Map<String, int> quantities;
  final void Function(String attrId, int qty) onQtyChanged;

  @override
  Widget build(BuildContext context) {
    if (attrs.isEmpty) return const SizedBox.shrink();
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.fromLTRB(horizontalPadding, 20, horizontalPadding, 4),
      child: Row(
        children: attrs.asMap().entries.map((e) {
          final idx = e.key;
          final attr = e.value;
          final opt = attr.options.first;
          final isSelected = selectedAttrId == attr.id;
          final qty = quantities[attr.id] ?? 1;
          return Padding(
            padding: EdgeInsets.only(right: idx < attrs.length - 1 ? 8 : 0),
            child: _VariantChip(
              optionName: attr.name,
              price: opt.finalPrice,
              originalPrice: opt.hasDiscount ? opt.priceAdjustment : null,
              isSelected: isSelected,
              quantity: qty,
              onTap: () => onAttrSelected(attr.id),
              onDecrement: () => onQtyChanged(attr.id, qty - 1),
              onIncrement: () => onQtyChanged(attr.id, qty + 1),
            ),
          );
        }).toList(),
      ),
    );
  }
}

class _VariantChip extends StatelessWidget {
  const _VariantChip({
    required this.optionName,
    required this.price,
    this.originalPrice,
    required this.isSelected,
    required this.quantity,
    required this.onTap,
    required this.onDecrement,
    required this.onIncrement,
  });

  final String optionName;
  final double price;
  final double? originalPrice;
  final bool isSelected;
  final int quantity;
  final VoidCallback onTap;
  final VoidCallback onDecrement;
  final VoidCallback onIncrement;

  @override
  Widget build(BuildContext context) {
    final bg = isSelected ? _kInk : Colors.white;
    final fg = isSelected ? Colors.white : _kInk;
    final border = isSelected ? _kInk : const Color(0xFFE8E8E8);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 155,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                optionName,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: fg,
                  height: 1.3,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 8),
              if (price > 0 || originalPrice != null)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    if (price > 0)
                      Text(
                        '₹${price.toInt()}',
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: fg,
                          height: 1.2,
                        ),
                      ),
                    if (originalPrice != null) ...[
                      const SizedBox(width: 5),
                      Text(
                        '₹${originalPrice!.toInt()}',
                        style: TextStyle(
                          fontSize: 11,
                          color: fg.withAlpha(140),
                          decoration: TextDecoration.lineThrough,
                          decorationColor: fg.withAlpha(140),
                        ),
                      ),
                    ],
                  ],
                ),
              // Quantity stepper — only shown when this chip is selected
              if (isSelected) ...[
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _ChipStepBtn(
                      icon: Icons.remove_rounded,
                      onTap: onDecrement,
                      fg: fg,
                    ),
                    Text(
                      '$quantity',
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: fg,
                        height: 1.2,
                      ),
                    ),
                    _ChipStepBtn(
                      icon: Icons.add_rounded,
                      onTap: onIncrement,
                      fg: fg,
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ChipStepBtn extends StatelessWidget {
  const _ChipStepBtn({
    required this.icon,
    required this.onTap,
    required this.fg,
  });
  final IconData icon;
  final VoidCallback onTap;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: fg.withAlpha(30),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, size: 14, color: fg),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════════
// Web header: photo panel | info panel
// ═══════════════════════════════════════════════════════════════════════════════

class _WebHeader extends StatelessWidget {
  const _WebHeader({
    required this.node,
    required this.heroUrl,
    required this.hasHero,
    required this.displayPrice,
    required this.hasAdjustment,
    required this.onClose,
    this.startsAtPrice,
    this.showClose = true,
  });

  final CatalogNodeModel node;
  final String? heroUrl;
  final bool hasHero;
  final double displayPrice;
  final bool hasAdjustment;
  final double? startsAtPrice;
  final bool showClose;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(28),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: _kBorder)),
      ),
      child: Stack(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Photo panel
              if (hasHero && heroUrl != null)
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: SizedBox(
                    width: 320,
                    height: 220,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        _HeroImage(url: heroUrl!),
                        Positioned(
                          top: 12,
                          left: 12,
                          child: _CircleNavBtn(
                            icon: Icons.arrow_back_rounded,
                            onTap: onClose,
                          ),
                        ),
                        Positioned(
                          bottom: 10,
                          right: 12,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF1A1714).withAlpha(166),
                              borderRadius: BorderRadius.circular(100),
                            ),
                            child: const Text(
                              '1/6',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                height: 1.4,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: const _StripedBox(width: 320, height: 220),
                ),

              const SizedBox(width: 28),

              // Info
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(right: 44),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (node.parentName?.isNotEmpty == true) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: _kInk,
                            borderRadius: BorderRadius.circular(100),
                          ),
                          child: Text(
                            node.parentName!,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],
                      Text(
                        node.name,
                        style: GoogleFonts.inter(
                          fontSize: 24,
                          fontWeight: FontWeight.w700,
                          color: _kInk,
                          height: 1.2,
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (node.rating > 0)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Row(
                            children: [
                              const Text(
                                '★',
                                style: TextStyle(color: _kGold, fontSize: 13),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                node.rating.toStringAsFixed(1),
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: _kInk,
                                ),
                              ),
                              if (node.reviewCount > 0) ...[
                                const SizedBox(width: 4),
                                Text(
                                  '(${node.reviewCount} reviews)',
                                  style: const TextStyle(
                                    fontSize: 13,
                                    color: _kMuted2,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      if (node.basePrice != null || startsAtPrice != null)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Text(
                              startsAtPrice != null ? 'Starts at' : 'From',
                              style: const TextStyle(
                                fontSize: 13,
                                color: _kMuted2,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '₹${(startsAtPrice ?? displayPrice).toInt()}',
                              style: GoogleFonts.inter(
                                fontSize: 24,
                                fontWeight: FontWeight.w800,
                                color: _kInk,
                                height: 1.0,
                              ),
                            ),
                            if (node.hasDiscount && startsAtPrice == null) ...[
                              const SizedBox(width: 8),
                              Text(
                                '₹${node.basePrice!.toInt()}',
                                style: const TextStyle(
                                  fontSize: 14,
                                  color: _kMuted2,
                                  decoration: TextDecoration.lineThrough,
                                  decorationColor: _kMuted2,
                                ),
                              ),
                            ],
                            if (hasAdjustment && startsAtPrice == null) ...[
                              const SizedBox(width: 8),
                              const Text(
                                'incl. add-ons',
                                style: TextStyle(fontSize: 12, color: _kMuted2),
                              ),
                            ],
                          ],
                        ),
                      if (node.warrantyEnabled &&
                          node.warrantyDays != null) ...[
                        const SizedBox(height: 10),
                        WarrantyBadge(
                          warrantyDays: node.warrantyDays!,
                          warrantyCovers: node.warrantyCovers,
                          warrantyExclusions: node.warrantyExclusions,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),

          if (showClose)
            Positioned(
              top: 0,
              right: 0,
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: onClose,
                  child: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: const Color(0xFFF2EFE9),
                      borderRadius: BorderRadius.circular(100),
                    ),
                    child: const Icon(
                      Icons.close_rounded,
                      size: 16,
                      color: _kInk,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// WarrantyBadge and WarrantyInfoDialog live in ../widgets/warranty_badge.dart
