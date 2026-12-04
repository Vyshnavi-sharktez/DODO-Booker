import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../auth/application/providers/auth_provider.dart';
import '../../../vendor_service_requests/application/providers/vendor_service_requests_providers.dart';
import '../../../vendor_service_requests/domain/models/vendor_service_request.dart';
import '../../data/vendor_detail_repository.dart';
import '../../domain/models/vendor.dart';
import '../../domain/models/vendor_detail.dart';

import '../../domain/models/vendor_penalty_record.dart';
import '../../domain/models/vendor_wallet_info.dart';

final vendorDetailRepositoryProvider =
    Provider<VendorDetailRepository>((ref) {
  return VendorDetailRepository(ref.watch(supabaseClientProvider));
});

final vendorByIdProvider =
    FutureProvider.autoDispose.family<Vendor, String>((ref, vendorId) {
  return ref.watch(vendorDetailRepositoryProvider).fetchVendorById(vendorId);
});

final vendorDocumentsProvider =
    FutureProvider.autoDispose.family<List<VendorDocument>, String>(
  (ref, vendorId) {
    return ref
        .watch(vendorDetailRepositoryProvider)
        .fetchDocuments(vendorId);
  },
);

final vendorServiceAreasProvider =
    FutureProvider.autoDispose.family<List<VendorServiceArea>, String>(
  (ref, vendorId) {
    return ref
        .watch(vendorDetailRepositoryProvider)
        .fetchServiceAreas(vendorId);
  },
);

/// All service areas across all vendors — used by BookingAssignmentDialog
/// for client-side distance ranking without per-vendor round-trips.
final allVendorServiceAreasProvider =
    FutureProvider<Map<String, List<VendorServiceArea>>>((ref) {
  return ref
      .watch(vendorDetailRepositoryProvider)
      .fetchAllServiceAreas();
});

final vendorBookingStatsProvider =
    FutureProvider.autoDispose.family<VendorBookingStats, String>(
  (ref, vendorId) {
    return ref
        .watch(vendorDetailRepositoryProvider)
        .fetchBookingStats(vendorId);
  },
);

final vendorPenaltyHistoryProvider =
    FutureProvider.autoDispose.family<List<VendorPenaltyRecord>, String>(
  (ref, vendorId) {
    return ref
        .watch(vendorDetailRepositoryProvider)
        .fetchPenaltyHistory(vendorId);
  },
);

final vendorWalletInfoProvider =
    FutureProvider.autoDispose.family<VendorWalletInfo, String>(
  (ref, vendorId) {
    return ref
        .watch(vendorDetailRepositoryProvider)
        .fetchVendorWalletInfo(vendorId);
  },
);

final vendorPlatformServicesProvider =
    StreamProvider.autoDispose.family<List<VendorPlatformService>, String>(
  (ref, vendorId) {
    return ref
        .watch(vendorDetailRepositoryProvider)
        .streamVendorPlatformServices(vendorId);
  },
);

final adminCatalogParentMapProvider =
    FutureProvider.autoDispose<Map<String, String?>>((ref) {
  return ref.watch(vendorDetailRepositoryProvider).fetchCatalogParentMap();
});

final vendorWalletTransactionsProvider =
    FutureProvider.autoDispose.family<List<VendorWalletTransaction>, String>(
  (ref, vendorId) {
    return ref
        .watch(vendorDetailRepositoryProvider)
        .fetchWalletTransactions(vendorId);
  },
);

final vendorVcsServicesProvider =
    FutureProvider.autoDispose.family<List<VendorServiceRequest>, String>(
  (ref, vendorId) async {
    final repo = ref.watch(vendorServiceRequestsRepositoryProvider);
    final all = await repo.fetchByVendor(vendorId);
    return all
        .where((r) =>
            r.requestType == 'new_service' &&
            r.status == 'completed' &&
            r.isActive)
        .toList();
  },
);
