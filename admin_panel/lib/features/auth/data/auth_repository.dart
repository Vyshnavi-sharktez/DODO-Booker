import 'package:supabase_flutter/supabase_flutter.dart';
import '../domain/models/admin_user.dart';

class InactiveAdminException implements Exception {
  const InactiveAdminException();
}

class AuthRepository {
  final SupabaseClient _supabase;

  const AuthRepository(this._supabase);

  Future<AuthResponse> signIn({
    required String email,
    required String password,
  }) async {
    return await _supabase.auth.signInWithPassword(
      email: email.trim(),
      password: password,
    );
  }

  Future<void> signOut() async {
    await _supabase.auth.signOut();
  }

  Future<void> sendPasswordResetEmail(
    String email, {
    required String redirectTo,
  }) async {
    await _supabase.auth.resetPasswordForEmail(
      email.trim(),
      redirectTo: redirectTo,
    );
  }

  Future<void> updatePassword(String newPassword) async {
    await _supabase.auth.updateUser(
      UserAttributes(password: newPassword),
    );
  }

  Future<AdminUser> fetchAdminUser(String userId) async {
    // 1. Fetch admin_users row by auth_user_id
    Map<String, dynamic>? adminRow;
    Object? adminError;
    try {
      adminRow = await _supabase
          .from('admin_users')
          .select()
          .eq('auth_user_id', userId)
          .maybeSingle();
    } catch (e) {
      adminError = e;
    }

    if (adminError != null) throw adminError;
    if (adminRow == null) {
      throw Exception('No admin_users row for auth_user_id=$userId');
    }
    if ((adminRow['is_active'] as bool? ?? false) == false) {
      throw const InactiveAdminException();
    }

    final adminId = adminRow['id'] as String;
    final isSuperAdminColumn = adminRow['is_super_admin'] as bool? ?? false;

    // 2. Update last_login_at — best-effort, skip if column absent
    try {
      await _supabase
          .from('admin_users')
          .update({'last_login_at': DateTime.now().toUtc().toIso8601String()})
          .eq('id', adminId);
    } catch (_) {}

    // 3. Super admin column fast-path
    if (isSuperAdminColumn) {
      return _buildUser(adminRow, adminId, userId,
          isSuperAdmin: true, permissions: const {}, roleNames: ['Super Admin']);
    }

    // 4. Fetch assigned roles — only active roles contribute permissions.
    List<dynamic> rolesList = [];
    try {
      rolesList = await _supabase
          .from('admin_user_roles')
          .select('role_id, roles!inner(id, name)')
          .eq('admin_user_id', adminId)
          .eq('roles.is_active', true);
    } catch (e) {
      rethrow;
    }

    final roleIds = rolesList.map((r) => r['role_id'] as String).toList();
    final roleNames = rolesList
        .map((r) {
          final role = r['roles'] as Map<String, dynamic>?;
          return role?['name'] as String? ?? '';
        })
        .where((n) => n.isNotEmpty)
        .toList();

    // Super admin fallback: check role name when column is not set
    final isSuperAdminByRole = roleNames.any((name) {
      final n = name.toLowerCase().trim();
      return n == 'super admin' || n == 'superadmin' || n == 'super_admin';
    });

    if (isSuperAdminByRole) {
      return _buildUser(adminRow, adminId, userId,
          isSuperAdmin: true,
          permissions: const {},
          roleNames: roleNames.isEmpty ? ['Super Admin'] : roleNames);
    }

    if (roleIds.isEmpty) {
      return _buildUser(adminRow, adminId, userId,
          isSuperAdmin: false, permissions: const {}, roleNames: const []);
    }

    // 5. Fetch permissions via role_permissions join
    List<dynamic> permsData = [];
    try {
      permsData = await _supabase
          .from('role_permissions')
          .select('permissions(name)')
          .inFilter('role_id', roleIds);
    } catch (e) {
      rethrow;
    }

    final permissionNames = permsData
        .map((p) {
          final perms = p['permissions'];
          if (perms == null) return null;
          return (perms as Map<String, dynamic>)['name'] as String?;
        })
        .whereType<String>()
        .toSet();

    return _buildUser(adminRow, adminId, userId,
        isSuperAdmin: false,
        permissions: permissionNames,
        roleNames: roleNames);
  }

  Future<void> updateOwnProfile({
    required String adminId,
    required String fullName,
    String? phone,
    String? address,
    double? latitude,
    double? longitude,
  }) async {
    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) {
      throw Exception('Not authenticated');
    }
    final updates = <String, dynamic>{
      'full_name': fullName.trim(),
      'phone': (phone == null || phone.trim().isEmpty) ? null : phone.trim(),
      'address':
          (address == null || address.trim().isEmpty) ? null : address.trim(),
      'latitude':
          (address == null || address.trim().isEmpty) ? null : latitude,
      'longitude':
          (address == null || address.trim().isEmpty) ? null : longitude,
    };
    await _supabase
        .from('admin_users')
        .update(updates)
        .eq('id', adminId)
        .eq('auth_user_id', userId);
  }

  AdminUser _buildUser(
    Map<String, dynamic> row,
    String adminId,
    String userId, {
    required bool isSuperAdmin,
    required Set<String> permissions,
    required List<String> roleNames,
  }) {
    return AdminUser(
      id: adminId,
      userId: userId,
      fullName: row['full_name'] as String? ?? '',
      email: row['email'] as String? ?? '',
      phone: row['phone'] as String?,
      address: row['address'] as String?,
      latitude: (row['latitude'] as num?)?.toDouble(),
      longitude: (row['longitude'] as num?)?.toDouble(),
      isSuperAdmin: isSuperAdmin,
      isActive: row['is_active'] as bool? ?? false,
      permissions: permissions,
      roleNames: roleNames,
      adminNumber: row['admin_number'] as String?,
    );
  }
}
