import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../domain/models/vendor_booking_row.dart';
import '../domain/models/vendor_earnings_summary.dart';
import '../domain/models/vendor_settlement.dart';

class VendorSettlementRepository {
  final SupabaseClient _supabase;
  const VendorSettlementRepository(this._supabase);

  // ── Commission helpers ─────────────────────────────────────────────────────

  static double _applyRate(Map<String, dynamic> rule, double amount) {
    final type = rule['commission_type'] as String? ?? 'percentage';
    final value = (rule['commission_value'] as num?)?.toDouble() ?? 0.0;
    if (type == 'percentage') return amount * value / 100;
    return value;
  }

  static Map<String, dynamic>? _resolveRule(
    String vendorId,
    String? categoryId,
    Map<String, Map<String, dynamic>> vendorRules,
    Map<String, Map<String, dynamic>> categoryRules,
    Map<String, dynamic>? globalRule,
  ) {
    final vRule = vendorRules[vendorId];
    if (vRule != null) return vRule;
    if (categoryId != null) {
      final cRule = categoryRules[categoryId];
      if (cRule != null) return cRule;
    }
    return globalRule;
  }

  /// Used in summary methods where only the total commission is needed.
  static double _computeVendorCommission({
    required List<Map<String, dynamic>> items,
    required Map<String, Map<String, dynamic>?> scopedConfigs,
    required Map<String, dynamic>? fallbackRule,
    Map<String, dynamic>? vcsFallbackRule,
  }) {
    var scoped = 0.0;
    var unscopedDodoTotal = 0.0;
    var unscopedVcsTotal = 0.0;

    for (final item in items) {
      final serviceId = item['service_id'] as String? ?? '';
      final parentNodeId = item['catalog_parent_node_id'] as String?;
      final customServiceId = item['custom_service_id'] as String?;
      final totalPrice = (item['total_price'] as num?)?.toDouble() ?? 0.0;
      final isVcs = serviceId.isEmpty && customServiceId != null;
      final configKey = isVcs
          ? 'custom:$customServiceId'
          : '$serviceId:$parentNodeId';
      final config = scopedConfigs[configKey];

      if (config != null) {
        scoped += _applyRate(config, totalPrice);
      } else if (isVcs) {
        unscopedVcsTotal += totalPrice;
      } else {
        unscopedDodoTotal += totalPrice;
      }
    }

    var fallback = 0.0;
    if (unscopedDodoTotal > 0 && fallbackRule != null) {
      fallback += _applyRate(fallbackRule, unscopedDodoTotal);
    }
    if (unscopedVcsTotal > 0 && vcsFallbackRule != null) {
      fallback += _applyRate(vcsFallbackRule, unscopedVcsTotal);
    }

    return scoped + fallback;
  }

  /// Used in fetchBookingRows: returns total commission AND whether multiple
  /// distinct commission rules were applied (for the "Mixed" label).
  static ({double commission, bool isMixed}) _computeCommissionWithMixed({
    required List<Map<String, dynamic>> items,
    required Map<String, Map<String, dynamic>?> scopedConfigs,
    required Map<String, dynamic>? fallbackRule,
    Map<String, dynamic>? vcsFallbackRule,
  }) {
    var total = 0.0;
    final ruleKeys = <String>{};
    var hasScopedItems = false;
    var hasUnscopedWithFallback = false;

    for (final item in items) {
      final serviceId = item['service_id'] as String? ?? '';
      final parentNodeId = item['catalog_parent_node_id'] as String?;
      final customServiceId = item['custom_service_id'] as String?;
      final price = (item['total_price'] as num?)?.toDouble() ?? 0.0;
      if (price <= 0) continue;

      final isVcs = serviceId.isEmpty && customServiceId != null;
      final configKey = isVcs
          ? 'custom:$customServiceId'
          : '$serviceId:$parentNodeId';
      final config = scopedConfigs[configKey];
      if (config != null) {
        hasScopedItems = true;
        total += _applyRate(config, price);
        ruleKeys.add('${config['commission_type']}:${config['commission_value']}');
      } else {
        final effectiveFallback = isVcs ? vcsFallbackRule : fallbackRule;
        if (effectiveFallback != null) {
          hasUnscopedWithFallback = true;
          total += _applyRate(effectiveFallback, price);
          ruleKeys.add(
            'fallback:${effectiveFallback['commission_type']}:${effectiveFallback['commission_value']}',
          );
        }
      }
    }

    final isMixed =
        ruleKeys.length > 1 || (hasScopedItems && hasUnscopedWithFallback);
    return (commission: total, isMixed: isMixed);
  }

  // ── Scoped config resolution ───────────────────────────────────────────────

  // pairs: key → (serviceId_or_null, parentNodeId_or_null, customServiceId_or_null)
  Future<void> _batchResolveScopedCommission(
    Map<String, (String?, String?, String?)> pairs,
    Map<String, Map<String, dynamic>?> out,
  ) async {
    if (pairs.isEmpty) return;
    await Future.wait(pairs.entries.map((entry) async {
      final (serviceId, parentNodeId, customServiceId) = entry.value;
      try {
        final params = <String, dynamic>{
          'p_module': 'commission',
          'p_service_id': serviceId,
          'p_parent_id': parentNodeId,
        };
        if (customServiceId != null) {
          params['p_custom_service_id'] = customServiceId;
        }
        final result = await _supabase.rpc(
          'resolve_catalog_module_config',
          params: params,
        );
        out[entry.key] = result as Map<String, dynamic>?;
        debugPrint(
          '[DODO][Settlement] scoped commission: ${customServiceId != null ? "custom:$customServiceId" : "$serviceId:$parentNodeId"} → '
          '${result == null ? "null (fallback)" : result.toString()}',
        );
      } catch (e) {
        debugPrint('[DODO][Settlement] scoped commission RPC failed '
            'for ${entry.key} — $e');
        out[entry.key] = null;
      }
    }));
  }

  // ── Subscription commission reduction ─────────────────────────────────────

  static double _applyReducedCommission(double commission, double reducedPct) {
    if (reducedPct <= 0 || reducedPct >= 100) return commission;
    return commission * (1 - reducedPct / 100);
  }

  Future<double> _fetchVendorReducedPct(String vendorId) async {
    try {
      final rows = await _supabase
          .from('vendor_subscriptions')
          .select('subscription_plans!inner(permissions)')
          .eq('vendor_id', vendorId)
          .isFilter('catalog_node_id', null)
          .eq('status', 'active')
          .gt('expiry_date', DateTime.now().toIso8601String())
          .limit(1);
      if ((rows as List).isEmpty) return 0.0;
      final planRaw = rows.first['subscription_plans'];
      if (planRaw is! Map) return 0.0;
      final perms = planRaw['permissions'];
      if (perms is! Map) return 0.0;
      return (perms['reduced_commission_pct'] as num?)?.toDouble() ?? 0.0;
    } catch (_) {
      return 0.0;
    }
  }

  Future<Map<String, double>> _fetchAllReducedPcts() async {
    try {
      final rows = await _supabase
          .from('vendor_subscriptions')
          .select('vendor_id, subscription_plans!inner(permissions)')
          .isFilter('catalog_node_id', null)
          .eq('status', 'active')
          .gt('expiry_date', DateTime.now().toIso8601String());
      final result = <String, double>{};
      for (final row in rows as List) {
        final vid = row['vendor_id'] as String? ?? '';
        if (vid.isEmpty) continue;
        final planRaw = row['subscription_plans'];
        if (planRaw is! Map) continue;
        final perms = planRaw['permissions'];
        if (perms is! Map) continue;
        final pct = (perms['reduced_commission_pct'] as num?)?.toDouble() ?? 0.0;
        if (pct > 0) result[vid] = pct;
      }
      return result;
    } catch (_) {
      return {};
    }
  }

  // ── Rule index helpers ─────────────────────────────────────────────────────

  static ({
    Map<String, Map<String, dynamic>> vendorRules,
    Map<String, Map<String, dynamic>> categoryRules,
    Map<String, dynamic>? globalRule,
    Map<String, dynamic>? vcsGlobalRule,
  }) _indexRules(List<Map<String, dynamic>> rows) {
    final vendorRules = <String, Map<String, dynamic>>{};
    final categoryRules = <String, Map<String, dynamic>>{};
    Map<String, dynamic>? globalRule;
    Map<String, dynamic>? vcsGlobalRule;
    for (final row in rows) {
      final type = row['rule_type'] as String? ?? '';
      final targetId = row['target_id'] as String?;
      if (type == 'vendor' && targetId != null) {
        vendorRules[targetId] = row;
      } else if (type == 'category' && targetId != null) {
        categoryRules[targetId] = row;
      } else if (type == 'global') {
        globalRule = row;
      } else if (type == 'vcs_global') {
        vcsGlobalRule = row;
      }
    }
    return (
      vendorRules: vendorRules,
      categoryRules: categoryRules,
      globalRule: globalRule,
      vcsGlobalRule: vcsGlobalRule,
    );
  }

  // ── Per-vendor booking rows ────────────────────────────────────────────────

  /// Returns all completed bookings for [vendorId] with per-booking commission
  /// and payout status.
  ///
  /// Paid bookings use immutable snapshots from vendor_settlement_bookings.
  /// Unpaid bookings use the current catalog commission config (re-resolved on
  /// each call so the admin always sees live rates before paying).
  ///
  /// Platform Commission is ALWAYS calculated on the pre-tax service amount
  /// (booking.subtotal / booking_items.total_price).  Tax is never included in
  /// the commission base or in vendor_receivable.
  Future<List<VendorBookingRow>> fetchBookingRows(String vendorId) async {
    final bookingsData = await _supabase
        .from('bookings')
        .select('id, subtotal, discount_amount, total_amount, service_charge_amount, created_at')
        .or('vendor_id.eq.$vendorId,deleted_vendor_id.eq.$vendorId')
        .eq('status', 'completed')
        .inFilter('payment_method', ['razorpay', 'online', 'upi_dodo'])
        .order('created_at', ascending: false);

    if ((bookingsData as List).isEmpty) return [];

    final bookingIds = bookingsData.map((b) => b['id'] as String).toList();

    final reducedPctFuture = _fetchVendorReducedPct(vendorId);

    final itemsFuture = _supabase
        .from('booking_items')
        .select('booking_id, service_id, catalog_parent_node_id, total_price, custom_service_id')
        .inFilter('booking_id', bookingIds);
    final settledFuture = _supabase
        .from('vendor_settlement_bookings')
        .select(
          'booking_id, settlement_id, '
          'booking_gross, subtotal_before_tax, tax_amount, commission_base, '
          'commission_amount, net_vendor_amount',
        )
        .inFilter('booking_id', bookingIds);
    final rulesFuture = _supabase
        .from('commission_rules')
        .select('rule_type, target_id, commission_type, commission_value')
        .eq('is_enabled', true);

    final itemsData = await itemsFuture;
    final settledData = await settledFuture;
    final allRulesRaw = await rulesFuture;

    // Fetch settlement details for paid bookings.
    final settlementIds = (settledData as List)
        .map((s) => s['settlement_id'] as String)
        .toSet()
        .toList();
    final settlementsById = <String, Map<String, dynamic>>{};
    if (settlementIds.isNotEmpty) {
      final details = await _supabase
          .from('vendor_settlements')
          .select('id, settled_at, reference_number')
          .inFilter('id', settlementIds);
      for (final s in details as List) {
        settlementsById[s['id'] as String] = s as Map<String, dynamic>;
      }
    }

    final itemsByBooking = <String, List<Map<String, dynamic>>>{};
    final uniquePairs = <String, (String?, String?, String?)>{};
    for (final item in itemsData as List) {
      final bid = item['booking_id'] as String? ?? '';
      if (bid.isNotEmpty) {
        itemsByBooking.putIfAbsent(bid, () => []).add(item as Map<String, dynamic>);
      }
      final serviceId = item['service_id'] as String? ?? '';
      final parentNodeId = item['catalog_parent_node_id'] as String?;
      final customServiceId = item['custom_service_id'] as String?;
      if (serviceId.isNotEmpty) {
        uniquePairs['$serviceId:$parentNodeId'] = (serviceId, parentNodeId, null);
      } else if (customServiceId != null && customServiceId.isNotEmpty) {
        uniquePairs['custom:$customServiceId'] = (null, null, customServiceId);
      }
    }

    final rulesIndex = _indexRules(allRulesRaw.cast<Map<String, dynamic>>());
    final fallbackRule = _resolveRule(
      vendorId,
      null,
      rulesIndex.vendorRules,
      rulesIndex.categoryRules,
      rulesIndex.globalRule,
    );
    final vcsFallbackRule = rulesIndex.vcsGlobalRule;
    final scopedConfigs = <String, Map<String, dynamic>?>{};
    await _batchResolveScopedCommission(uniquePairs, scopedConfigs);
    final reducedPct = await reducedPctFuture;

    final settledByBookingId = <String, Map<String, dynamic>>{};
    for (final s in settledData) {
      settledByBookingId[s['booking_id'] as String] = s;
    }

    return bookingsData.map<VendorBookingRow>((b) {
      final bookingId = b['id'] as String;
      final rawTotal = (b['total_amount'] as num?)?.toDouble() ?? 0.0;
      final rawSubtotal = (b['subtotal'] as num?)?.toDouble() ?? rawTotal;
      final rawDiscount = (b['discount_amount'] as num?)?.toDouble() ?? 0.0;
      final serviceChargeAmount = (b['service_charge_amount'] as num?)?.toDouble() ?? 0.0;
      final completedAt =
          DateTime.tryParse(b['created_at'] as String? ?? '') ?? DateTime.now();
      final items = itemsByBooking[bookingId] ?? [];
      final settledRow = settledByBookingId[bookingId];
      final isPaid = settledRow != null;

      final double bookingGross;
      final double subtotalBeforeTax;
      final double taxAmount;
      final bool hasTaxBreakdown;
      final double commissionAmount;
      final double netVendorAmount;
      final String commissionLabel;

      if (isPaid) {
        // Immutable snapshot — never recalculate.
        bookingGross =
            (settledRow['booking_gross'] as num?)?.toDouble() ?? rawTotal;
        commissionAmount =
            (settledRow['commission_amount'] as num?)?.toDouble() ?? 0.0;
        netVendorAmount =
            (settledRow['net_vendor_amount'] as num?)?.toDouble() ?? 0.0;

        final snapshotSubtotal = settledRow['subtotal_before_tax'] as num?;
        hasTaxBreakdown = snapshotSubtotal != null;
        subtotalBeforeTax = snapshotSubtotal?.toDouble() ?? 0.0;
        taxAmount =
            (settledRow['tax_amount'] as num?)?.toDouble() ?? 0.0;

        // Rate shown against the correct base; "(locked)" signals immutability.
        final base = hasTaxBreakdown ? subtotalBeforeTax : bookingGross;
        final effectivePct = base > 0 ? commissionAmount / base * 100 : 0.0;
        commissionLabel = '${effectivePct.toStringAsFixed(1)}% (locked)';
      } else {
        // Live computation — Platform Commission on pre-tax item amounts only.
        bookingGross = rawTotal;
        subtotalBeforeTax = rawSubtotal;
        taxAmount = rawTotal - rawSubtotal + rawDiscount;
        hasTaxBreakdown = true;

        final result = _computeCommissionWithMixed(
          items: items,
          scopedConfigs: scopedConfigs,
          fallbackRule: fallbackRule,
          vcsFallbackRule: vcsFallbackRule,
        );
        commissionAmount = _applyReducedCommission(result.commission, reducedPct);
        // Vendor receives the pre-tax service amount minus commission.
        // Tax is never included in the vendor receivable.
        netVendorAmount =
            (subtotalBeforeTax - commissionAmount).clamp(0.0, double.infinity);

        if (result.isMixed) {
          commissionLabel = 'Mixed';
        } else if (subtotalBeforeTax > 0) {
          commissionLabel =
              '${(commissionAmount / subtotalBeforeTax * 100).toStringAsFixed(1)}%';
        } else {
          commissionLabel = '0%';
        }
      }

      String? settlementId;
      DateTime? settledAt;
      String? referenceNumber;
      if (isPaid) {
        settlementId = settledRow['settlement_id'] as String?;
        final detail = settlementsById[settlementId];
        settledAt =
            DateTime.tryParse(detail?['settled_at'] as String? ?? '');
        referenceNumber = detail?['reference_number'] as String?;
      }

      return VendorBookingRow(
        bookingId: bookingId,
        vendorId: vendorId,
        completedAt: completedAt,
        bookingGross: bookingGross,
        subtotalBeforeTax: subtotalBeforeTax,
        taxAmount: taxAmount,
        hasTaxBreakdown: hasTaxBreakdown,
        serviceChargeAmount: serviceChargeAmount,
        commissionAmount: commissionAmount,
        netVendorAmount: netVendorAmount,
        commissionLabel: commissionLabel,
        isPaid: isPaid,
        settlementId: settlementId,
        settledAt: settledAt,
        referenceNumber: referenceNumber,
      );
    }).toList();
  }

  // ── Earnings summaries ─────────────────────────────────────────────────────

  Future<List<VendorEarningsSummary>> fetchEarningsSummaries() async {
    final vendorsFuture = _supabase
        .from('vendors')
        .select('id, business_name, owner_name, is_active')
        .order('business_name');
    final bookingsFuture = _supabase
        .from('bookings')
        .select('id, vendor_id, deleted_vendor_id, vendor_name, subtotal, total_amount')
        .eq('status', 'completed')
        .inFilter('payment_method', ['razorpay', 'online', 'upi_dodo']);
    final settlementsFuture = _supabase
        .from('vendor_settlements')
        .select('vendor_id, vendor_name, settled_at');
    final rulesFuture = _supabase
        .from('commission_rules')
        .select('rule_type, target_id, commission_type, commission_value')
        .eq('is_enabled', true);
    final reducedPctsFuture = _fetchAllReducedPcts();

    final vendors = await vendorsFuture;
    final bookings = await bookingsFuture;
    final settlements = await settlementsFuture;
    final allRulesRaw = await rulesFuture;

    final bookingIds =
        (bookings as List).map((b) => b['id'] as String).toList();

    List<Map<String, dynamic>> items = const [];
    final settledNet = <String, double>{};

    if (bookingIds.isNotEmpty) {
      final itemsFuture2 = _supabase
          .from('booking_items')
          .select('booking_id, service_id, catalog_parent_node_id, total_price, custom_service_id')
          .inFilter('booking_id', bookingIds);
      final settledFuture2 = _supabase
          .from('vendor_settlement_bookings')
          .select('booking_id, net_vendor_amount')
          .inFilter('booking_id', bookingIds);

      final itemsRaw = await itemsFuture2;
      final settledRaw = await settledFuture2;

      items = (itemsRaw as List).cast<Map<String, dynamic>>();
      for (final s in settledRaw as List) {
        settledNet[s['booking_id'] as String] =
            (s['net_vendor_amount'] as num?)?.toDouble() ?? 0.0;
      }
    }

    final rulesIndex = _indexRules(allRulesRaw.cast<Map<String, dynamic>>());
    final vcsGlobalRule = rulesIndex.vcsGlobalRule;

    final bookingsByVendor = <String, List<Map<String, dynamic>>>{};
    final deletedVendorNames = <String, String>{};
    for (final b in bookings) {
      final vid = (b['vendor_id'] as String?) ??
          (b['deleted_vendor_id'] as String?) ??
          '';
      if (vid.isNotEmpty) {
        bookingsByVendor.putIfAbsent(vid, () => []).add(b);
        final vName = b['vendor_name'] as String?;
        if (vName != null && vName.isNotEmpty) {
          deletedVendorNames[vid] = vName;
        }
      }
    }

    final itemsByBooking = <String, List<Map<String, dynamic>>>{};
    final uniquePairs = <String, (String?, String?, String?)>{};
    for (final item in items) {
      final bid = item['booking_id'] as String? ?? '';
      if (bid.isNotEmpty) itemsByBooking.putIfAbsent(bid, () => []).add(item);
      final serviceId = item['service_id'] as String? ?? '';
      final parentNodeId = item['catalog_parent_node_id'] as String?;
      final customServiceId = item['custom_service_id'] as String?;
      if (serviceId.isNotEmpty) {
        uniquePairs['$serviceId:$parentNodeId'] = (serviceId, parentNodeId, null);
      } else if (customServiceId != null && customServiceId.isNotEmpty) {
        uniquePairs['custom:$customServiceId'] = (null, null, customServiceId);
      }
    }

    final settlementsByVendor = <String, List<Map<String, dynamic>>>{};
    for (final s in settlements as List) {
      final vid = s['vendor_id'] as String? ?? '';
      if (vid.isNotEmpty) {
        settlementsByVendor.putIfAbsent(vid, () => [])
            .add(s as Map<String, dynamic>);
        final vName = s['vendor_name'] as String?;
        if (vName != null && vName.isNotEmpty) {
          deletedVendorNames.putIfAbsent(vid, () => vName);
        }
      }
    }

    final allVendorsList = <Map<String, dynamic>>[
      ...(vendors as List).cast<Map<String, dynamic>>(),
    ];
    final knownVendorIds =
        allVendorsList.map((v) => v['id'] as String).toSet();
    final historicalVendorIds = <String>{
      ...bookingsByVendor.keys,
      ...settlementsByVendor.keys,
    };
    for (final vid in historicalVendorIds) {
      if (!knownVendorIds.contains(vid)) {
        allVendorsList.add({
          'id': vid,
          'business_name': deletedVendorNames[vid] ?? 'Deleted Vendor',
          'owner_name': null,
          'is_active': false,
        });
      }
    }

    final scopedConfigs = <String, Map<String, dynamic>?>{};
    await _batchResolveScopedCommission(uniquePairs, scopedConfigs);
    final reducedPctsMap = await reducedPctsFuture;

    return allVendorsList.map<VendorEarningsSummary>((v) {
      final vendorId = v['id'] as String;
      final vb = bookingsByVendor[vendorId] ?? [];
      final vs = settlementsByVendor[vendorId] ?? [];

      final fallbackRule = _resolveRule(
        vendorId,
        null,
        rulesIndex.vendorRules,
        rulesIndex.categoryRules,
        rulesIndex.globalRule,
      );
      final reducedPct = reducedPctsMap[vendorId] ?? 0.0;

      var pendingOrdersCount = 0;
      var paidOrdersCount = 0;
      var totalPending = 0.0;
      var totalPaid = 0.0;

      for (final b in vb) {
        final bookingId = b['id'] as String;
        // Use pre-tax subtotal as the vendor's earnings base for pending orders.
        final subtotal = (b['subtotal'] as num?)?.toDouble() ??
            (b['total_amount'] as num?)?.toDouble() ??
            0.0;
        final bookingItems = itemsByBooking[bookingId] ?? [];

        if (settledNet.containsKey(bookingId)) {
          paidOrdersCount++;
          totalPaid += settledNet[bookingId]!;
        } else {
          final commission = _applyReducedCommission(
            _computeVendorCommission(
              items: bookingItems,
              scopedConfigs: scopedConfigs,
              fallbackRule: fallbackRule,
              vcsFallbackRule: vcsGlobalRule,
            ),
            reducedPct,
          );
          pendingOrdersCount++;
          totalPending += (subtotal - commission).clamp(0.0, double.infinity);
        }
      }

      DateTime? lastSettlementAt;
      if (vs.isNotEmpty) {
        final dates = vs
            .map((s) => DateTime.tryParse(s['settled_at'] as String? ?? ''))
            .whereType<DateTime>()
            .toList();
        if (dates.isNotEmpty) {
          lastSettlementAt = dates.reduce((a, b) => a.isAfter(b) ? a : b);
        }
      }

      return VendorEarningsSummary(
        vendorId: vendorId,
        vendorName: v['business_name'] as String? ?? '',
        ownerName: v['owner_name'] as String?,
        isActive: v['is_active'] as bool? ?? false,
        pendingOrdersCount: pendingOrdersCount,
        paidOrdersCount: paidOrdersCount,
        totalPending: totalPending,
        totalPaid: totalPaid,
        lastSettlementAt: lastSettlementAt,
      );
    }).toList();
  }

  Future<VendorEarningsSummary?> fetchEarningsSummaryForVendor(
      String vendorId) async {
    if (vendorId.isEmpty) return null;

    final reducedPctFuture2 = _fetchVendorReducedPct(vendorId);

    final vendorFuture = _supabase
        .from('vendors')
        .select('business_name, owner_name, is_active')
        .eq('id', vendorId)
        .maybeSingle();
    final bookingsFuture = _supabase
        .from('bookings')
        .select('id, subtotal, total_amount, vendor_name')
        .or('vendor_id.eq.$vendorId,deleted_vendor_id.eq.$vendorId')
        .eq('status', 'completed')
        .inFilter('payment_method', ['razorpay', 'online', 'upi_dodo']);
    final settlementsFuture = _supabase
        .from('vendor_settlements')
        .select('settled_at, vendor_name')
        .eq('vendor_id', vendorId)
        .order('settled_at', ascending: false);
    final rulesFuture = _supabase
        .from('commission_rules')
        .select('rule_type, target_id, commission_type, commission_value')
        .eq('is_enabled', true);

    final vendorData = await vendorFuture;
    final bookingsData = await bookingsFuture;
    final settlementsData = await settlementsFuture;
    final allRulesRaw = await rulesFuture;

    final bookingIds =
        (bookingsData as List).map((b) => b['id'] as String).toList();

    List<Map<String, dynamic>> items = const [];
    final settledNet = <String, double>{};

    if (bookingIds.isNotEmpty) {
      final itemsFuture2 = _supabase
          .from('booking_items')
          .select('booking_id, service_id, catalog_parent_node_id, total_price, custom_service_id')
          .inFilter('booking_id', bookingIds);
      final settledFuture2 = _supabase
          .from('vendor_settlement_bookings')
          .select('booking_id, net_vendor_amount')
          .inFilter('booking_id', bookingIds);

      items = ((await itemsFuture2) as List).cast<Map<String, dynamic>>();
      for (final s in (await settledFuture2) as List) {
        settledNet[s['booking_id'] as String] =
            (s['net_vendor_amount'] as num?)?.toDouble() ?? 0.0;
      }
    }

    final rulesIndex = _indexRules(allRulesRaw.cast<Map<String, dynamic>>());
    final fallbackRule = _resolveRule(
      vendorId,
      null,
      rulesIndex.vendorRules,
      rulesIndex.categoryRules,
      rulesIndex.globalRule,
    );
    final vcsFallbackRule2 = rulesIndex.vcsGlobalRule;

    final uniquePairs = <String, (String?, String?, String?)>{};
    final itemsByBooking = <String, List<Map<String, dynamic>>>{};
    for (final item in items) {
      final bid = item['booking_id'] as String? ?? '';
      if (bid.isNotEmpty) itemsByBooking.putIfAbsent(bid, () => []).add(item);
      final serviceId = item['service_id'] as String? ?? '';
      final parentNodeId = item['catalog_parent_node_id'] as String?;
      final customServiceId = item['custom_service_id'] as String?;
      if (serviceId.isNotEmpty) {
        uniquePairs['$serviceId:$parentNodeId'] = (serviceId, parentNodeId, null);
      } else if (customServiceId != null && customServiceId.isNotEmpty) {
        uniquePairs['custom:$customServiceId'] = (null, null, customServiceId);
      }
    }

    final scopedConfigs = <String, Map<String, dynamic>?>{};
    await _batchResolveScopedCommission(uniquePairs, scopedConfigs);
    final reducedPct2 = await reducedPctFuture2;

    var pendingOrdersCount = 0;
    var paidOrdersCount = 0;
    var totalPending = 0.0;
    var totalPaid = 0.0;

    for (final b in bookingsData) {
      final bookingId = b['id'] as String;
      final subtotal = (b['subtotal'] as num?)?.toDouble() ??
          (b['total_amount'] as num?)?.toDouble() ??
          0.0;
      final bookingItems = itemsByBooking[bookingId] ?? [];

      if (settledNet.containsKey(bookingId)) {
        paidOrdersCount++;
        totalPaid += settledNet[bookingId]!;
      } else {
        final commission = _applyReducedCommission(
          _computeVendorCommission(
            items: bookingItems,
            scopedConfigs: scopedConfigs,
            fallbackRule: fallbackRule,
            vcsFallbackRule: vcsFallbackRule2,
          ),
          reducedPct2,
        );
        pendingOrdersCount++;
        totalPending += (subtotal - commission).clamp(0.0, double.infinity);
      }
    }

    DateTime? lastSettlementAt;
    if ((settlementsData as List).isNotEmpty) {
      lastSettlementAt = DateTime.tryParse(
          settlementsData.first['settled_at'] as String? ?? '');
    }

    String fallbackVendorName = '';
    if ((bookingsData as List).isNotEmpty) {
      fallbackVendorName =
          (bookingsData.first['vendor_name'] as String?) ?? '';
    }
    if (fallbackVendorName.isEmpty && (settlementsData as List).isNotEmpty) {
      fallbackVendorName =
          (settlementsData.first['vendor_name'] as String?) ?? '';
    }

    return VendorEarningsSummary(
      vendorId: vendorId,
      vendorName: (vendorData?['business_name'] as String?) ??
          (fallbackVendorName.isNotEmpty ? fallbackVendorName : 'Deleted Vendor'),
      ownerName: vendorData?['owner_name'] as String?,
      isActive: vendorData?['is_active'] as bool? ?? false,
      pendingOrdersCount: pendingOrdersCount,
      paidOrdersCount: paidOrdersCount,
      totalPending: totalPending,
      totalPaid: totalPaid,
      lastSettlementAt: lastSettlementAt,
    );
  }

  // ── Settlement records ─────────────────────────────────────────────────────

  Future<List<VendorSettlement>> fetchSettlements({String? vendorId}) async {
    final hasVendor = vendorId != null && vendorId.isNotEmpty;
    final data = await (hasVendor
        ? _supabase
            .from('vendor_settlements')
            .select()
            .eq('vendor_id', vendorId)
            .order('settled_at', ascending: false)
        : _supabase
            .from('vendor_settlements')
            .select()
            .order('settled_at', ascending: false));
    return (data as List<dynamic>)
        .map((r) => VendorSettlement.fromMap(r as Map<String, dynamic>))
        .toList();
  }

  /// Atomically pays a batch of bookings via [create_vendor_settlement_batch].
  /// All validations and inserts happen in a single DB transaction.
  Future<String> createSettlementBatch({
    required String vendorId,
    required String vendorName,
    required List<VendorBookingRow> bookings,
    required String settledBy,
    String? paymentMethod,
    String? referenceNumber,
    String? notes,
  }) async {
    final bookingsJson = bookings
        .map((b) => {
              'booking_id': b.bookingId,
              'booking_gross': b.bookingGross,
              'subtotal_before_tax': b.subtotalBeforeTax,
              'tax_amount': b.taxAmount,
              'commission_base': b.subtotalBeforeTax,
              'commission_amount': b.commissionAmount,
              'net_vendor_amount': b.netVendorAmount,
            })
        .toList();

    final result = await _supabase.rpc(
      'create_vendor_settlement_batch',
      params: {
        'p_vendor_id': vendorId,
        'p_vendor_name': vendorName,
        'p_settled_by': settledBy,
        'p_payment_method': paymentMethod ?? '',
        'p_reference_number': referenceNumber ?? '',
        'p_notes': notes ?? '',
        'p_bookings': bookingsJson,
      },
    );
    return result as String;
  }

  // ── Monthly stats ──────────────────────────────────────────────────────────

  Future<(double amount, int count)> fetchThisMonthStats() async {
    final now = DateTime.now();
    final firstOfMonth = DateTime(now.year, now.month);
    final data = await _supabase
        .from('vendor_settlements')
        .select('amount')
        .gte('settled_at', firstOfMonth.toIso8601String());
    final list = data as List<dynamic>;
    final total = list.fold<double>(
        0.0,
        (sum, s) =>
            sum + ((s['amount'] as num?)?.toDouble() ?? 0.0));
    return (total, list.length);
  }
}
