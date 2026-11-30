import 'package:supabase_flutter/supabase_flutter.dart';

class VendorGlobalSchedulingConfig {
  const VendorGlobalSchedulingConfig({
    this.id,
    required this.vendorId,
    required this.isEnabled,
    required this.workingDays,
    required this.maxBookingsPerSlot,
    required this.slots,
    this.slotStartTime,
    this.slotEndTime,
    this.slotIntervalHours = 0,
    this.slotIntervalMinutes = 30,
    required this.status,
    this.rejectionReason,
  });

  final String? id;
  final String vendorId;
  final bool isEnabled;
  final List<int> workingDays;
  final int maxBookingsPerSlot;
  final List<String> slots;
  final String? slotStartTime;
  final String? slotEndTime;
  final int slotIntervalHours;
  final int slotIntervalMinutes;
  final String status; // pending | approved | rejected
  final String? rejectionReason;

  factory VendorGlobalSchedulingConfig.defaults(String vendorId) =>
      VendorGlobalSchedulingConfig(
        vendorId: vendorId,
        isEnabled: false,
        workingDays: const [1, 2, 3, 4, 5],
        maxBookingsPerSlot: 5,
        slots: const [],
        slotIntervalHours: 0,
        slotIntervalMinutes: 30,
        status: 'pending',
      );

  factory VendorGlobalSchedulingConfig.fromMap(Map<String, dynamic> m) =>
      VendorGlobalSchedulingConfig(
        id: m['id'] as String?,
        vendorId: m['vendor_id'] as String,
        isEnabled: (m['is_enabled'] as bool?) ?? false,
        workingDays: ((m['working_days'] as List?)
                ?.map((e) => (e as num).toInt())
                .toList()) ??
            [1, 2, 3, 4, 5],
        maxBookingsPerSlot: (m['max_bookings_per_slot'] as num?)?.toInt() ?? 5,
        slots: ((m['slots'] as List?)?.cast<String>()) ?? [],
        slotStartTime: m['slot_start_time'] as String?,
        slotEndTime: m['slot_end_time'] as String?,
        slotIntervalHours: (m['slot_interval_hours'] as num?)?.toInt() ?? 0,
        slotIntervalMinutes: (m['slot_interval_minutes'] as num?)?.toInt() ?? 30,
        status: (m['status'] as String?) ?? 'pending',
        rejectionReason: m['rejection_reason'] as String?,
      );
}

class VendorGlobalSchedulingRepository {
  const VendorGlobalSchedulingRepository(this._client);
  final SupabaseClient _client;

  Future<VendorGlobalSchedulingConfig?> fetch(String vendorId) async {
    final rows = await _client
        .from('vendor_global_scheduling')
        .select()
        .eq('vendor_id', vendorId)
        .limit(1);
    if (rows.isEmpty) return null;
    return VendorGlobalSchedulingConfig.fromMap(rows.first as Map<String, dynamic>);
  }

  Future<VendorGlobalSchedulingConfig> submit({
    required String vendorId,
    required bool isEnabled,
    required List<int> workingDays,
    required int maxBookingsPerSlot,
    required List<String> slots,
    String? slotStartTime,
    String? slotEndTime,
    required int slotIntervalHours,
    required int slotIntervalMinutes,
  }) async {
    final row = await _client.rpc('submit_vendor_global_scheduling', params: {
      'p_vendor_id': vendorId,
      'p_is_enabled': isEnabled,
      'p_working_days': workingDays,
      'p_max_bookings_per_slot': maxBookingsPerSlot,
      'p_slots': slots,
      'p_slot_start_time': slotStartTime,
      'p_slot_end_time': slotEndTime,
      'p_slot_interval_hours': slotIntervalHours,
      'p_slot_interval_minutes': slotIntervalMinutes,
    });
    return VendorGlobalSchedulingConfig.fromMap(
        Map<String, dynamic>.from(row as Map));
  }
}
