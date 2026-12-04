import 'package:supabase_flutter/supabase_flutter.dart';
import '../domain/models/permission.dart';
import '../domain/models/rbac_admin_user.dart';
import '../domain/models/role.dart';

class RbacRepository {
  final SupabaseClient _supabase;

  const RbacRepository(this._supabase);

  // ── Roles ─────────────────────────────────────────────────────────────────

  Future<List<Role>> fetchRoles() async {
    final data = await _supabase
        .from('roles')
        .select('*, role_permissions(permissions_id)')
        .order('name');
    return (data as List<dynamic>)
        .map((r) => Role.fromMap(r as Map<String, dynamic>))
        .toList();
  }

  Future<Role> createRole({
    required String name,
    String? description,
  }) async {
    final data = await _supabase
        .from('roles')
        .insert({
          'name': name,
          'description': description,
          'is_system': false,
          'is_active': true,
        })
        .select('*, role_permissions(permissions_id)')
        .single();
    return Role.fromMap(data);
  }

  Future<Role> updateRole(
    String id, {
    String? name,
    String? description,
    bool? isActive,
  }) async {
    final updates = <String, dynamic>{};
    if (name != null) updates['name'] = name;
    if (description != null) updates['description'] = description;
    if (isActive != null) updates['is_active'] = isActive;

    final data = await _supabase
        .from('roles')
        .update(updates)
        .eq('id', id)
        .select('*, role_permissions(permissions_id)')
        .single();
    return Role.fromMap(data);
  }

  Future<void> deleteRole(String id) async {
    await _supabase.from('role_permissions').delete().eq('role_id', id);
    await _supabase.from('roles').delete().eq('id', id);
  }

  Future<int> fetchRoleAdminCount(String roleId) async {
    final data = await _supabase
        .from('admin_user_roles')
        .select('admin_user_id')
        .eq('role_id', roleId);
    return (data as List).length;
  }

  // ── Role-Permission assignments ────────────────────────────────────────────

  Future<void> setRolePermissions(
    String roleId,
    List<String> permissionIds,
  ) async {
    await _supabase
        .from('role_permissions')
        .delete()
        .eq('role_id', roleId);

    if (permissionIds.isEmpty) return;

    await _supabase.from('role_permissions').insert(
          permissionIds
              .map((pid) => {'role_id': roleId, 'permissions_id': pid})
              .toList(),
        );
  }

  // ── Permissions ────────────────────────────────────────────────────────────

  Future<List<Permission>> fetchPermissions() async {
    final data = await _supabase
        .from('permissions')
        .select()
        .order('name', ascending: true);
    return (data as List<dynamic>)
        .map((p) => Permission.fromMap(p as Map<String, dynamic>))
        .toList();
  }

  // ── Admin Users ────────────────────────────────────────────────────────────

  Future<List<RbacAdminUser>> fetchAdminUsers() async {
    final data = await _supabase
        .from('admin_users')
        .select('*, admin_user_roles(role_id, roles(id, name))')
        .order('full_name');
    return (data as List<dynamic>)
        .map((u) => RbacAdminUser.fromMap(u as Map<String, dynamic>))
        .toList();
  }

  Future<RbacAdminUser> updateAdminUser(
    String id, {
    String? fullName,
    String? phone,
    bool? isActive,
    // When address is non-null, all three location fields are written.
    // Pass address: '' to clear address and coordinates.
    String? address,
    double? latitude,
    double? longitude,
  }) async {
    final updates = <String, dynamic>{};
    if (fullName != null) updates['full_name'] = fullName;
    if (phone != null) updates['phone'] = phone;
    if (isActive != null) updates['is_active'] = isActive;
    if (address != null) {
      updates['address'] = address.isEmpty ? null : address;
      updates['latitude'] = latitude;
      updates['longitude'] = longitude;
    }

    final data = await _supabase
        .from('admin_users')
        .update(updates)
        .eq('id', id)
        .select('*, admin_user_roles(role_id, roles(id, name))')
        .single();
    return RbacAdminUser.fromMap(data);
  }

  Future<void> deleteAdminUser(String id) async {
    await _supabase
        .from('admin_user_roles')
        .delete()
        .eq('admin_user_id', id);
    await _supabase.from('admin_users').delete().eq('id', id);
  }

  Future<void> setAdminUserRoles(
    String adminUserId,
    List<String> roleIds,
  ) async {
    await _supabase
        .from('admin_user_roles')
        .delete()
        .eq('admin_user_id', adminUserId);

    if (roleIds.isEmpty) return;

    await _supabase.from('admin_user_roles').insert(
          roleIds
              .map((rid) => {'admin_user_id': adminUserId, 'role_id': rid})
              .toList(),
        );
  }

  /// Creates an admin user via the edge function.
  /// Returns the temporary password generated for the new account.
  Future<String> createAdminUserViaEdge({
    required String fullName,
    required String email,
    String? phone,
    String? address,
    double? latitude,
    double? longitude,
    String? roleId,
  }) async {
    final response = await _supabase.functions.invoke(
      'create-admin-user',
      body: {
        'full_name': fullName,
        'email': email,
        if (phone != null && phone.isNotEmpty) 'phone': phone,
        if (address != null && address.isNotEmpty) 'address': address,
        if (latitude != null) 'latitude': latitude,
        if (longitude != null) 'longitude': longitude,
        if (roleId != null) 'role_id': roleId,
      },
    );

    if (response.status != 200) {
      final body = response.data;
      final msg = (body is Map ? body['error'] : null) as String? ??
          'Failed to create admin user';
      throw Exception(msg);
    }

    final body = response.data;
    final tempPassword = (body is Map ? body['temp_password'] : null) as String?;
    if (tempPassword == null || tempPassword.isEmpty) {
      throw Exception('Account created but temporary password was not returned');
    }
    return tempPassword;
  }
}
