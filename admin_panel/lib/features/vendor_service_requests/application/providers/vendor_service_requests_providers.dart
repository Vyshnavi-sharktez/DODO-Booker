import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../auth/application/providers/auth_provider.dart';
import '../../data/vendor_service_requests_repository.dart';
import '../../domain/models/vendor_service_request.dart';

class DodoCloneGroup {
  const DodoCloneGroup({
    required this.vendorId,
    required this.vendorName,
    required this.vendorCategoryId,
    required this.categoryName,
    required this.serviceCount,
    required this.serviceNames,
    required this.submittedAt,
    required this.status,
    this.requestType = 'new_service',
  });

  final String vendorId;
  final String vendorName;
  final String? vendorCategoryId;
  final String categoryName;
  final int serviceCount;
  final List<String> serviceNames;
  final DateTime submittedAt;
  final String status; // pending | completed | rejected
  final String requestType; // new_service | delete_service

  bool get isPending => status == 'pending';
  bool get isPendingDeletion =>
      status == 'pending_deletion' ||
      (requestType == 'delete_service' && status == 'pending');
  bool get isDeletionRequest => requestType == 'delete_service';
  bool get isActionable => isPending || isPendingDeletion;
  bool get isCompleted => status == 'completed';
  bool get isRejected => status == 'rejected';

  factory DodoCloneGroup.fromMap(Map<String, dynamic> m) => DodoCloneGroup(
        vendorId: m['vendor_id'] as String,
        vendorName: m['vendor_name'] as String? ?? '—',
        vendorCategoryId: m['vendor_category_id'] as String?,
        categoryName: m['category_name'] as String? ?? '—',
        serviceCount: (m['service_count'] as num?)?.toInt() ?? 0,
        serviceNames: List<String>.from(m['service_names'] as List? ?? []),
        submittedAt: DateTime.parse(m['submitted_at'] as String),
        status: m['status'] as String? ?? 'pending',
        requestType: m['request_type'] as String? ?? 'new_service',
      );
}

final vendorServiceRequestsRepositoryProvider =
    Provider<VendorServiceRequestsRepository>((ref) {
  return VendorServiceRequestsRepository(ref.watch(supabaseClientProvider));
});

class VendorServiceRequestsNotifier
    extends StateNotifier<AsyncValue<List<VendorServiceRequest>>> {
  VendorServiceRequestsNotifier(this._repo, this._supabase)
      : super(const AsyncValue.loading()) {
    _load();
    _subscribeRealtime();
  }

  final VendorServiceRequestsRepository _repo;
  final SupabaseClient _supabase;
  RealtimeChannel? _channel;
  Timer? _realtimeDebounce;
  bool _isLoading = false;
  bool _reloadQueued = false;

  void _subscribeRealtime() {
    _channel = _supabase
        .channel('admin-vendor-service-requests')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'vendor_service_requests',
          callback: (_) => _scheduleRealtimeLoad(),
        )
        .subscribe();
  }

  void _scheduleRealtimeLoad() {
    _realtimeDebounce?.cancel();
    _realtimeDebounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) _load(silent: true);
    });
  }

  Future<void> _load({bool silent = false}) async {
    _realtimeDebounce?.cancel();
    if (_isLoading) {
      _reloadQueued = true;
      return;
    }
    _isLoading = true;
    try {
      do {
        _reloadQueued = false;
        if (!silent && !state.hasValue) {
          state = const AsyncValue.loading();
        }
        final data = await _repo.fetchAll();
        if (!mounted) return;
        state = AsyncValue.data(data);
        silent = true;
      } while (_reloadQueued && mounted);
    } catch (e, st) {
      if (!mounted) return;
      if (!state.hasValue) {
        state = AsyncValue.error(e, st);
      }
    } finally {
      _isLoading = false;
    }
  }

  Future<void> refresh() => _load(silent: true);

  Future<void> accept(String id) async {
    await _repo.accept(id);
    await _load(silent: true);
  }

  Future<void> acceptInstaHelp(String id) async {
    await _repo.acceptInstaHelp(id);
    await _load(silent: true);
  }

  Future<void> acceptSlotConfig(String id) async {
    await _repo.acceptSlotConfig(id);
    await _load(silent: true);
  }

  Future<void> acceptConfigChange(String id) async {
    await _repo.acceptConfigChange(id);
    await _load(silent: true);
  }

  Future<void> acceptDisableRequest(String id) async {
    await _repo.acceptDisableRequest(id);
    await _load(silent: true);
  }

  Future<void> acceptCalendarOverride(String id) async {
    await _repo.acceptCalendarOverride(id);
    await _load(silent: true);
  }

  Future<void> acceptVcsAmcPlan(String id) async {
    await _repo.acceptVcsAmcPlan(id);
    await _load(silent: true);
  }

  Future<void> acceptVcsAmcPlanEdit(String id) async {
    await _repo.acceptVcsAmcPlanEdit(id);
    await _load(silent: true);
  }

  Future<void> acceptVcsAmcPlanDelete(String id) async {
    await _repo.acceptVcsAmcPlanDelete(id);
    await _load(silent: true);
  }

  Future<void> acceptAttrPriceChange(String id) async {
    await _repo.acceptAttrPriceChange(id);
    await _load(silent: true);
  }

  Future<void> rejectVcsAmcPlan(String id, {required String reason}) async {
    await _repo.rejectVcsAmcPlan(id, reason: reason);
    await _load(silent: true);
  }

  Future<void> complete(String id) async {
    await _repo.complete(id);
    await _load(silent: true);
  }

  Future<void> reject(String id, {required String reason}) async {
    await _repo.reject(id, reason: reason);
    await _load(silent: true);
  }

  Future<void> toggleActive(String id, {required bool isActive}) async {
    await _repo.toggleActive(id, isActive: isActive);
    await _load(silent: true);
  }

  @override
  void dispose() {
    _realtimeDebounce?.cancel();
    if (_channel != null) _supabase.removeChannel(_channel!);
    super.dispose();
  }
}

final vendorServiceRequestsNotifierProvider = StateNotifierProvider<
    VendorServiceRequestsNotifier,
    AsyncValue<List<VendorServiceRequest>>>((ref) {
  return VendorServiceRequestsNotifier(
    ref.watch(vendorServiceRequestsRepositoryProvider),
    ref.watch(supabaseClientProvider),
  );
});

// ── DODO Clone Groups ─────────────────────────────────────────────────────────

class DodoCloneGroupsNotifier
    extends StateNotifier<AsyncValue<List<DodoCloneGroup>>> {
  DodoCloneGroupsNotifier(this._repo, this._supabase)
      : super(const AsyncValue.loading()) {
    _load();
    _subscribeRealtime();
  }

  final VendorServiceRequestsRepository _repo;
  final SupabaseClient _supabase;
  RealtimeChannel? _channel;
  Timer? _realtimeDebounce;
  bool _isLoading = false;
  bool _reloadQueued = false;

  void _subscribeRealtime() {
    _channel = _supabase
        .channel('admin-dodo-clone-groups')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'vendor_service_requests',
          callback: (_) => _scheduleRealtimeLoad(),
        )
        .subscribe();
  }

  void _scheduleRealtimeLoad() {
    _realtimeDebounce?.cancel();
    _realtimeDebounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) _load(silent: true);
    });
  }

  Future<void> _load({bool silent = false}) async {
    _realtimeDebounce?.cancel();
    if (_isLoading) {
      _reloadQueued = true;
      return;
    }
    _isLoading = true;
    try {
      do {
        _reloadQueued = false;
        if (!silent && !state.hasValue) {
          state = const AsyncValue.loading();
        }
        final rows = await _repo.fetchDodoCloneGroups();
        final data = rows.map(DodoCloneGroup.fromMap).toList();
        if (!mounted) return;
        state = AsyncValue.data(data);
        silent = true;
      } while (_reloadQueued && mounted);
    } catch (e, st) {
      if (!mounted) return;
      if (!state.hasValue) {
        state = AsyncValue.error(e, st);
      }
    } finally {
      _isLoading = false;
    }
  }

  Future<void> refresh() => _load(silent: true);

  Future<void> approve(String vendorId, String? vendorCategoryId,
      {String? requestType}) async {
    await _repo.approveDodoCloneCategory(vendorId, vendorCategoryId,
        requestType: requestType);
    await _load(silent: true);
  }

  Future<void> reject(String vendorId, String? vendorCategoryId,
      {String reason = '', String? requestType}) async {
    await _repo.rejectDodoCloneCategory(vendorId, vendorCategoryId,
        reason: reason, requestType: requestType);
    await _load(silent: true);
  }

  @override
  void dispose() {
    _realtimeDebounce?.cancel();
    if (_channel != null) _supabase.removeChannel(_channel!);
    super.dispose();
  }
}

final dodoCloneGroupsProvider = StateNotifierProvider<DodoCloneGroupsNotifier,
    AsyncValue<List<DodoCloneGroup>>>((ref) {
  return DodoCloneGroupsNotifier(
    ref.watch(vendorServiceRequestsRepositoryProvider),
    ref.watch(supabaseClientProvider),
  );
});
