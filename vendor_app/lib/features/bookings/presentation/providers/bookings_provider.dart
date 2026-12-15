import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../../core/network/supabase_client_provider.dart';
import '../../../auth/presentation/providers/auth_controller.dart';
import '../../data/datasources/booking_images_datasource.dart';
import '../../data/datasources/bookings_remote_datasource.dart';
import '../../data/models/booking_image.dart';
import '../../data/repositories/bookings_repository_impl.dart';
import '../../domain/models/booking.dart';
import '../../domain/repositories/i_bookings_repository.dart';
import '../../domain/usecases/get_vendor_bookings_usecase.dart';
import '../../domain/usecases/get_dodo_team_bookings_usecase.dart';
import '../../domain/usecases/initiate_completion_usecase.dart';
import '../../domain/usecases/reject_booking_usecase.dart';
import '../../domain/usecases/update_booking_status_usecase.dart';
import '../../domain/usecases/verify_completion_otp_usecase.dart';

// ── DI chain ─────────────────────────────────────────────────────────────────

final bookingsDatasourceProvider = Provider<BookingsRemoteDatasource>(
  (ref) => BookingsRemoteDatasource(ref.watch(supabaseClientProvider)),
);

final bookingsRepositoryProvider = Provider<IBookingsRepository>(
  (ref) => BookingsRepositoryImpl(ref.watch(bookingsDatasourceProvider)),
);

final getVendorBookingsUseCaseProvider = Provider<GetVendorBookingsUseCase>(
  (ref) => GetVendorBookingsUseCase(ref.watch(bookingsRepositoryProvider)),
);

final getDodoTeamBookingsUseCaseProvider = Provider<GetDodoTeamBookingsUseCase>(
  (ref) => GetDodoTeamBookingsUseCase(ref.watch(bookingsRepositoryProvider)),
);

final updateBookingStatusUseCaseProvider = Provider<UpdateBookingStatusUseCase>(
  (ref) => UpdateBookingStatusUseCase(ref.watch(bookingsRepositoryProvider)),
);

final rejectBookingUseCaseProvider = Provider<RejectBookingUseCase>(
  (ref) => RejectBookingUseCase(ref.watch(bookingsRepositoryProvider)),
);

final initiateCompletionUseCaseProvider = Provider<InitiateCompletionUseCase>(
  (ref) => InitiateCompletionUseCase(ref.watch(bookingsRepositoryProvider)),
);

final verifyCompletionOtpUseCaseProvider = Provider<VerifyCompletionOtpUseCase>(
  (ref) => VerifyCompletionOtpUseCase(ref.watch(bookingsRepositoryProvider)),
);

// ── Live bookings with Realtime ───────────────────────────────────────────────
// StateNotifier that subscribes to Supabase Realtime on the bookings table so
// new InstaHelp (and all) bookings appear immediately without manual refresh.

class VendorBookingsNotifier
    extends StateNotifier<AsyncValue<List<Booking>>> {
  final IBookingsRepository _repo;
  final SupabaseClient _supabase;
  final String? _vendorId;
  final String? _dodoTeamId;
  RealtimeChannel? _channel;
  int _gen = 0;

  VendorBookingsNotifier(this._repo, this._supabase, this._vendorId, this._dodoTeamId)
      : super(const AsyncValue.loading()) {
    _load();
    _subscribe();
  }

  Future<void> _load() async {
    final gen = ++_gen;
    if (!state.hasValue) state = const AsyncValue.loading();
    final result = await AsyncValue.guard(() async {
      if (_dodoTeamId != null) {
        return _repo.getDodoTeamBookings(_dodoTeamId!);
      }
      if (_vendorId != null) {
        return _repo.getVendorBookings(_vendorId!);
      }
      return <Booking>[];
    });
    if (_gen == gen && mounted) state = result;
  }

  void _subscribe() {
    final channelName = _dodoTeamId != null
        ? 'vendor-bookings-dodo-$_dodoTeamId'
        : 'vendor-bookings-$_vendorId';
    _channel = _supabase
        .channel(channelName)
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'bookings',
          callback: (_) => _load(),
        )
        .subscribe();
  }

  Future<void> refresh() => _load();

  @override
  void dispose() {
    if (_channel != null) _supabase.removeChannel(_channel!);
    super.dispose();
  }
}

final vendorBookingsProvider =
    StateNotifierProvider.autoDispose<VendorBookingsNotifier, AsyncValue<List<Booking>>>((ref) {
  final user = ref.watch(currentVendorUserProvider);
  final supabase = ref.watch(supabaseClientProvider);
  final repo = ref.watch(bookingsRepositoryProvider);
  // dodoTeamId takes priority; vendorId used as fallback (matches original FutureProvider logic)
  final dodoTeamId = (user != null && user.isDodoTeam) ? user.dodoTeamId : null;
  final vendorId = user?.id;
  return VendorBookingsNotifier(repo, supabase, vendorId, dodoTeamId);
});

/// Fetches a single booking by ID — used for deep-link navigation from notifications.
/// Returns null if the booking no longer exists or is inaccessible.
final bookingDetailProvider =
    FutureProvider.autoDispose.family<Booking?, String>((ref, bookingId) {
  return ref.read(bookingsRepositoryProvider).getBookingById(bookingId);
});

// ── Booking images (before/after service photos) ──────────────────────────────

final bookingImagesDatasourceProvider = Provider<BookingImagesDatasource>(
  (ref) => BookingImagesDatasource(ref.watch(supabaseClientProvider)),
);

final reworkEvidenceImagesProvider =
    FutureProvider.autoDispose.family<List<String>, String>(
  (ref, bookingId) =>
      ref.read(bookingsDatasourceProvider).fetchWarrantyEvidenceImages(bookingId),
);
