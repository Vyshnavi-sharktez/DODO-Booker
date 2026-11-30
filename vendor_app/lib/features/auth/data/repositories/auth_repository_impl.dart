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

    // 3. Block deleted vendors before attempting ensure_vendor_created
    if (await _datasource.isVendorPhoneDeleted(phone)) {
      await _datasource.clearSession();
      throw const AuthException(
        'Your vendor account has been deleted. Please contact DODO support.',
        code: 'vendor_deleted',
      );
    }

    // 4. For vendors (existing or brand-new): ensure_vendor_created links or creates.
    //    Raises P0004 if the vendor was deleted by admin.
    try {
      await _datasource.ensureVendorCreated(phone);
    } on PostgrestException catch (e) {
      debugPrint('[AUTH] ensureVendorCreated blocked: ${e.code} ${e.message}');
      if (e.code == 'P0004' ||
          e.message.toLowerCase().contains('deleted')) {
        await _datasource.clearSession();
        throw const AuthException(
          'Your vendor account has been deleted. Please contact DODO support.',
          code: 'vendor_deleted',
        );
      }
      rethrow;
    } catch (e) {
      debugPrint('[AUTH] ensureVendorCreated error: $e');
      if (e.toString().toLowerCase().contains('deleted')) {
        await _datasource.clearSession();
        throw const AuthException(
          'Your vendor account has been deleted. Please contact DODO support.',
          code: 'vendor_deleted',
        );
      }
      rethrow;
    }

    final user = await _resolveExistingUser(phone);
    if (user == null) {
      await _datasource.clearSession();
      throw const AuthException(
        'Your vendor account is no longer available. Please contact DODO support.',
        code: 'vendor_deleted',
      );
    }

    // 5. Persist session phone only after vendor account is verified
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
  // Never calls ensureVendorCreated — deleted vendors must not be recreated
  // during session restore or status checks.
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
