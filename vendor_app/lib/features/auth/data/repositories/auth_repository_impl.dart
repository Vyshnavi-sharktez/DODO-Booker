import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../domain/entities/vendor_user.dart';
import '../../domain/repositories/i_auth_repository.dart';
import '../datasources/auth_remote_datasource.dart';
import '../models/vendor_user_model.dart';

class AuthRepositoryImpl implements IAuthRepository {
  const AuthRepositoryImpl(this._datasource);
  final AuthRemoteDatasource _datasource;

  @override
  Future<void> signInWithOtp(String phone) =>
      _datasource.checkPhone(phone);

  @override
  Future<VendorUser> verifyOtp({
    required String phone,
    required String token,
  }) async {
    // 1. Verify OTP via Supabase Auth (throws on invalid/expired OTP)
    await _datasource.verifyOtp(phone: phone, otp: token);

    // 2. Resolve user — check dodo_teams first (they never get a vendor record)
    final dodoRow = await _datasource.getDodoTeamByPhone(phone);
    if (dodoRow != null) {
      debugPrint('[AUTH] verifyOtp — DODO team user FOUND id=${dodoRow['id']}');
      await _datasource.savePhone(phone);
      return VendorUserModel.fromDodoTeamRow(row: dodoRow, phone: phone);
    }

    // 3. For vendors (existing, brand-new, or previously deleted): link or create.
    //    Previously-deleted vendors get a fresh profile with an empty business name;
    //    ensure_vendor_created no longer raises P0004 for deleted phones.
    await _datasource.ensureVendorCreated(phone);

    final user = await _resolveExistingUser(phone);
    if (user == null) {
      await _datasource.clearSession();
      throw const AuthException(
        'Unable to create vendor account. Please try again.',
        code: 'vendor_error',
      );
    }

    // 4. Persist session phone only after vendor account is verified
    await _datasource.savePhone(phone);
    return user;
  }

  @override
  Future<VendorUser?> getCurrentUser() async {
    final phone = await _datasource.getSavedPhone();
    debugPrint('[AUTH] getCurrentUser — savedPhone : ${phone == null ? "NULL (no session)" : '"$phone" (len=${phone.length})'}');
    if (phone == null) return null;
    final user = await _resolveExistingUser(phone);
    if (user == null) {
      // Vendor row no longer exists in vendors table (deleted by admin):
      // revoke local session and sign out without recreating the vendor.
      debugPrint('[AUTH] getCurrentUser — no vendor/dodo_team row found; clearing session');
      await _datasource.clearSession();
      return null;
    }
    return user;
  }

  // Resolves a phone to an existing VendorUser in vendors or dodo_teams.
  // Never calls ensureVendorCreated — session restore and status checks must
  // not create a new vendor row; a missing row means the session is invalid.
  Future<VendorUser?> _resolveExistingUser(String phone) async {
    final vendorRow = await _datasource.getVendorByPhone(phone);
    if (vendorRow != null) {
      debugPrint('[AUTH] _resolveExistingUser — vendor row FOUND id=${vendorRow['id']}');
      return VendorUserModel.fromVendorRow(row: vendorRow, phone: phone);
    }
    final dodoRow = await _datasource.getDodoTeamByPhone(phone);
    if (dodoRow != null) {
      debugPrint('[AUTH] _resolveExistingUser — DODO team row FOUND id=${dodoRow['id']}');
      return VendorUserModel.fromDodoTeamRow(row: dodoRow, phone: phone);
    }
    return null;
  }

  @override
  Future<void> signOut() => _datasource.clearSession();

  @override
  Stream<VendorUser?> authStateChanges() async* {
    yield await getCurrentUser();
  }
}
