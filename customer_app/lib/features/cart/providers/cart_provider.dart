import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/cart_item.dart';
import '../../../features/catalog/models/catalog_node_model.dart';
import '../../../features/amc/models/amc_plan_model.dart';
import '../../../features/vendor_custom_service/models/vendor_custom_service_model.dart';
import '../../../models/addon_model.dart';
import '../services/cart_sync_service.dart';
import 'saved_carts_provider.dart';
import 'global_cart_addons_provider.dart';

/// Composite key for merging cart items by catalog occurrence (serviceId + parentNodeId).
String _cartMergeKey(String serviceId, String? parentNodeId) =>
    '$serviceId|${parentNodeId ?? ''}';

/// Returns the first CartItem whose configuration exactly matches the given
/// parameters, or null if no match exists.
///
/// Parent scoping: when [parentNodeId] is non-null, only items whose own
/// parentNodeId matches (or is null — backward-compatible for legacy items
/// stored without parentNodeId) are considered.
CartItem? findMatchingCartItem(
  List<CartItem> items, {
  required String serviceId,
  required bool isAmc,
  String? amcPlanId,
  required Set<String> addonIds,
  required double effectiveBasePrice,
  String? parentNodeId,
}) {
  for (final item in items) {
    if (item.serviceId != serviceId) continue;
    if (item.isAmc != isAmc) continue;
    // Skip items that belong to a different known catalog occurrence.
    if (parentNodeId != null &&
        item.parentNodeId != null &&
        item.parentNodeId != parentNodeId) continue;
    if (isAmc) {
      if (item.amcPlanId == amcPlanId) return item;
    } else {
      final itemAddonIds = item.addons.map((a) => a.addonId).toSet();
      if (itemAddonIds.length != addonIds.length) continue;
      if (!itemAddonIds.containsAll(addonIds)) continue;
      final itemEffBase = item.unitPrice - totalAddonsPrice(item.addons);
      if ((itemEffBase - effectiveBasePrice).abs() > 0.01) continue;
      return item;
    }
  }
  return null;
}

/// Result returned by [CartNotifier.addToCart] and [CartNotifier.addCustomServiceToCart].
enum CartAddResult {
  /// Item added to the active cart (or an existing identical item was merged).
  added,
  /// A new cart was automatically started because the service belongs to a
  /// different root category or vendor. The previous cart has been saved.
  newCartStarted,
}

class CartNotifier extends StateNotifier<List<CartItem>> {
  static const _storageKey = 'dodo_cart_v1';

  final Ref _ref;
  final _sync = CartSyncService();
  RealtimeChannel? _catalogChannel;

  CartNotifier(this._ref) : super([]) {
    _load();
    _subscribeCatalogNodes();
  }

  // ── Realtime: catalog_nodes.minimum_order_amount ──────────────────────────

  void _subscribeCatalogNodes() {
    try {
      _catalogChannel =
          Supabase.instance.client.channel('cart_catalog_min_order')
            ..onPostgresChanges(
              event: PostgresChangeEvent.update,
              schema: 'public',
              table: 'catalog_nodes',
              callback: _onCatalogNodeUpdated,
            )
            ..subscribe();
    } catch (e) {
      debugPrint('[DODO][Cart] _subscribeCatalogNodes failed: $e');
    }
  }

  void _onCatalogNodeUpdated(PostgresChangePayload payload) {
    final nodeId = payload.newRecord['id'] as String?;
    if (nodeId == null) return;
    final matches = state
        .where((i) => i.serviceId == nodeId && !i.isAmc && !i.isCustomService)
        .toList();
    if (matches.isEmpty) return;
    final newMin =
        (payload.newRecord['minimum_order_amount'] as num?)?.toDouble();
    if (matches.every((i) => i.minimumOrderAmount == newMin)) return;
    state = [
      for (final item in state)
        if (item.serviceId == nodeId && !item.isAmc && !item.isCustomService)
          item.withMinimumOrderAmount(newMin)
        else
          item,
    ];
    _save();
  }

  @override
  void dispose() {
    final ch = _catalogChannel;
    if (ch != null) {
      Supabase.instance.client.removeChannel(ch);
    }
    super.dispose();
  }

  // ── Persistence ───────────────────────────────────────────────────────────

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final raw = prefs.getString(_storageKey);
    if (raw != null) {
      try {
        final decoded = jsonDecode(raw) as List<dynamic>;
        state = decoded
            .map((e) => CartItem.fromJson(e as Map<String, dynamic>))
            .toList();
      } catch (_) {
        // Corrupted data — start fresh
        await prefs.remove(_storageKey);
      }
    }
    // Always attempt a remote sync on startup. When the user is already
    // authenticated (e.g. returning web session), this loads any cart items
    // added from another platform. CartSyncService._customerId() returns null
    // when not logged in, so loadFromRemote() exits early with no network call.
    await loadFromRemote();
  }

  Future<void> _save() async {
    // Capture state synchronously before any async gap so that if the notifier
    // is disposed while the prefs write is in flight, the stale state is still
    // written correctly and accessing `state` after dispose is avoided.
    final snapshot = state;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _storageKey,
      jsonEncode(snapshot.map((e) => e.toJson()).toList()),
    );
  }

  // ── Remote sync (login) ───────────────────────────────────────────────────

  /// Called after login. Merges Supabase cart with local:
  /// remote wins for business data (quantity, price); local wins for
  /// parentNodeId because the remote cart_items table has no such column
  /// and a null from remote must not erase the navigation context set locally.
  Future<void> loadFromRemote() async {
    final remoteItems = await _sync.fetchAll();
    if (!mounted) return;
    if (remoteItems.isEmpty && state.isEmpty) return;

    // Key by (serviceId, parentNodeId) so shared-node occurrences stay separate.
    final merged = <String, CartItem>{
      for (final item in state)
        _cartMergeKey(item.serviceId, item.parentNodeId): item,
    };

    // Remote wins for business data; local AMC metadata is preserved because
    // CartSyncService does not store AMC fields. parentNodeId is authoritative
    // from the remote row (it now persists parent_node_id).
    for (final remote in remoteItems) {
      final key = _cartMergeKey(remote.serviceId, remote.parentNodeId);
      final local = merged[key];
      debugPrint('[DODO][CartSync][loadFromRemote] merging key=$key  '
          'local.parentNodeId=${local?.parentNodeId}  remote.parentNodeId=${remote.parentNodeId}');
      merged[key] = CartItem(
        bookingId: local?.bookingId ??
            '${remote.serviceId}_${remote.parentNodeId ?? ''}_${DateTime.now().millisecondsSinceEpoch}',
        serviceId: remote.serviceId,
        serviceName: remote.serviceName,
        imageUrl: remote.imageUrl ?? local?.imageUrl,
        unitPrice: remote.unitPrice,
        quantity: remote.quantity,
        minimumOrderAmount: remote.minimumOrderAmount ?? local?.minimumOrderAmount,
        parentNodeId: remote.parentNodeId ?? local?.parentNodeId,
        isAmc: local?.isAmc ?? false,
        amcPlanName: local?.amcPlanName,
        amcRecurrenceInterval: local?.amcRecurrenceInterval,
        amcPlanId: local?.amcPlanId,
        amcPricePerVisit: local?.amcPricePerVisit,
        amcNumVisits: local?.amcNumVisits,
        amcOriginalTotal: local?.amcOriginalTotal,
        amcDiscountType: local?.amcDiscountType,
        amcDiscountValue: local?.amcDiscountValue,
        amcDiscountAmount: local?.amcDiscountAmount,
        amcFinalPrice: local?.amcFinalPrice,
        amcPackageDuration: local?.amcPackageDuration,
        amcServiceInterval: local?.amcServiceInterval,
        amcQuantity: local?.amcQuantity ?? 1,
        amcIsRenewal: local?.amcIsRenewal ?? false,
        amcPreviousContractId: local?.amcPreviousContractId,
        addons: local?.addons ?? const [],
      );
    }

    // Local-only items: push to remote
    final remoteKeys = {
      for (final r in remoteItems) _cartMergeKey(r.serviceId, r.parentNodeId)
    };
    for (final local in state) {
      if (!remoteKeys.contains(_cartMergeKey(local.serviceId, local.parentNodeId))) {
        unawaited(_sync.upsertItem(local));
      }
    }

    if (!mounted) return;
    state = merged.values.toList();
    await _save();
  }

  // ── Mutations ─────────────────────────────────────────────────────────────

  /// Adds [service] to the active cart and returns the result.
  ///
  /// Each top-level category owns its own saved cart. When the incoming item
  /// belongs to a different [rootCategoryId] than the current active cart:
  ///  1. The active cart is saved under its own category in [savedCartsProvider].
  ///  2. Any previously saved cart for the target category is restored as the
  ///     new active cart (so returning to a category never loses prior items).
  ///  3. The new item is appended to that restored (or fresh) cart.
  ///
  /// Returns [CartAddResult.newCartStarted] when the active cart was switched,
  /// [CartAddResult.added] otherwise.
  CartAddResult addToCart(
    CatalogNodeModel service, {
    double priceAdjustment = 0.0,
    double? unitPriceOverride,
    double? originalUnitPrice,
    String? parentNodeId,
    String? rootCategoryId,
    AmcPlanModel? amcPlan,
    int amcQuantity = 1,
    bool amcIsRenewal = false,
    String? amcPreviousContractId,
    List<SelectedAddon> addons = const [],
    String? selectedAttributeLabel,
    // When set, creates/updates the cart item with this exact quantity instead
    // of the default "increment by 1" behaviour. Used by variant chip steppers.
    int? quantity,
  }) {
    debugPrint('[DODO][CartSync][1] addToCart() entered — serviceId=${service.id} name=${service.name} parentNodeId=$parentNodeId isAmc=${amcPlan != null}');

    bool cartSwitched = false;

    // ── Auto-switch: VCS cart → DODO ─────────────────────────────────────────
    // When the active cart holds vendor custom services, save it under its
    // vendor key and restore any previously saved DODO cart for this category.
    if (state.any((i) => i.isCustomService)) {
      final savedNotifier = _ref.read(savedCartsProvider.notifier);
      final currentSaved = _ref.read(savedCartsProvider);
      final activeVendorId =
          state.map((i) => i.vendorId).whereType<String>().firstOrNull;
      if (activeVendorId != null) {
        savedNotifier.saveCart('vcs_$activeVendorId', state);
      }
      if (rootCategoryId == null || !currentSaved.containsKey(rootCategoryId)) {
        savedNotifier.trimToLimit((_ref.read(maxCartsSettingProvider).valueOrNull ?? 2) - 1);
      }
      state = (rootCategoryId != null
              ? savedNotifier.takeCart(rootCategoryId)
              : null) ??
          [];
      cartSwitched = true;
    }

    // ── DODO category-aware cart separation ───────────────────────────────────
    // When the new item belongs to a different root category than the active
    // DODO cart, persist the active cart and restore the saved one (or start
    // fresh). Skipped when the cart was already switched above.
    if (!cartSwitched && rootCategoryId != null && state.isNotEmpty) {
      final activeRootId = state
          .where((i) => i.rootCategoryId != null)
          .map((i) => i.rootCategoryId!)
          .firstOrNull;

      if (activeRootId != null && activeRootId != rootCategoryId) {
        final savedNotifier = _ref.read(savedCartsProvider.notifier);
        final currentSaved = _ref.read(savedCartsProvider);
        savedNotifier.saveCart(activeRootId, state);
        if (!currentSaved.containsKey(rootCategoryId)) {
          savedNotifier.trimToLimit((_ref.read(maxCartsSettingProvider).valueOrNull ?? 2) - 1);
        }
        final restored = savedNotifier.takeCart(rootCategoryId);
        state = restored ?? [];
        _ref
            .read(globalCartAddonsProvider.notifier)
            .swapForCategory(activeRootId, rootCategoryId);
        cartSwitched = true;
      }
    }

    final isAmc = amcPlan != null;
    final unitPrice = isAmc
        ? amcPlan.finalPrice * amcQuantity
        : unitPriceOverride ?? ((service.basePrice ?? 0.0) + priceAdjustment);

    // Merge into the existing CartItem if the configuration is identical.
    final addonIds = addons.map((a) => a.addonId).toSet();
    final effectiveBase = isAmc ? 0.0 : unitPrice - totalAddonsPrice(addons);
    final existing = findMatchingCartItem(
      state,
      serviceId: service.id,
      isAmc: isAmc,
      amcPlanId: amcPlan?.id,
      addonIds: addonIds,
      effectiveBasePrice: effectiveBase,
      parentNodeId: parentNodeId,
    );
    if (existing != null) {
      // Explicit quantity overrides the default "increment by 1" merge.
      updateQuantity(
        existing.bookingId,
        quantity ?? (existing.quantity + 1),
      );
      // After a cart switch the full new state must be synced to remote.
      if (cartSwitched) unawaited(_syncActiveToRemote());
      return cartSwitched ? CartAddResult.newCartStarted : CartAddResult.added;
    }

    final bookingId = '${service.id}_${DateTime.now().millisecondsSinceEpoch}';
    final newItem = CartItem(
      bookingId: bookingId,
      serviceId: service.id,
      serviceName: service.name,
      imageUrl: service.imageUrl,
      unitPrice: unitPrice,
      quantity: quantity ?? 1,
      minimumOrderAmount: isAmc ? null : service.minimumOrderAmount,
      originalUnitPrice: isAmc ? null : originalUnitPrice,
      parentNodeId: parentNodeId,
      rootCategoryId: rootCategoryId,
      selectedAttributeLabel: isAmc ? null : selectedAttributeLabel,
      isAmc: isAmc,
      amcPlanName: amcPlan?.planName,
      amcRecurrenceInterval: amcPlan?.serviceIntervalLabel,
      amcPlanId: amcPlan?.id,
      amcPricePerVisit: amcPlan?.pricePerVisit,
      amcNumVisits: amcPlan?.numVisits,
      amcOriginalTotal: amcPlan?.originalTotal,
      amcDiscountType: amcPlan?.discountType,
      amcDiscountValue: amcPlan?.discountValue,
      amcDiscountAmount: amcPlan?.discountAmount,
      amcFinalPrice: amcPlan?.finalPrice,
      amcPackageDuration: amcPlan?.packageDuration,
      amcServiceInterval: amcPlan?.serviceInterval,
      amcQuantity: isAmc ? amcQuantity : 1,
      amcIsRenewal: amcIsRenewal,
      amcPreviousContractId: amcPreviousContractId,
      addons: addons,
    );
    state = [...state, newItem];
    _save();
    // After a cart switch sync the full new state (restored items + new item).
    // Otherwise just upsert the single new item for efficiency.
    if (cartSwitched) {
      unawaited(_syncActiveToRemote());
    } else {
      unawaited(_sync.upsertItem(newItem));
    }
    return cartSwitched ? CartAddResult.newCartStarted : CartAddResult.added;
  }

  void removeFromCart(String bookingId) {
    final item = state.firstWhere((i) => i.bookingId == bookingId,
        orElse: () => throw StateError('bookingId not found: $bookingId'));
    final serviceId = item.serviceId;
    final parentNodeId = item.parentNodeId;
    final isCustom = item.isCustomService;
    state = state.where((i) => i.bookingId != bookingId).toList();
    _save();
    // Custom service items are never synced to cart_items (no catalog_nodes FK).
    if (!isCustom &&
        !state.any((i) =>
            i.serviceId == serviceId && i.parentNodeId == parentNodeId)) {
      unawaited(_sync.deleteItem(serviceId, parentNodeId));
    }
  }

  /// Adds a vendor custom service to the cart.
  ///
  /// Auto-switching rules (mirrors the DODO category-switching behaviour):
  /// - If the active cart has DODO items, save it under its rootCategoryId and
  ///   restore any previously saved cart for this vendor (or start fresh).
  /// - If the active cart has VCS items from a different vendor, save it under
  ///   that vendor's key and restore the saved cart for this vendor.
  /// - Same-vendor services coexist freely regardless of root category.
  ///
  /// Returns [CartAddResult.newCartStarted] when the cart was switched, or
  /// [CartAddResult.added] otherwise.
  CartAddResult addCustomServiceToCart(
    VendorCustomServiceModel service, {
    double? unitPrice,
    int quantity = 1,
    List<SelectedAddon> addons = const [],
  }) {
    bool cartSwitched = false;

    // ── Auto-switch: DODO cart → VCS ─────────────────────────────────────────
    if (state.any((i) => !i.isCustomService)) {
      final savedNotifier = _ref.read(savedCartsProvider.notifier);
      final currentSaved = _ref.read(savedCartsProvider);
      final activeRootId = state
          .where((i) => i.rootCategoryId != null)
          .map((i) => i.rootCategoryId!)
          .firstOrNull;
      if (activeRootId != null) {
        savedNotifier.saveCart(activeRootId, state);
      }
      final newKey = 'vcs_${service.vendorId}';
      if (!currentSaved.containsKey(newKey)) {
        savedNotifier.trimToLimit((_ref.read(maxCartsSettingProvider).valueOrNull ?? 2) - 1);
      }
      state = savedNotifier.takeCart(newKey) ?? [];
      cartSwitched = true;
    } else if (state.isNotEmpty) {
      // ── VCS vendor-aware cart separation ───────────────────────────────────
      final activeVendorId =
          state.map((i) => i.vendorId).whereType<String>().firstOrNull;
      if (activeVendorId != null && activeVendorId != service.vendorId) {
        final vcsKey = 'vcs_$activeVendorId';
        final newKey = 'vcs_${service.vendorId}';
        final savedNotifier = _ref.read(savedCartsProvider.notifier);
        final currentSaved = _ref.read(savedCartsProvider);
        savedNotifier.saveCart(vcsKey, state);
        if (!currentSaved.containsKey(newKey)) {
          savedNotifier.trimToLimit((_ref.read(maxCartsSettingProvider).valueOrNull ?? 2) - 1);
        }
        state = savedNotifier.takeCart(newKey) ?? [];
        cartSwitched = true;
      }
    }

    final price = unitPrice ?? service.activePrice;
    final existing =
        state.where((i) => i.customServiceId == service.id).firstOrNull;
    if (existing != null) {
      state = [
        for (final item in state)
          if (item.customServiceId == service.id)
            item.copyWith(unitPrice: price, quantity: quantity, addons: addons)
          else
            item,
      ];
      _save();
      return cartSwitched ? CartAddResult.newCartStarted : CartAddResult.added;
    }
    final bookingId = '${service.id}_${DateTime.now().millisecondsSinceEpoch}';
    final newItem = CartItem(
      bookingId: bookingId,
      serviceId: service.id,
      serviceName: service.serviceName,
      imageUrl: service.imageUrl,
      unitPrice: price,
      quantity: quantity,
      customServiceId: service.id,
      vendorId: service.vendorId,
      vendorName: service.vendorName,
      vcsPricingType: service.pricingType,
      vcsPricePerMinute: service.pricePerMinute,
      vcsDurationMinutes: service.durationMinutes,
      addons: addons,
    );
    state = [...state, newItem];
    _save();
    // Remote sync skipped: cart_items.service_id is a FK to catalog_nodes.
    return cartSwitched ? CartAddResult.newCartStarted : CartAddResult.added;
  }

  void updateAddons(
    String bookingId,
    List<SelectedAddon> addons,
    double newUnitPrice,
  ) {
    state = [
      for (final item in state)
        if (item.bookingId == bookingId)
          item.copyWith(unitPrice: newUnitPrice, addons: addons)
        else
          item,
    ];
    _save();
    final updated = state.firstWhere((i) => i.bookingId == bookingId);
    unawaited(_sync.upsertItem(updated));
  }

  void updateQuantity(String bookingId, int quantity) {
    if (quantity <= 0) {
      removeFromCart(bookingId);
      return;
    }
    state = [
      for (final item in state)
        if (item.bookingId == bookingId)
          item.copyWith(
            quantity: quantity,
            amcQuantity: item.isAmc && item.amcIsRenewal ? quantity : null,
          )
        else item,
    ];
    _save();
    final updated = state.firstWhere((i) => i.bookingId == bookingId);
    unawaited(_sync.upsertItem(updated));
  }

  /// Checks all non-custom DODO cart items against the [check_node_availability]
  /// RPC. Items whose service has been paused or deactivated are removed from
  /// the cart (both local state and remote cart_items). Returns the display
  /// names of every removed service so the caller can show the appropriate UI.
  ///
  /// Custom-service items are intentionally excluded — their Active/Inactive
  /// flow is handled separately and must not be touched here.
  Future<List<String>> pruneUnavailableNativeServices() async {
    final client = Supabase.instance.client;
    final removed = <String>[];

    // ── Custom services: batch-check is_active on vendor_service_requests ────
    final customItems = state
        .where((i) => i.isCustomService && i.customServiceId != null)
        .toList();
    if (customItems.isNotEmpty) {
      try {
        final ids = customItems.map((i) => i.customServiceId!).toList();
        final rows = await client
            .from('vendor_service_requests')
            .select('id, service_name, is_active')
            .inFilter('id', ids);
        for (final row in rows as List) {
          final r = row as Map<String, dynamic>;
          if (!(r['is_active'] as bool? ?? false)) {
            final id = r['id'] as String;
            final name = r['service_name'] as String? ?? 'A service';
            // Snapshot before removal — removeFromCart mutates state.
            final toRemove = state
                .where((i) => i.isCustomService && i.customServiceId == id)
                .toList();
            for (final affected in toRemove) {
              removeFromCart(affected.bookingId);
            }
            removed.add(name);
          }
        }
      } catch (e) {
        debugPrint('[DODO][Cart] pruneUnavailableNativeServices (custom): $e');
      }
    }

    // ── DODO catalog services: check_node_availability RPC ───────────────────
    final nativeItems = state.where((i) => !i.isCustomService).toList();
    if (nativeItems.isEmpty) return removed;

    final seen = <String>{};

    for (final item in nativeItems) {
      final key = '${item.serviceId}:${item.parentNodeId}';
      if (seen.contains(key)) continue;
      seen.add(key);
      try {
        bool isUnavailable = false;

        // Primary check: walks ancestor path (and checks relationship-scoped
        // availability when parentNodeId is set).
        final result = await client.rpc('check_node_availability', params: {
          'p_node_id': item.serviceId,
          'p_parent_id': item.parentNodeId,
        });
        final status = result is Map
            ? ((result as Map<String, dynamic>)['status'] as String? ?? 'active')
            : 'active';
        if (status != 'active') {
          isUnavailable = true;
        }

        // Fallback when parentNodeId is unknown: the RPC cannot check
        // relationship-scoped availability without a parent. Explicitly query
        // catalog_node_relationships so admin's path-scoped pauses are caught.
        if (!isUnavailable && item.parentNodeId == null) {
          final relRows = await client
              .from('catalog_node_relationships')
              .select('availability_status')
              .eq('child_id', item.serviceId);
          isUnavailable = (relRows as List).any((r) {
            final s =
                (r as Map<String, dynamic>)['availability_status'] as String? ??
                    'active';
            return s != 'active';
          });
        }

        if (isUnavailable) {
          // Snapshot affected items before removal — removeFromCart mutates state.
          final toRemove = state
              .where((i) =>
                  !i.isCustomService &&
                  i.serviceId == item.serviceId &&
                  i.parentNodeId == item.parentNodeId)
              .toList();
          for (final affected in toRemove) {
            removeFromCart(affected.bookingId);
          }
          removed.add(item.serviceName);
        }
      } catch (e) {
        debugPrint('[DODO][Cart] pruneUnavailableNativeServices: $e');
      }
    }

    return removed;
  }

  /// Switches the active cart to the saved cart identified by [rootCategoryId].
  ///
  /// If the current active cart is non-empty it is saved before the switch so
  /// no items are lost. The target cart is removed from [savedCartsProvider]
  /// and becomes the new active cart. The remote cart_items table is updated to
  /// reflect the new active selection.
  /// Returns the save key for the current active cart:
  /// - `'vcs_${vendorId}'` for a VCS cart
  /// - `rootCategoryId` for a DODO cart
  /// - `null` when the cart is empty or the key cannot be determined
  String? _activeCartKey() {
    if (state.isEmpty) return null;
    if (state.every((i) => i.isCustomService)) {
      final vendorId =
          state.map((i) => i.vendorId).whereType<String>().firstOrNull;
      return vendorId != null ? 'vcs_$vendorId' : null;
    }
    return state
        .where((i) => i.rootCategoryId != null)
        .map((i) => i.rootCategoryId!)
        .firstOrNull;
  }

  void switchToCart(String cartKey) {
    final newItems =
        _ref.read(savedCartsProvider.notifier).takeCart(cartKey);
    if (newItems == null || newItems.isEmpty) return;

    if (state.isNotEmpty) {
      final activeKey = _activeCartKey();
      if (activeKey != null) {
        _ref.read(savedCartsProvider.notifier).saveCart(activeKey, state);
        // Swap global addons only for DODO↔DODO switches.
        final isDodoDodo =
            !cartKey.startsWith('vcs_') && !activeKey.startsWith('vcs_');
        if (isDodoDodo) {
          _ref
              .read(globalCartAddonsProvider.notifier)
              .swapForCategory(activeKey, cartKey);
        }
      }
    }

    state = newItems;
    _save();
    unawaited(_syncActiveToRemote());
  }

  Future<void> _syncActiveToRemote() async {
    // Capture before any await so the notifier can be safely disposed midway.
    final snapshot = state;
    await _sync.clearAll();
    for (final item in snapshot) {
      if (!item.isCustomService) {
        await _sync.upsertItem(item);
      }
    }
  }

  void clearCart() {
    state = [];
    _save();
    unawaited(_sync.clearAll());
    _ref.read(globalCartAddonsProvider.notifier).clear();
  }

  /// Replaces the entire cart with a single item. Used by "Schedule Next Visit"
  /// from the AMC contract card to pre-populate checkout.
  void replaceWithSingleItem(CartItem item) {
    state = [item];
    unawaited(_save());
  }
}

final cartProvider = StateNotifierProvider<CartNotifier, List<CartItem>>(
  (ref) => CartNotifier(ref),
);

final cartItemCountProvider = Provider<int>((ref) {
  return ref.watch(cartProvider).fold(0, (sum, item) => sum + item.quantity);
});

final cartSubtotalProvider = Provider<double>((ref) {
  final itemsTotal =
      ref.watch(cartProvider).fold(0.0, (sum, item) => sum + item.totalPrice);
  final globalTotal = ref.watch(globalAddonsTotalProvider);
  return itemsTotal + globalTotal;
});

/// Maximum number of carts (active + saved) a customer can hold, live-updated
/// via Supabase Realtime. Admin configures this under Business Settings.
final maxCartsSettingProvider = StreamProvider<int>((ref) {
  final controller = StreamController<int>();
  final client = Supabase.instance.client;

  Future<void> reload() async {
    if (controller.isClosed) return;
    try {
      final row = await client
          .from('settings')
          .select('setting_value')
          .eq('setting_key', 'max_carts')
          .maybeSingle();
      final value = int.tryParse(row?['setting_value'] as String? ?? '') ?? 2;
      if (!controller.isClosed) controller.add(value);
    } catch (_) {
      if (!controller.isClosed) controller.add(2);
    }
  }

  reload();

  final channel = client.channel('customer_max_carts')
    ..onPostgresChanges(
      event: PostgresChangeEvent.update,
      schema: 'public',
      table: 'settings',
      callback: (_) => reload(),
    )
    ..subscribe();

  ref.onDispose(() async {
    await client.removeChannel(channel);
    if (!controller.isClosed) controller.close();
  });

  return controller.stream;
});

/// Platform-wide minimum order amount, live-updated via Supabase Realtime.
/// Subscribes to UPDATE events on the settings table so the cart/checkout UI
/// reflects admin changes without navigation or app restart.
final globalMinOrderAmountProvider =
    StreamProvider.autoDispose<double>((ref) {
  final controller = StreamController<double>();
  final client = Supabase.instance.client;

  Future<void> reload() async {
    if (controller.isClosed) return;
    try {
      final row = await client
          .from('settings')
          .select('setting_value')
          .eq('setting_key', 'min_booking_amount')
          .maybeSingle();
      final value =
          double.tryParse(row?['setting_value'] as String? ?? '') ?? 100.0;
      if (!controller.isClosed) controller.add(value);
    } catch (_) {
      if (!controller.isClosed) controller.add(100.0);
    }
  }

  reload();

  final channel = client.channel('customer_global_min_order')
    ..onPostgresChanges(
      event: PostgresChangeEvent.update,
      schema: 'public',
      table: 'settings',
      callback: (_) => reload(),
    )
    ..subscribe();

  ref.onDispose(() async {
    await client.removeChannel(channel);
    if (!controller.isClosed) controller.close();
  });

  return controller.stream;
});
