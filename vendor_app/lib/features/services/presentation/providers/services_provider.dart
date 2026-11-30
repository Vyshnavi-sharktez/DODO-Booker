import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/network/supabase_client_provider.dart';
import '../../../auth/presentation/providers/auth_controller.dart';
import '../../data/datasources/services_remote_datasource.dart';
import '../../data/repositories/services_repository_impl.dart';
import '../../domain/models/assigned_service.dart';
import '../../domain/models/catalog_node.dart';
import '../../domain/models/catalog_service.dart';
import '../../domain/models/vendor_category_model.dart';
import '../../domain/models/vendor_service_request_model.dart';
import '../../domain/repositories/i_services_repository.dart';
import '../../domain/usecases/assign_services_usecase.dart';
import '../../domain/usecases/get_catalog_services_usecase.dart';
import '../../domain/usecases/get_vendor_services_usecase.dart';
import '../../domain/usecases/remove_vendor_service_usecase.dart';
import '../../domain/usecases/toggle_service_usecase.dart';

// ── DI chain ─────────────────────────────────────────────────────────────────

final servicesDatasourceProvider = Provider<ServicesRemoteDatasource>(
  (ref) => ServicesRemoteDatasource(ref.watch(supabaseClientProvider)),
);

final servicesRepositoryProvider = Provider<IServicesRepository>(
  (ref) => ServicesRepositoryImpl(ref.watch(servicesDatasourceProvider)),
);

final getVendorServicesUseCaseProvider = Provider<GetVendorServicesUseCase>(
  (ref) => GetVendorServicesUseCase(ref.watch(servicesRepositoryProvider)),
);

final getCatalogServicesUseCaseProvider = Provider<GetCatalogServicesUseCase>(
  (ref) => GetCatalogServicesUseCase(ref.watch(servicesRepositoryProvider)),
);

final assignServicesUseCaseProvider = Provider<AssignServicesUseCase>(
  (ref) => AssignServicesUseCase(ref.watch(servicesRepositoryProvider)),
);

final toggleServiceUseCaseProvider = Provider<ToggleServiceUseCase>(
  (ref) => ToggleServiceUseCase(ref.watch(servicesRepositoryProvider)),
);

final removeVendorServiceUseCaseProvider = Provider<RemoveVendorServiceUseCase>(
  (ref) => RemoveVendorServiceUseCase(ref.watch(servicesRepositoryProvider)),
);

// ── Global catalog active flag (real-time) ────────────────────────────────────

final catalogActiveProvider = StreamProvider<bool>((ref) {
  return ref
      .watch(supabaseClientProvider)
      .from('settings')
      .stream(primaryKey: ['setting_key'])
      .eq('setting_key', 'catalog_active')
      .map((rows) => rows.isEmpty || rows.first['setting_value'] != 'false')
      .handleError((_) => true);
});

// ── Data providers ────────────────────────────────────────────────────────────

final vendorServicesProvider =
    FutureProvider.autoDispose<List<AssignedService>>((ref) {
  final user = ref.watch(currentVendorUserProvider);
  if (user == null) return Future.value([]);
  return ref.read(getVendorServicesUseCaseProvider).call(user.id);
});

final catalogServicesProvider =
    FutureProvider.autoDispose<List<CatalogService>>((ref) {
  final active = ref.watch(catalogActiveProvider).valueOrNull ?? true;
  if (!active) return Future.value([]);
  return ref.read(getCatalogServicesUseCaseProvider).call();
});

// ── Catalog parent-name map for root-category resolution ─────────────────────

/// nodeName → parentName (null when the node is itself a root category).
final catalogParentMapProvider = FutureProvider.autoDispose<Map<String, String?>>(
  (ref) async {
    final active = ref.watch(catalogActiveProvider).valueOrNull ?? true;
    if (!active) return {};
    final rows =
        await ref.read(servicesDatasourceProvider).fetchCatalogTree();
    return {
      for (final row in rows)
        (row['name'] as String? ?? ''): row['parent_name'] as String?,
    };
  },
);

final myServiceRequestsProvider =
    StreamProvider.autoDispose<List<VendorServiceRequestModel>>((ref) {
  final user = ref.watch(currentVendorUserProvider);
  if (user == null) return Stream.value([]);
  return ref
      .watch(supabaseClientProvider)
      .from('vendor_service_requests')
      .stream(primaryKey: ['id'])
      .eq('vendor_id', user.id)
      .map((rows) => (rows.map(VendorServiceRequestModel.fromMap).toList()
        ..sort((a, b) =>
            (b.createdAt ?? DateTime(0)).compareTo(a.createdAt ?? DateTime(0)))));
});

final myVendorCategoriesProvider =
    StreamProvider.autoDispose<List<VendorCategoryModel>>((ref) {
  final user = ref.watch(currentVendorUserProvider);
  if (user == null) return Stream.value([]);
  return ref
      .watch(supabaseClientProvider)
      .from('vendor_categories')
      .stream(primaryKey: ['id'])
      .eq('vendor_id', user.id)
      .map((rows) => rows.map(VendorCategoryModel.fromMap).toList());
});

final vendorTrendingServicesProvider = FutureProvider<List<CatalogService>>(
  (ref) async {
    final active = ref.watch(catalogActiveProvider).valueOrNull ?? true;
    if (!active) return [];
    final maps =
        await ref.read(servicesDatasourceProvider).fetchTrendingServices();
    return maps.map(CatalogService.fromMap).toList();
  },
);

/// All bookable DODO catalog services for the "Available DODO Services" sheet.
/// Bypasses the global catalog toggle — always populated.
final dodoServicesForCloneProvider =
    FutureProvider.autoDispose<List<CatalogService>>((ref) async {
  final maps =
      await ref.read(servicesDatasourceProvider).fetchDodoServicesForClone();
  return maps.map(CatalogService.fromMap).toList();
});

/// Full catalog tree (all active nodes) for vendor hierarchical navigation.
/// Used by the clone sheet and add-service page to mirror the admin hierarchy.
final catalogTreeForVendorProvider =
    FutureProvider.autoDispose<List<CatalogNode>>((ref) async {
  final maps =
      await ref.read(servicesDatasourceProvider).fetchCatalogTreeForVendor();
  return maps.map(CatalogNode.fromMap).toList();
});

/// Set of catalog_node IDs already cloned by the current vendor.
/// Streams vendor_service_requests for realtime "All Added" state in the sheet.
final vendorClonedSourceIdsProvider =
    StreamProvider.autoDispose<Set<String>>((ref) {
  final user = ref.watch(currentVendorUserProvider);
  if (user == null) return Stream.value(const {});
  return ref
      .watch(supabaseClientProvider)
      .from('vendor_service_requests')
      .stream(primaryKey: ['id'])
      .eq('vendor_id', user.id)
      .map((rows) => {
            for (final row in rows)
              if (row['source_catalog_node_id'] != null &&
                  row['request_type'] == 'new_service' &&
                  row['status'] != 'deleted' &&
                  row['status'] != 'rejected')
                row['source_catalog_node_id'] as String,
          });
});

/// Static FAQs for a single catalog service, fetched from service_faqs table.
/// Uses the same query as the Customer App's catalogNodeFaqsProvider.
final vendorServiceFaqsProvider = FutureProvider.autoDispose
    .family<List<({String question, String answer})>, String>(
  (ref, serviceId) async {
    final maps = await ref
        .read(servicesDatasourceProvider)
        .fetchServiceFaqs(serviceId);
    return maps
        .map((m) => (
              question: (m['question'] as String?) ?? '',
              answer: (m['answer'] as String?) ?? '',
            ))
        .where((f) => f.question.isNotEmpty && f.answer.isNotEmpty)
        .toList();
  },
);

// ── Action notifiers ──────────────────────────────────────────────────────────

class AssignServicesNotifier extends StateNotifier<AsyncValue<void>> {
  AssignServicesNotifier(this._useCase) : super(const AsyncValue.data(null));
  final AssignServicesUseCase _useCase;

  Future<void> assign(String vendorId, List<String> serviceIds) async {
    state = const AsyncValue.loading();
    state = await AsyncValue.guard(
      () => _useCase(vendorId, serviceIds),
    );
  }
}

final assignServicesProvider = StateNotifierProvider<
    AssignServicesNotifier, AsyncValue<void>>(
  (ref) => AssignServicesNotifier(ref.read(assignServicesUseCaseProvider)),
);
