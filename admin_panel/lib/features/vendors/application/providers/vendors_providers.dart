import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../auth/application/providers/auth_provider.dart';
import '../../data/vendors_repository.dart';
import '../../domain/models/vendor.dart';

final vendorsRepositoryProvider = Provider<VendorsRepository>((ref) {
  return VendorsRepository(ref.watch(supabaseClientProvider));
});

class VendorsNotifier extends StateNotifier<AsyncValue<List<Vendor>>> {
  final VendorsRepository _repo;
  final SupabaseClient _supabase;
  RealtimeChannel? _channel;

  VendorsNotifier(this._repo, this._supabase) : super(const AsyncValue.loading()) {
    _load();
    _subscribe();
  }

  void _subscribe() {
    _channel = _supabase
        .channel('admin_vendors')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'vendors',
          callback: (_) => _load(),
        )
        .subscribe();
  }

  @override
  void dispose() {
    _channel?.unsubscribe();
    super.dispose();
  }

  Future<void> _load() async {
    if (!state.hasValue) state = const AsyncValue.loading();
    state = await AsyncValue.guard(_repo.fetchVendors);
  }

  Future<void> refresh() => _load();

  Future<void> createVendor({
    required String businessName,
    String? ownerName,
    required String phone,
    required String email,
    required String city,
    String? address,
    required String status,
    required bool isActive,
    double? rating,
    double? latitude,
    double? longitude,
    double commissionRate = 0.0,
    bool isPreferredVendor = false,
    double preferredVendorFee = 0.0,
  }) async {
    await _repo.createVendor(
      businessName: businessName,
      ownerName: ownerName,
      phone: phone,
      email: email,
      city: city,
      address: address,
      status: status,
      isActive: isActive,
      rating: rating,
      latitude: latitude,
      longitude: longitude,
      commissionRate: commissionRate,
      isPreferredVendor: isPreferredVendor,
      preferredVendorFee: preferredVendorFee,
    );
    await _load();
  }

  Future<void> updateVendor(
    String id, {
    required String businessName,
    String? ownerName,
    required String phone,
    required String email,
    required String city,
    String? address,
    required String status,
    required bool isActive,
    double? rating,
    double? latitude,
    double? longitude,
    double? commissionRate,
    bool isPreferredVendor = false,
    double preferredVendorFee = 0.0,
  }) async {
    await _repo.updateVendor(
      id,
      businessName: businessName,
      ownerName: ownerName,
      phone: phone,
      email: email,
      city: city,
      address: address,
      status: status,
      isActive: isActive,
      rating: rating,
      latitude: latitude,
      longitude: longitude,
      commissionRate: commissionRate,
      isPreferredVendor: isPreferredVendor,
      preferredVendorFee: preferredVendorFee,
    );
    await _load();
  }

  Future<Map<String, dynamic>> deleteVendor(String id) async {
    final result = await _repo.deleteVendor(id);
    await _load();
    return result;
  }

  Future<Map<String, dynamic>> reactivateVendor(String id) async {
    final result = await _repo.reactivateVendor(id);
    await _load();
    return result;
  }

  Future<void> notifyVendorToCompleteProfile(String vendorId) =>
      _repo.notifyVendorToCompleteProfile(vendorId);

  Future<void> toggleActive(String id, {required bool currentIsActive}) async {
    final newIsActive = !currentIsActive;
    final newStatus = newIsActive ? 'active' : 'inactive';
    final current = state.valueOrNull;
    if (current != null) {
      state = AsyncValue.data(
        current
            .map((v) => v.id == id
                ? v.copyWith(isActive: newIsActive, status: newStatus)
                : v)
            .toList(),
      );
    }
    try {
      await _repo.updateActive(id, isActive: newIsActive);
    } catch (e) {
      await _load();
      rethrow;
    }
  }
}

final vendorsNotifierProvider =
    StateNotifierProvider<VendorsNotifier, AsyncValue<List<Vendor>>>((ref) {
  return VendorsNotifier(
    ref.watch(vendorsRepositoryProvider),
    ref.watch(supabaseClientProvider),
  );
});
