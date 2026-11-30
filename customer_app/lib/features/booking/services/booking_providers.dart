import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'booking_service.dart';
import '../../../features/address/services/address_providers.dart';
import '../../../models/address_model.dart';
import '../../../models/time_slot_model.dart';

export '../../../features/address/services/address_providers.dart'
    show addressNotifierProvider, addressServiceProvider;

final bookingServiceProvider = Provider<BookingService>(
  (ref) => BookingService(),
);

// Alias: derives from addressNotifierProvider so address CRUD is reflected here.
final addressesProvider = Provider<AsyncValue<List<AddressModel>>>(
  (ref) => ref.watch(addressNotifierProvider),
);

// Key: (date, serviceId, parentNodeId?, vendorId?, customServiceId?).
// parentNodeId drives scoped scheduling resolution for DODO catalog services.
// customServiceId (vendor_service_requests.id) drives resolution for vendor custom services.
// vendorId filters capacity to only that vendor's bookings when set.
final timeSlotsProvider = FutureProvider.family<List<TimeSlotModel>,
    ({String date, String serviceId, String? parentNodeId, String? vendorId, String? customServiceId})>(
  (ref, key) => ref.read(bookingServiceProvider).fetchAvailableSlots(
        key.date,
        key.serviceId,
        parentNodeId: key.parentNodeId,
        vendorId: key.vendorId,
        customServiceId: key.customServiceId,
      ),
);

/// Holds the preferred vendor selected during the current booking session.
/// Reset to the default (no selection) before each new flow starts.
final selectedPreferredVendorProvider =
    StateProvider<({String? id, String? name, double fee})>(
  (_) => (id: null, name: null, fee: 0.0),
);

/// Fetches the resolved scheduling config JSONB for a VCS service (or any
/// catalog service with a scoped scheduling override), for display on the
/// service detail page. Returns null when no scheduling config is found.
/// Key: ({serviceId, customServiceId?}).
final resolvedSchedulingConfigProvider =
    FutureProvider.family<Map<String, dynamic>?,
        ({String serviceId, String? customServiceId})>(
  (ref, key) async {
    if (key.customServiceId == null) return null;
    try {
      final result = await Supabase.instance.client.rpc(
        'resolve_catalog_module_config',
        params: {
          'p_module': 'scheduling',
          'p_service_id': key.serviceId,
          'p_parent_id': null,
          'p_custom_service_id': key.customServiceId,
        },
      );
      if (result != null && result is Map) {
        return Map<String, dynamic>.from(result);
      }
    } catch (_) {}
    return null;
  },
);
