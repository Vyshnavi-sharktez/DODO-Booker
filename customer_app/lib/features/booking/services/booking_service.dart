import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../models/time_slot_model.dart';
import '../../../models/booking_model.dart';
import '../../../features/catalog/models/catalog_node_model.dart';
import '../../../models/address_model.dart';
import '../../../models/addon_model.dart';
import '../../../features/tax/services/tax_service.dart';
import '../../../features/amc/models/amc_plan_model.dart';
import '../../../features/amc/services/amc_visit_number_service.dart';
import 'coupon_service.dart';


class AvailabilityBlockedException implements Exception {
  final String? reason;
  const AvailabilityBlockedException({this.reason});
  @override
  String toString() => reason?.isNotEmpty == true
      ? reason!
      : 'Vendor unavailable on this date.';
}

class BookingService {
  static const _phoneKey = 'dodo_auth_phone';
  final _client = Supabase.instance.client;
  final _couponService = CouponService();
  final _taxService = TaxService();

  // ── Internal helpers ────────────────────────────────────────────────────────

  Future<String> _getCustomerId() async {
    final phone = (await SharedPreferences.getInstance()).getString(_phoneKey);
    if (phone == null) throw Exception('Not authenticated');
    debugPrint('[DODO][Booking] Looking up customer_id for phone=$phone');
    final row = await _client
        .from('customers')
        .select('id, is_active')
        .eq('phone', phone)
        .single();
    if (!(row['is_active'] as bool? ?? true)) {
      throw Exception(
          'Your account is currently unable to place new bookings. '
          'Please contact our support team for assistance.');
    }
    return row['id'] as String;
  }

  // ── Time slots (dynamic from service_scheduling table) ──────────────────────

  Future<List<TimeSlotModel>> fetchAvailableSlots(
    String dateStr,
    String serviceId, {
    String? parentNodeId,
    String? vendorId,
    String? customServiceId,
  }) async {
    debugPrint('[DODO][Slots] ══════════ fetchAvailableSlots ══════════');
    debugPrint('[DODO][Slots] date=$dateStr  serviceId="$serviceId"  parentNodeId=$parentNodeId  vendorId=$vendorId  customServiceId=$customServiceId');

    // ── VCS (Vendor Catalog Services) Scheduling Priority ────────────────────
    // Single-service VCS cart priority:
    //   1. Service-level scheduling (if enabled and configured)
    //   2. Vendor global scheduling (approved)
    //   3. Admin global scheduling
    //
    // Multi-service VCS cart priority (multiple distinct services from the same vendor):
    //   1. Vendor global scheduling (approved) — do NOT merge individual service schedules
    //   2. Admin global scheduling
    final isVcs = customServiceId != null;
    if (isVcs) {
      final vcsIds = customServiceId
          .split(',')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      final isMultiServiceVcs = vcsIds.length > 1;
      final vcsId = vcsIds.isNotEmpty ? vcsIds.first : serviceId;
      final allVcsIds = vcsIds.isNotEmpty
          ? vcsIds
          : (serviceId.isNotEmpty ? <String>[serviceId] : const <String>[]);
      var effectiveVendorId = vendorId;

      if (effectiveVendorId == null && vcsId.isNotEmpty) {
        try {
          final vsrRow = await _client
              .from('vendor_service_requests')
              .select('vendor_id')
              .eq('id', vcsId)
              .maybeSingle();
          effectiveVendorId = vsrRow?['vendor_id'] as String?;
          debugPrint('[DODO][Slots][VCS] Resolved vendorId=$effectiveVendorId for customServiceId=$vcsId');
        } catch (e) {
          debugPrint('[DODO][Slots][VCS] Warning: vendor_id lookup failed: $e');
        }
      }

      if (isMultiServiceVcs) {
        debugPrint('[DODO][Slots][VCS] Multi-service cart (${vcsIds.length} services: $vcsIds) → skipping Tier 1 (individual service schedules), prioritizing Vendor Global → Admin Global');
      }

      // ── Tier 1: Service-level scheduling (Single-service cart ONLY) ────────
      if (!isMultiServiceVcs && vcsId.isNotEmpty) {
        // 1a. Service-specific calendar override for this date
        try {
          final calRows = await _client
              .from('calendar_schedules')
              .select()
              .eq('service_id', vcsId)
              .eq('schedule_date', dateStr);
          if (calRows.isNotEmpty) {
            final calCfg = Map<String, dynamic>.from(calRows.first as Map);
            final calEnabled = (calCfg['is_enabled'] as bool?) ?? true;
            final calSlots = _extractOrGenerateSlotLabels(calCfg);
            if (calEnabled && calSlots.isNotEmpty) {
              debugPrint('[DODO][Slots][VCS] Tier 1: using service calendar override for $dateStr');
              return await _buildSlots(
                dateStr,
                vcsId,
                calCfg,
                configSource: 'vcs-service-calendar',
                vendorId: effectiveVendorId,
                skipWorkingDaysCheck: true,
                allServiceIds: allVcsIds,
              );
            }
          }
        } catch (e) {
          debugPrint('[DODO][Slots][VCS] Warning: service calendar check failed: $e');
        }

        // 1b. Service-level schedule in catalog_node_configs (via RPC or direct query)
        Map<String, dynamic>? serviceNodeCfg;
        try {
          final scopedResult = await _client.rpc(
            'resolve_catalog_module_config',
            params: {
              'p_module': 'scheduling',
              'p_service_id': vcsId,
              'p_parent_id': parentNodeId,
              'p_custom_service_id': vcsId,
            },
          );
          if (scopedResult != null && scopedResult is Map) {
            serviceNodeCfg = Map<String, dynamic>.from(scopedResult);
          }
        } catch (e) {
          debugPrint('[DODO][Slots][VCS] Warning: resolve_catalog_module_config failed: $e');
        }

        if (serviceNodeCfg == null) {
          try {
            final row = await _client
                .from('catalog_node_configs')
                .select('config, is_enabled')
                .eq('custom_service_id', vcsId)
                .eq('module', 'scheduling')
                .maybeSingle();
            if (row != null && (row['is_enabled'] as bool? ?? true)) {
              final rawCfg = row['config'];
              if (rawCfg is Map) {
                serviceNodeCfg = Map<String, dynamic>.from(rawCfg);
              }
            }
          } catch (e) {
            debugPrint('[DODO][Slots][VCS] Warning: direct catalog_node_configs query failed: $e');
          }
        }

        if (_isScheduleConfigured(serviceNodeCfg)) {
          debugPrint('[DODO][Slots][VCS] Tier 1: using service-level schedule (catalog_node_configs)');
          return await _buildSlots(
            dateStr,
            vcsId,
            serviceNodeCfg!,
            configSource: 'vcs-service-level',
            vendorId: effectiveVendorId,
            allServiceIds: allVcsIds,
          );
        }

        // 1c. Service-level schedule in service_scheduling (Admin Vendor Catalog Scheduling dialog)
        try {
          final svcRows = await _client
              .from('service_scheduling')
              .select()
              .eq('service_id', vcsId)
              .limit(1);
          if (svcRows.isNotEmpty) {
            final svcCfg = Map<String, dynamic>.from(svcRows.first as Map);
            final useGlobal = (svcCfg['use_global_schedule'] as bool?) ?? false;
            if (!useGlobal && _isScheduleConfigured(svcCfg)) {
              debugPrint('[DODO][Slots][VCS] Tier 1: using service-level schedule (service_scheduling)');
              return await _buildSlots(
                dateStr,
                vcsId,
                svcCfg,
                configSource: 'vcs-service-scheduling',
                vendorId: effectiveVendorId,
                allServiceIds: allVcsIds,
              );
            }
          }
        } catch (e) {
          debugPrint('[DODO][Slots][VCS] Warning: service_scheduling check failed: $e');
        }

        debugPrint('[DODO][Slots][VCS] Tier 1 (Service-level) not enabled/configured → falling back to Tier 2 (Vendor global)');
      }

      // ── Tier 2: Vendor global scheduling ───────────────────────────────────
      if (effectiveVendorId != null && effectiveVendorId.isNotEmpty) {
        try {
          final vendorGlobalRows = await _client
              .from('vendor_global_scheduling')
              .select()
              .eq('vendor_id', effectiveVendorId)
              .eq('status', 'approved')
              .limit(1);
          if (vendorGlobalRows.isNotEmpty) {
            final vgCfg = Map<String, dynamic>.from(vendorGlobalRows.first as Map);
            if (_isScheduleConfigured(vgCfg)) {
              debugPrint('[DODO][Slots][VCS] Tier 2: using approved vendor global schedule for vendor=$effectiveVendorId');
              return await _buildSlots(
                dateStr,
                vcsId,
                vgCfg,
                configSource: isMultiServiceVcs
                    ? 'vcs-multi-vendor-global'
                    : 'vcs-vendor-global',
                vendorId: effectiveVendorId,
                allServiceIds: allVcsIds,
                preserveScheduleCapacity: isMultiServiceVcs,
              );
            }
          }
        } catch (e) {
          debugPrint('[DODO][Slots][VCS] Warning: vendor_global_scheduling check failed: $e');
        }
      }

      debugPrint('[DODO][Slots][VCS] Tier 2 (Vendor global) not enabled/configured → falling back to Tier 3 (Admin global)');

      // ── Tier 3: Admin global scheduling ────────────────────────────────────
      // 3a. Admin global calendar override for this date
      try {
        final globalCalRows = await _client
            .from('calendar_schedules')
            .select()
            .isFilter('service_id', null)
            .eq('schedule_date', dateStr);
        if (globalCalRows.isNotEmpty) {
          final calCfg = Map<String, dynamic>.from(globalCalRows.first as Map);
          final calEnabled = (calCfg['is_enabled'] as bool?) ?? true;
          if (!calEnabled) {
            debugPrint('[DODO][Slots][VCS] Tier 3: global calendar override disabled for $dateStr → returning []');
            return [];
          }
          if (_extractOrGenerateSlotLabels(calCfg).isNotEmpty) {
            debugPrint('[DODO][Slots][VCS] Tier 3: using admin global calendar override for $dateStr');
            return await _buildSlots(
              dateStr,
              vcsId,
              calCfg,
              configSource: isMultiServiceVcs
                  ? 'vcs-multi-admin-global-calendar'
                  : 'vcs-admin-global-calendar',
              vendorId: effectiveVendorId,
              skipWorkingDaysCheck: true,
              allServiceIds: allVcsIds,
              preserveScheduleCapacity: isMultiServiceVcs,
            );
          }
        }
      } catch (e) {
        debugPrint('[DODO][Slots][VCS] Warning: admin global calendar check failed: $e');
      }

      // 3b. Admin global weekly schedule (global_scheduling)
      try {
        final globalRows = await _client
            .from('global_scheduling')
            .select()
            .order('updated_at', ascending: false)
            .limit(1);
        if (globalRows.isNotEmpty) {
          final adminGlobalCfg = Map<String, dynamic>.from(globalRows.first as Map);
          if (_isScheduleConfigured(adminGlobalCfg)) {
            debugPrint('[DODO][Slots][VCS] Tier 3: using admin global schedule (global_scheduling)');
            return await _buildSlots(
              dateStr,
              vcsId,
              adminGlobalCfg,
              configSource: isMultiServiceVcs
                  ? 'vcs-multi-admin-global'
                  : 'vcs-admin-global',
              vendorId: effectiveVendorId,
              allServiceIds: allVcsIds,
              preserveScheduleCapacity: isMultiServiceVcs,
            );
          }
        }
      } catch (e) {
        debugPrint('[DODO][Slots][VCS] Warning: global_scheduling check failed: $e');
      }

      debugPrint('[DODO][Slots][VCS] No configured schedule found across Tiers 1, 2, or 3 → returning []');
      return [];
    }

    // ── -1. Check calendar schedule overrides (highest priority) ────────────
    // A calendar override for this specific date bypasses the normal weekly
    // schedule entirely. Service-level override takes priority over global.
    if (serviceId.isNotEmpty) {
      try {
        final calRows = await _client
            .from('calendar_schedules')
            .select()
            .eq('service_id', serviceId)
            .eq('schedule_date', dateStr);
        if (calRows.isNotEmpty) {
          final calCfg = Map<String, dynamic>.from(calRows.first as Map);
          debugPrint('[DODO][Slots] CONFIG SOURCE: service calendar override for $dateStr');
          final calEnabled = (calCfg['is_enabled'] as bool?) ?? true;
          if (!calEnabled) {
            debugPrint('[DODO][Slots] → returning [] (service calendar override disabled)');
            return [];
          }
          return await _buildSlots(dateStr, serviceId, calCfg,
              configSource: 'service-calendar',
              vendorId: vendorId,
              skipWorkingDaysCheck: true);
        }
      } catch (e) {
        debugPrint('[DODO][Slots] Warning: service calendar check failed (non-fatal): $e');
      }
    }
    // Global calendar override
    try {
      final globalCalRows = await _client
          .from('calendar_schedules')
          .select()
          .isFilter('service_id', null)
          .eq('schedule_date', dateStr);
      if (globalCalRows.isNotEmpty) {
        final calCfg = Map<String, dynamic>.from(globalCalRows.first as Map);
        debugPrint('[DODO][Slots] CONFIG SOURCE: global calendar override for $dateStr');
        final calEnabled = (calCfg['is_enabled'] as bool?) ?? true;
        if (!calEnabled) {
          debugPrint('[DODO][Slots] → returning [] (global calendar override disabled)');
          return [];
        }
        return await _buildSlots(dateStr, serviceId, calCfg,
            configSource: 'global-calendar',
            vendorId: vendorId,
            skipWorkingDaysCheck: true);
      }
    } catch (e) {
      debugPrint('[DODO][Slots] Warning: global calendar check failed (non-fatal): $e');
    }

    // ── 0. Try relationship/node-scoped scheduling config ───────────────────
    // Call the RPC even when parentNodeId is null: the function handles null
    // p_parent_id by checking node-scoped configs on the service itself (step B
    // in the RPC's resolution loop). Relationship-scoped configs still require a
    // non-null parentNodeId to match the correct edge.
    if (serviceId.isNotEmpty) {
      try {
        final scopedResult = await _client.rpc(
          'resolve_catalog_module_config',
          params: {
            'p_module': 'scheduling',
            'p_service_id': serviceId,
            'p_parent_id': parentNodeId,
            if (customServiceId != null)
              'p_custom_service_id': customServiceId,
          },
        );
        if (scopedResult != null && scopedResult is Map) {
          final scopedCfg = Map<String, dynamic>.from(scopedResult as Map);
          debugPrint('[DODO][Slots] CONFIG SOURCE: scoped (resolve_catalog_module_config)');
          debugPrint('[DODO][Slots] Scoped config raw: $scopedCfg');
          final isEnabled = (scopedCfg['is_enabled'] as bool?) ?? true;
          if (!isEnabled) {
            debugPrint('[DODO][Slots] → returning [] (scoped scheduling disabled)');
            return [];
          }
          // await so that any exception from _buildSlots is caught by this
          // try/catch rather than propagating as an unhandled Future rejection.
          return await _buildSlots(dateStr, serviceId, scopedCfg,
              configSource: 'scoped', vendorId: vendorId);
        } else {
          debugPrint('[DODO][Slots] RPC returned null — no scoped config, falling through to global');
        }
      } catch (e) {
        debugPrint('[DODO][Slots] Warning: scoped scheduling RPC failed, falling through: $e');
      }
    }

    // ── 0.5. Check approved vendor global scheduling ────────────────────────
    // Applies to vendor-associated services (VCS / vendor own catalog).
    // Only effective when approved; pending/rejected are ignored.
    if (vendorId != null) {
      try {
        final vendorGlobalRows = await _client
            .from('vendor_global_scheduling')
            .select()
            .eq('vendor_id', vendorId)
            .eq('status', 'approved')
            .limit(1);
        if (vendorGlobalRows.isNotEmpty) {
          final vgCfg =
              Map<String, dynamic>.from(vendorGlobalRows.first as Map);
          debugPrint('[DODO][Slots] CONFIG SOURCE: vendor-global (approved)');
          if (_isScheduleConfigured(vgCfg)) {
            return await _buildSlots(dateStr, serviceId, vgCfg,
                configSource: 'vendor-global', vendorId: vendorId);
          }
          debugPrint(
              '[DODO][Slots] Vendor global scheduling not enabled/configured, falling through');
        } else {
          debugPrint(
              '[DODO][Slots] No approved vendor global scheduling for vendor=$vendorId, falling through');
        }
      } catch (e) {
        debugPrint(
            '[DODO][Slots] Warning: vendor global scheduling check failed (non-fatal): $e');
      }
    }

    // ── 1. Fetch global scheduling config ───────────────────────────────────
    // Always loaded first so the master switch can be checked even when the
    // service has no service_scheduling row of its own.
    Map<String, dynamic>? globalCfg;
    try {
      final globalRows =
          await _client.from('global_scheduling').select().limit(1);
      if (globalRows.isNotEmpty) {
        globalCfg = globalRows.first as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[DODO][Slots] Warning: could not load global_scheduling: $e');
    }

    final globalMasterOn = (globalCfg?['is_enabled'] as bool?) ?? false;
    debugPrint('[DODO][Slots] globalMasterOn=$globalMasterOn');

    // ── 2. Resolve which schedule config to use ──────────────────────────────
    // Priority:
    //   1. Global master ON  → all services use global (no service row needed)
    //   2. Global master OFF + service opted in → this service uses global
    //   3. Global master OFF + not opted in     → service's own config
    //
    // `isEnabled` is tracked separately: global_scheduling.is_enabled is the
    // master switch, not a per-service scheduling-active flag.
    Map<String, dynamic>? scheduleCfg;
    bool isEnabled;

    if (globalMasterOn) {
      // Master ON → slot structure (working days, times) comes from global.
      // Capacity (max_bookings_per_slot) may be overridden at service level:
      // if service_scheduling has its own max AND use_global_schedule = false,
      // that max wins over the global max — same priority the lock_slot RPC uses.
      debugPrint('[DODO][Slots] CONFIG SOURCE: global (master override)');
      scheduleCfg = globalCfg;
      isEnabled = true;
      if (serviceId.isNotEmpty) {
        try {
          final svcRows = await _client
              .from('service_scheduling')
              .select('max_bookings_per_slot, use_global_schedule')
              .eq('service_id', serviceId);
          if (svcRows.isNotEmpty) {
            final svcRow = svcRows.first as Map<String, dynamic>;
            final svcMax = (svcRow['max_bookings_per_slot'] as num?)?.toInt();
            final useGlobal = (svcRow['use_global_schedule'] as bool?) ?? false;
            if (svcMax != null && svcMax > 0) {
              scheduleCfg = Map<String, dynamic>.from(globalCfg!)
                ..['max_bookings_per_slot'] = svcMax;
              debugPrint('[DODO][Slots] Service capacity override: max_bookings_per_slot=$svcMax');
            }
          }
        } catch (e) {
          debugPrint('[DODO][Slots] Warning: service capacity override check failed (non-fatal): $e');
        }
      }
    } else {
      // Master OFF → load the service's own row, then check per-service opt-in.
      Map<String, dynamic>? serviceCfg;
      if (serviceId.isNotEmpty) {
        try {
          final rows = await _client
              .from('service_scheduling')
              .select()
              .eq('service_id', serviceId);
          debugPrint('[DODO][Slots] Supabase returned ${rows.length} row(s) for service_id="$serviceId"');
          if (rows.isNotEmpty) {
            serviceCfg = rows.first as Map<String, dynamic>;
            debugPrint('[DODO][Slots] Raw serviceCfg: $serviceCfg');
          } else {
            debugPrint('[DODO][Slots] ⚠ No row found in service_scheduling for service_id="$serviceId"');
          }
        } catch (e) {
          debugPrint('[DODO][Slots] ✗ Supabase query failed: $e');
        }
      } else {
        debugPrint('[DODO][Slots] ⚠ serviceId is empty — skipping DB query');
      }

      isEnabled = (serviceCfg?['is_enabled'] as bool?) ?? true;
      final serviceOptedIn =
          (serviceCfg?['use_global_schedule'] as bool?) ?? false;
      debugPrint('[DODO][Slots] serviceOptedIn=$serviceOptedIn  isEnabled=$isEnabled');

      if (serviceOptedIn && globalCfg != null) {
        debugPrint('[DODO][Slots] CONFIG SOURCE: global (per-service opt-in)');
        // Slot structure from global, but product capacity may still override.
        final svcMax = (serviceCfg?['max_bookings_per_slot'] as num?)?.toInt();
        scheduleCfg = svcMax != null && svcMax > 0
            ? (Map<String, dynamic>.from(globalCfg!)..['max_bookings_per_slot'] = svcMax)
            : globalCfg;
        if (svcMax != null && svcMax > 0) {
          debugPrint('[DODO][Slots] Service capacity override (opted-in): max_bookings_per_slot=$svcMax');
        }
      } else {
        debugPrint('[DODO][Slots] CONFIG SOURCE: service-specific (service_scheduling table)');
        scheduleCfg = serviceCfg;
      }
    }

    if (scheduleCfg == null) {
      debugPrint('[DODO][Slots] → returning [] (no scheduling config found)');
      return [];
    }

    debugPrint('[DODO][Slots] is_enabled=$isEnabled');
    if (!isEnabled) {
      debugPrint('[DODO][Slots] → returning [] (scheduling disabled)');
      return [];
    }

    return await _buildSlots(dateStr, serviceId, scheduleCfg, vendorId: vendorId);
  }

  /// Shared slot-generation logic used by both scoped and fallback paths.
  /// Set [skipWorkingDaysCheck] = true for calendar overrides, which apply to
  /// a specific date regardless of the configured working days.
  Future<List<TimeSlotModel>> _buildSlots(
      String dateStr, String serviceId, Map<String, dynamic> cfg,
      {String configSource = 'unknown',
      String? vendorId,
      bool skipWorkingDaysCheck = false,
      List<String>? allServiceIds,
      bool preserveScheduleCapacity = false}) async {
    debugPrint('[DODO][Slots] ── _buildSlots: configSource=$configSource');

    // ── Check working day ────────────────────────────────────────────────────
    if (!skipWorkingDaysCheck) {
      final date = DateTime.parse(dateStr);
      final dayOfWeek = date.weekday == 7 ? 0 : date.weekday;
      final workingDays = (cfg['working_days'] as List?)
              ?.map((e) => (e as num).toInt())
              .toList() ??
          [1, 2, 3, 4, 5];
      debugPrint('[DODO][Slots] STAGE working-day: date=$dateStr  '
          'dart.weekday=${date.weekday}  mapped=$dayOfWeek  '
          'working_days=$workingDays  → pass=${workingDays.contains(dayOfWeek)}');
      if (!workingDays.contains(dayOfWeek)) {
        debugPrint('[DODO][Slots] → returning [] ($dateStr is not a working day)');
        return [];
      }
    } else {
      debugPrint('[DODO][Slots] STAGE working-day: skipped (calendar override)');
    }

    // ── Read slot list (or generate from start/end/interval if slots is empty) ─
    final labels = _extractOrGenerateSlotLabels(cfg);
    debugPrint('[DODO][Slots] STAGE parse-slots: count=${labels.length} labels=$labels');
    var maxBookings = (cfg['max_bookings_per_slot'] as num?)?.toInt() ?? 5;

    final effectiveServiceIds = (allServiceIds != null && allServiceIds.isNotEmpty)
        ? allServiceIds
        : (serviceId.isNotEmpty ? <String>[serviceId] : const <String>[]);

    // ── Parallel data fetch: availability block + node config + bookings ─────
    // All four are independent — run them concurrently instead of sequentially.
    var blockedSlots = <String>[];
    final capacityMap = <String, int>{};

    if (effectiveServiceIds.isNotEmpty) {
      // Build queries now; execute in parallel below.
      final baseBookingsQ = _client
          .from('bookings')
          .select('id, scheduled_time, status')
          .eq('service_date', dateStr)
          .inFilter('service_id', effectiveServiceIds)
          .not('scheduled_time', 'is', null);

      final results = await Future.wait<dynamic>([
        // 0 — availability blocks across all services in the cart
        Future.wait<dynamic>(
          effectiveServiceIds.map<Future<dynamic>>(
            (sid) => _client.rpc('check_availability_block', params: {
              'p_service_id': sid,
              'p_vendor_id': vendorId,
              'p_date': dateStr,
            }).catchError((e) {
              debugPrint(
                  '[DODO][Slots] Warning: availability block check failed (non-fatal): $e');
              return null;
            }),
          ),
        ),
        // 1 — custom service max_bookings override (single-service only)
        preserveScheduleCapacity
            ? Future<dynamic>.value(null)
            : _client
                .from('catalog_node_configs')
                .select('config')
                .eq('custom_service_id', serviceId)
                .eq('module', 'scheduling')
                .maybeSingle()
                .catchError((e) {
                debugPrint(
                    '[DODO][Slots] Warning: custom service config check failed (non-fatal): $e');
                return null;
              }),
        // 2 — catalog service bookings (Path A)
        (vendorId != null
                ? baseBookingsQ.eq('preferred_vendor_id', vendorId)
                : baseBookingsQ)
            .catchError((e) {
          debugPrint('[DODO][Slots] Warning: could not load booking counts: $e');
          return <dynamic>[];
        }),
        // 3 — VCS booking_items (Path B, step 1)
        _client
            .from('booking_items')
            .select('booking_id')
            .inFilter('custom_service_id', effectiveServiceIds)
            .catchError((e) {
          debugPrint('[DODO][Slots] Warning: booking_items fetch failed: $e');
          return <dynamic>[];
        }),
      ]);

      // Process availability block results across all cart services
      final blockResults = results[0] as List;
      final blockedSet = <String>{};
      for (final blockResult in blockResults) {
        if (blockResult is List && blockResult.isNotEmpty) {
          final row = blockResult.first as Map<String, dynamic>;
          if (row['is_full_day_blocked'] as bool? ?? false) {
            final reason = row['block_reason'] as String?;
            debugPrint(
                '[DODO][Slots] → blocked (full-day availability block on $dateStr, reason=$reason)');
            throw AvailabilityBlockedException(reason: reason);
          }
          final rawBlocked = row['blocked_slots'];
          if (rawBlocked is List && rawBlocked.isNotEmpty) {
            blockedSet.addAll(rawBlocked.cast<String>());
          }
        }
      }
      if (blockedSet.isNotEmpty) {
        blockedSlots = blockedSet.toList();
        debugPrint('[DODO][Slots] Partial-day block: filtering slots $blockedSlots');
      }

      // Process custom service max_bookings override (single-service mode)
      final customRow = results[1] as Map<String, dynamic>?;
      if (customRow != null && !preserveScheduleCapacity) {
        final c = customRow['config'] as Map<String, dynamic>?;
        final customMax = (c?['max_bookings_per_slot'] as num?)?.toInt();
        if (customMax != null && customMax > 0) {
          maxBookings = customMax;
          debugPrint('[DODO][Slots] Custom service max_bookings override → $customMax');
        }
      }

      // Process Path A bookings (deduplicated by booking id)
      final countedBookingIds = <String>{};
      for (final row in (results[2] as List? ?? [])) {
        final bId = row['id'] as String?;
        if (bId != null && !countedBookingIds.add(bId)) continue;
        final status = (row['status'] as String?) ?? '';
        if (status == 'cancelled' || status == 'rejected') continue;
        final t = row['scheduled_time'] as String?;
        if (t != null) capacityMap[t] = (capacityMap[t] ?? 0) + 1;
      }

      // Process Path B (VCS) — needs booking_items result first, then one more fetch
      final vcsBookingIds = ((results[3] as List?) ?? [])
          .map((r) => (r as Map<String, dynamic>)['booking_id'] as String)
          .toSet()
          .toList();
      if (vcsBookingIds.isNotEmpty) {
        try {
          final vcsQ = _client
              .from('bookings')
              .select('id, scheduled_time, status')
              .eq('service_date', dateStr)
              .inFilter('id', vcsBookingIds)
              .not('scheduled_time', 'is', null);
          final vcsRows = vendorId != null
              ? await vcsQ.eq('preferred_vendor_id', vendorId)
              : await vcsQ;
          for (final row in vcsRows) {
            final bId = row['id'] as String?;
            if (bId != null && !countedBookingIds.add(bId)) continue;
            final status = (row['status'] as String?) ?? '';
            if (status == 'cancelled' || status == 'rejected') continue;
            final t = row['scheduled_time'] as String?;
            if (t != null) capacityMap[t] = (capacityMap[t] ?? 0) + 1;
          }
        } catch (e) {
          debugPrint('[DODO][Slots] Warning: VCS booking counts failed: $e');
        }
      }

      debugPrint('[DODO][Slots] Capacity map: $capacityMap');
    }

    debugPrint('[DODO][Slots] STAGE parse-slots: after trim=${labels.length} labels=$labels  maxBookings=$maxBookings');

    // ── Same-day lead-time filter ────────────────────────────────────────────
    final now = DateTime.now();
    final todayStr = '${now.year}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
    final isToday = dateStr == todayStr;
    final cutoffNow = now.add(const Duration(hours: 1));
    final cutoffMin = isToday ? cutoffNow.hour * 60 + cutoffNow.minute : 0;
    debugPrint('[DODO][Slots] isToday=$isToday  '
        'now=${now.hour}:${now.minute.toString().padLeft(2, '0')}  '
        'cutoffMin=$cutoffMin (${cutoffMin ~/ 60}:${(cutoffMin % 60).toString().padLeft(2, '0')})');

    // ── Vendor busy check ────────────────────────────────────────────────────
    // Uses the get_vendor_busy_status SECURITY DEFINER RPC — the customer app
    // must not read other customers' bookings directly via the bookings table.
    int vendorBusyUntilMin = 0;
    if (vendorId != null && isToday) {
      final nowMin = now.hour * 60 + now.minute;
      try {
        final result = await _client.rpc('get_vendor_busy_status', params: {
          'p_vendor_id': vendorId,
          'p_service_date': dateStr,
          'p_now_minutes': nowMin,
        });
        final rows = result as List;
        if (rows.isNotEmpty) {
          final row = rows.first as Map<String, dynamic>;
          final isBusy = row['is_busy'] as bool? ?? false;
          final busyUntilMin = (row['busy_until_minutes'] as num?)?.toInt();
          if (isBusy && busyUntilMin != null) {
            vendorBusyUntilMin = busyUntilMin;
            debugPrint('[DODO][Slots] Vendor $vendorId busy until approx. '
                '${vendorBusyUntilMin ~/ 60}:${(vendorBusyUntilMin % 60).toString().padLeft(2, '0')}');
          }
        }
      } catch (e) {
        debugPrint('[DODO][Slots] Warning: vendor busy check failed: $e');
      }
    }

    // ── Batch-fetch all slot_locks for this service+date in two queries ───────
    // Previously: 2 queries × N slots = 2N roundtrips. Now: 2 total.
    final lockCountMap = <String, int>{};   // slot_time → checkout lock count
    final rejectionSet = <String>{};         // slot_times with active rejection locks
    if (effectiveServiceIds.isNotEmpty) {
      try {
        final nowIso = DateTime.now().toUtc().toIso8601String();
        final lockResults = await Future.wait([
          () {
            var q = _client
                .from('slot_locks')
                .select('slot_time')
                .inFilter('service_id', effectiveServiceIds)
                .eq('service_date', dateStr)
                .eq('lock_type', 'checkout')
                .gt('expires_at', nowIso);
            return vendorId != null
                ? q.eq('vendor_id', vendorId)
                : q.isFilter('vendor_id', null);
          }(),
          () {
            var q = _client
                .from('slot_locks')
                .select('slot_time')
                .inFilter('service_id', effectiveServiceIds)
                .eq('service_date', dateStr)
                .eq('lock_type', 'rejection')
                .gt('expires_at', nowIso);
            return vendorId != null
                ? q.eq('vendor_id', vendorId)
                : q.isFilter('vendor_id', null);
          }(),
        ]);
        for (final row in (lockResults[0] as List)) {
          final t = (row as Map<String, dynamic>)['slot_time'] as String?;
          if (t != null) lockCountMap[t] = (lockCountMap[t] ?? 0) + 1;
        }
        for (final row in (lockResults[1] as List)) {
          final t = (row as Map<String, dynamic>)['slot_time'] as String?;
          if (t != null) rejectionSet.add(t);
        }
        debugPrint('[DODO][Slots] Slot locks: checkout=$lockCountMap  rejections=$rejectionSet');
      } catch (e) {
        debugPrint('[DODO][Slots] Warning: slot_locks batch check failed (non-fatal): $e');
      }
    }

    // ── Build TimeSlotModel list ─────────────────────────────────────────────
    final result = <TimeSlotModel>[];
    for (final label in labels) {
      final slotMin = _labelToMinutes(label);
      if (isToday && slotMin < cutoffMin) {
        debugPrint(
            '[DODO][Slots]   "$label" ($slotMin min) — FILTERED (before cutoff $cutoffMin)');
        continue;
      }
      if (vendorBusyUntilMin > 0 && slotMin < vendorBusyUntilMin) {
        debugPrint(
            '[DODO][Slots]   "$label" ($slotMin min) — FILTERED (vendor busy until $vendorBusyUntilMin)');
        continue;
      }
      if (blockedSlots.contains(label)) {
        debugPrint('[DODO][Slots]   "$label" — FILTERED (availability block)');
        continue;
      }
      final bookedCount = capacityMap[label] ?? 0;
      final lockCount = lockCountMap[label] ?? 0;
      final hasRejectionLock = rejectionSet.contains(label);
      final isAvailable = !hasRejectionLock && (bookedCount + lockCount < maxBookings);
      debugPrint(
          '[DODO][Slots]   "$label" ($slotMin min) — KEPT  booked=$bookedCount/$maxBookings  locks=$lockCount  available=$isAvailable');
      result.add(TimeSlotModel(
        id: 'ts_${label.replaceAll(RegExp(r'[^0-9]'), '')}',
        label: label,
        period: _periodFor(slotMin),
        isAvailable: isAvailable,
      ));
    }
    final filteredByTime = labels.length - result.length;
    debugPrint('[DODO][Slots] STAGE summary: '
        'parsed=${labels.length}  '
        'filtered-by-time=$filteredByTime  '
        'returned=${result.length}');
    if (result.isEmpty && labels.isNotEmpty) {
      final cutoffHH = cutoffMin ~/ 60;
      final cutoffMM = (cutoffMin % 60).toString().padLeft(2, '0');
      debugPrint('[DODO][Slots] ⚠ All ${labels.length} slot(s) were filtered.'
          '  isToday=$isToday  cutoffMin=$cutoffMin ($cutoffHH:$cutoffMM)');
    }
    debugPrint('[DODO][Slots] → returning ${result.length} slot(s)');
    return result;
  }

  /// Returns true when [cfg] represents an enabled and configured schedule
  /// (i.e. `is_enabled == true`, non-empty `working_days`, and at least one
  /// configured or generated time slot). Capacity-only stub rows created by
  /// `saveMaxBookingsConfig` (`working_days: [], slots: []`) return false.
  bool _isScheduleConfigured(Map<String, dynamic>? cfg) {
    if (cfg == null) return false;
    final isEnabled = (cfg['is_enabled'] as bool?) ?? false;
    if (!isEnabled) return false;
    final rawDays = cfg['working_days'];
    if (rawDays is! List || rawDays.isEmpty) return false;
    final slots = _extractOrGenerateSlotLabels(cfg);
    return slots.isNotEmpty;
  }

  /// Extracts non-empty slot labels from `cfg['slots']`, or dynamically
  /// generates them from `slot_start_time`, `slot_end_time`,
  /// `slot_interval_hours`, and `slot_interval_minutes` when `slots` is empty.
  List<String> _extractOrGenerateSlotLabels(Map<String, dynamic> cfg) {
    final rawLabels = (cfg['slots'] as List?)?.cast<dynamic>().toList() ?? [];
    final explicit = rawLabels
        .map((e) => e.toString().trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (explicit.isNotEmpty) return explicit;

    final startTime = (cfg['slot_start_time'] as String?)?.trim();
    final endTime = (cfg['slot_end_time'] as String?)?.trim();
    if (startTime == null ||
        startTime.isEmpty ||
        endTime == null ||
        endTime.isEmpty) {
      return const [];
    }
    final iH = (cfg['slot_interval_hours'] as num?)?.toInt() ?? 0;
    final iM = (cfg['slot_interval_minutes'] as num?)?.toInt() ?? 30;
    final interval = iH * 60 + iM;
    if (interval <= 0) return const [];
    try {
      final startMin = _labelToMinutes(startTime);
      final endMin = _labelToMinutes(endTime);
      if (startMin >= endMin) return const [];
      final generated = <String>[];
      var current = startMin;
      while (current < endMin) {
        generated.add(_minutesToLabel(current));
        current += interval;
      }
      return generated;
    } catch (_) {
      return const [];
    }
  }

  // ── Create booking ──────────────────────────────────────────────────────────

  Future<double> _resolveTaxAmount(
      double subtotal, String serviceId, String? parentNodeId) async {
    final taxSettings =
        await _taxService.getResolvedTaxForService(serviceId, parentNodeId);
    return taxSettings.computeTax(subtotal);
  }

  Future<BookingModel> createBooking({
    required CatalogNodeModel service,
    required AddressModel address,
    required DateTime date,
    required TimeSlotModel slot,
    String? couponId,
    String? couponCode,
    double discountAmount = 0.0,
    double priceAdjustment = 0.0,
    List<SelectedAddon> selectedAddons = const [],
    String? parentNodeId,
    String? preferredVendorId,
    double? preferredVendorFeeAmount,
    AmcPlanModel? amcPlan,
    String paymentMethod = 'cod',
    String? upiReference,
  }) async {
    debugPrint('[DODO][Booking] createBooking started');
    debugPrint('[DODO][Booking] Service: ${service.name} (id=${service.id})');
    debugPrint('[DODO][Booking] Address object — id=${address.id}  lat=${address.latitude}  lng=${address.longitude}  full="${address.fullAddress}"');
    debugPrint('[DODO][Booking] Date: ${date.toIso8601String().substring(0, 10)}');
    debugPrint('[DODO][Booking] Slot: ${slot.label}');
    if (amcPlan != null) debugPrint('[DODO][Booking] AMC plan: ${amcPlan.name} (${amcPlan.recurrenceInterval}) ₹${amcPlan.pricePerVisit}/visit');

    // ── Validate service is currently bookable ───────────────────────────────
    if (!service.isCurrentlyAvailable) {
      debugPrint('[DODO][Booking] Blocked: service not bookable — isActive=${service.isActive} isBookable=${service.isBookable} availability=${service.availabilityStatus}');
      throw Exception(service.unavailabilityReason);
    }

    final customerId = await _getCustomerId();
    debugPrint('[DODO][Booking] customer_id=$customerId');

    final addonsTotal = amcPlan != null ? 0.0 : totalAddonsPrice(selectedAddons);
    final subtotal = amcPlan != null
        ? amcPlan.pricePerVisit
        : (service.basePrice ?? 0.0) + priceAdjustment + addonsTotal;
    final tax = await _resolveTaxAmount(subtotal, service.id, parentNodeId);
    final pvFee = preferredVendorFeeAmount ?? 0.0;
    final grossAmount = subtotal + tax + pvFee;
    final totalAmount = (grossAmount - discountAmount).clamp(0.0, double.infinity);
    final serviceDate = date.toIso8601String().substring(0, 10);

    if (couponId != null) {
      debugPrint('[DODO][Booking] Coupon: id=$couponId discount=₹${discountAmount.toStringAsFixed(2)}');
    }

    // ── Generate OTP before building payload ─────────────────────────────────
    final completionOtp = (100000 + Random().nextInt(900000)).toString();
    debugPrint('[OTP][Create] ══════════ OTP GENERATION ══════════');
    debugPrint('[OTP][Create] Generated OTP: $completionOtp  (len=${completionOtp.length})');

    // ── Look up existing active contract or create a new one ────────────────
    // Reuse an active contract so every visit belongs to the same contract.
    // Only create a new contract when none exists (first purchase) or the
    // existing one is already completed/cancelled.
    String? amcContractId;
    int amcVisitNumber = 1;
    if (amcPlan != null) {
      if (amcPlan.id.isNotEmpty) {
        final existing = await _client
            .from('amc_contracts')
            .select('id, visits_completed, num_visits')
            .eq('customer_id', customerId)
            .eq('service_id', service.id)
            .eq('amc_plan_id', amcPlan.id)
            .eq('status', 'active')
            .limit(1);
        final list = existing as List;
        if (list.isNotEmpty) {
          final row = list.first as Map<String, dynamic>;
          final completed = (row['visits_completed'] as num?)?.toInt() ?? 0;
          final total = (row['num_visits'] as num?)?.toInt() ?? 0;
          if (total == 0 || completed < total) {
            amcContractId = row['id'] as String;
            amcVisitNumber = await resolveNextAmcVisitNumber(_client, amcContractId);
            debugPrint('[AMC] Reusing contract id=$amcContractId  visits=$completed/$total → booking visit #$amcVisitNumber');
          }
        }
      }

      if (amcContractId == null) {
        debugPrint('[AMC][Insert] plan: id=${amcPlan.id}  planName=${amcPlan.planName}  packageDuration=${amcPlan.packageDuration}  serviceInterval=${amcPlan.serviceInterval}');
        debugPrint('[AMC][Insert] computed: packageDays=${amcPlan.packageDays}  intervalDays=${amcPlan.intervalDays}  numVisits=${amcPlan.numVisits}');
        debugPrint('[AMC][Insert] pricing: pricePerVisit=${amcPlan.pricePerVisit}  originalTotal=${amcPlan.originalTotal}  discountType=${amcPlan.discountType}  discountValue=${amcPlan.discountValue}  discountAmount=${amcPlan.discountAmount}  finalPrice=${amcPlan.finalPrice}');
        final contractRow = await _client.from('amc_contracts').insert({
          'customer_id': customerId,
          'service_id': service.id,
          'service_name': service.name,
          'plan_name': amcPlan.name,
          'recurrence_interval': amcPlan.recurrenceInterval,
          'price_per_visit': amcPlan.pricePerVisit,
          'status': 'active',
          'total_visits': amcPlan.numVisits,
          'amc_plan_id': amcPlan.id.isNotEmpty ? amcPlan.id : null,
          'package_duration': amcPlan.packageDuration,
          'service_interval': amcPlan.serviceInterval,
          'num_visits': amcPlan.numVisits,
          'original_total': amcPlan.originalTotal,
          'discount_type': amcPlan.discountType,
          'discount_value': amcPlan.discountValue,
          'discount_amount': amcPlan.discountAmount,
          'final_price': amcPlan.finalPrice,
        }).select('id').single();
        amcContractId = contractRow['id'] as String;
        debugPrint('[AMC][Insert] Contract created id=$amcContractId');
      }
    }

    // ── Check for existing unscheduled AMC visit (Option B lifecycle) ────────
    // When the DB trigger creates a next-visit placeholder (status=pending,
    // service_date=NULL), UPDATE that row instead of INSERTing a new booking.
    String? pendingVisitId;
    if (amcContractId != null) {
      pendingVisitId = await findUnscheduledAmcVisit(_client, amcContractId);
      if (pendingVisitId != null) {
        debugPrint('[DODO][Booking][AMC] Found unscheduled visit id=$pendingVisitId — scheduling instead of INSERT');
      }
    }

    // ── INSERT into bookings (or UPDATE existing pending AMC visit) ──────────
    debugPrint('[DODO][Booking] Booking payload — lat=${address.latitude}  lng=${address.longitude}');
    final Map<String, dynamic> bookingData;
    if (pendingVisitId != null) {
      await _client.from('bookings').update({
        'service_date': serviceDate,
        'scheduled_time': slot.label,
        'address': address.fullAddress,
        'notes': '${service.name} - ${slot.label}',
        'latitude': ?address.latitude,
        'longitude': ?address.longitude,
        'subtotal': subtotal,
        'tax_amount': tax,
        'discount_amount': discountAmount,
        'total_amount': totalAmount,
        'payment_method': paymentMethod,
        'payment_status': 'pending',
        'preferred_vendor_id': ?preferredVendorId,
        'vendor_id': ?preferredVendorId,
        if (pvFee > 0) 'preferred_vendor_fee_amount': pvFee,
      }).eq('id', pendingVisitId);
      bookingData = Map<String, dynamic>.from(
        await _client.from('bookings').select().eq('id', pendingVisitId).single(),
      );
      debugPrint('[DODO][Booking][AMC] Scheduled existing pending visit id=$pendingVisitId');
    } else {
      debugPrint('[DODO][Booking] Inserting into bookings table');
      final payload = {
        'customer_id': customerId,
        'service_date': serviceDate,
        'status': 'pending',
        'payment_method': paymentMethod,
        'payment_status': 'pending',
        if (upiReference != null && upiReference.isNotEmpty)
          'upi_reference': upiReference,
        'subtotal': subtotal,
        'tax_amount': tax,
        'discount_amount': discountAmount,
        'total_amount': totalAmount,
        'address': address.fullAddress,
        'notes': '${service.name} - ${slot.label}',
        'latitude': ?address.latitude,
        'longitude': ?address.longitude,
        'completion_otp': completionOtp,
        'scheduled_time': slot.label,
        'service_id': service.id,
        'preferred_vendor_id': ?preferredVendorId,
        if (pvFee > 0) 'preferred_vendor_fee_amount': pvFee,
        // Auto-assign: when customer picks a preferred vendor, write vendor_id
        // immediately so admin dispatch is bypassed for this booking.
        'vendor_id': ?preferredVendorId,
        if (couponCode != null) 'coupon_code': couponCode,
        if (amcPlan != null) ...{
          'is_amc': true,
          'amc_plan_name': amcPlan.name,
          'amc_recurrence_interval': amcPlan.recurrenceInterval,
          if (amcContractId != null) 'amc_contract_id': amcContractId,
          'amc_visit_number': amcVisitNumber,
        },
      };
      debugPrint('[OTP][Create] Payload keys    : ${payload.keys.toList()}');
      debugPrint('[OTP][Create] Payload otp val : ${payload['completion_otp']}');
      debugPrint('BOOKING LAT=${address.latitude}');
      debugPrint('BOOKING LNG=${address.longitude}');
      debugPrint('BOOKING PAYLOAD=$payload');
      bookingData = Map<String, dynamic>.from(
        await _client.from('bookings').insert(payload).select().single(),
      );
      debugPrint('[DODO][Booking] Booking created: id=${bookingData['id']}');
    }

    final bookingId = bookingData['id'] as String;

    // ── Verify OTP was written (INSERT path only) ────────────────────────────
    // The trigger-created placeholder already has an OTP; skip for UPDATE path.
    if (pendingVisitId == null) {
      final returnedOtp = bookingData['completion_otp'] as String?;
      debugPrint('[OTP][Create] Returned row keys: ${(bookingData).keys.toList()}');
      debugPrint('[OTP][Create] Returned otp val : $returnedOtp');
      if (returnedOtp == null) {
        // The INSERT ignored completion_otp — almost always a column-level
        // permission issue (column added after the RLS policy was created).
        // Fall back to an explicit UPDATE using the same session.
        debugPrint('[OTP][Create] ⚠ OTP missing from INSERT result — attempting UPDATE fallback');
        try {
          await _client
              .from('bookings')
              .update({'completion_otp': completionOtp})
              .eq('id', bookingId);
          debugPrint('[OTP][Create] ✓ UPDATE fallback succeeded — OTP=$completionOtp');
        } catch (e) {
          debugPrint('[OTP][Create] ✗ UPDATE fallback failed: $e');
          debugPrint('[OTP][Create]   ACTION REQUIRED: grant the customer role '
              'INSERT/UPDATE on bookings.completion_otp in Supabase dashboard');
        }
      } else {
        debugPrint('[OTP][Create] ✓ OTP written via INSERT: $returnedOtp');
      }
    }

    // ── INSERT into booking_items ─────────────────────────────────────────────
    // booking_items.service_id FK → catalog_nodes(id). Use service.id directly.
    try {
      debugPrint('[DODO][Booking] Inserting booking_item: service_id=${service.id} unit_price=$subtotal parentNodeId=$parentNodeId');
      await _client.from('booking_items').insert({
        'booking_id': bookingId,
        'service_id': service.id,
        'service_name': service.name,
        'quantity': 1,
        'unit_price': subtotal,
        'total_price': subtotal,
        if (parentNodeId != null) 'catalog_parent_node_id': parentNodeId,
      });
      debugPrint('[DODO][Booking] booking_item inserted');
    } catch (e) {
      debugPrint('[DODO][Booking] Warning: booking_item insert failed: $e');
    }

    // ── INSERT into booking_addons (non-fatal) ───────────────────────────────
    if (selectedAddons.isNotEmpty) {
      try {
        debugPrint('[DODO][Booking] Inserting ${selectedAddons.length} booking_addon(s)');
        await _client.from('booking_addons').insert(
          selectedAddons
              .map((a) => {
                    'booking_id': bookingId,
                    'addon_id': a.addonId,
                    'addon_name': a.addonName,
                    'addon_price': a.addonPrice,
                  })
              .toList(),
        );
        debugPrint('[DODO][Booking] booking_addons inserted');
      } catch (e) {
        debugPrint('[DODO][Booking] Warning: booking_addons insert failed (non-fatal): $e');
      }
    }

    // ── Increment coupon used_count ──────────────────────────────────────────
    if (couponId != null) {
      try {
        await _couponService.incrementUsedCount(couponId);
      } catch (e) {
        debugPrint('[DODO][Booking] Warning: coupon used_count increment failed (non-fatal): $e');
      }
    }

    // ── Notify customer of their new booking ─────────────────────────────────
    // Admin notification is handled by the DB trigger fn_notify_admin_new_booking
    // (AFTER INSERT ON bookings WHEN status = 'pending'), which includes customer
    // name, booking number, and amount. No Dart INSERT needed here.
    try {
      await _client.from('notifications').insert({
        'user_type': 'customer',
        'user_id': customerId,
        'title': 'Booking Created',
        'message': 'Your booking has been created successfully.',
        'notification_type': 'booking_created',
        'is_read': false,
        'entity_type': 'booking',
        'entity_id': bookingId,
      });
    } catch (e) {
      debugPrint('[DODO][Booking] Warning: customer booking_created notification failed (non-fatal): $e');
    }

    debugPrint('[DODO][Booking] Booking flow complete — id=$bookingId');

    return BookingModel(
      id: bookingId,
      bookingNumber: bookingData['booking_number']?.toString(),
      serviceId: service.id,
      serviceName: service.name,
      addressId: address.id,
      addressLabel: address.fullAddress,
      scheduledDate: date,
      timeSlot: slot.label,
      baseAmount: subtotal,
      taxAmount: tax,
      totalAmount: totalAmount,
      status: (bookingData['status'] as String?) ?? 'pending',
      createdAt: bookingData['created_at'] != null
          ? DateTime.parse(bookingData['created_at'] as String)
          : DateTime.now(),
      isAmc: amcPlan != null,
      amcPlanName: amcPlan?.name,
      amcRecurrenceInterval: amcPlan?.recurrenceInterval,
    );
  }
}

// ── Slot helpers ───────────────────────────────────────────────────────────────

/// Parses a slot label to minutes since midnight.
/// Accepts both "07:00 AM" and "07:00AM" (with or without space before AM/PM).
int _labelToMinutes(String label) {
  final upper = label.toUpperCase().replaceAll(' ', '');
  final isPm = upper.endsWith('PM');
  final timePart = upper.replaceAll('AM', '').replaceAll('PM', '');
  final timeParts = timePart.split(':');
  var hour = int.parse(timeParts[0]);
  final minute = int.parse(timeParts[1]);
  if (isPm && hour != 12) hour += 12;
  if (!isPm && hour == 12) hour = 0;
  return hour * 60 + minute;
}

/// Converts minutes-since-midnight to a 12-hour slot label (e.g. "09:00 AM").
String _minutesToLabel(int totalMinutes) {
  final hour24 = totalMinutes ~/ 60;
  final minute = totalMinutes % 60;
  final isPm = hour24 >= 12;
  var hour12 = hour24 % 12;
  if (hour12 == 0) hour12 = 12;
  return '${hour12.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')} ${isPm ? 'PM' : 'AM'}';
}

/// Maps minutes-since-midnight to a SlotPeriod bucket.
SlotPeriod _periodFor(int totalMinutes) {
  if (totalMinutes < 12 * 60) return SlotPeriod.morning;
  if (totalMinutes < 17 * 60) return SlotPeriod.afternoon;
  return SlotPeriod.evening;
}
