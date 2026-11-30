class AdminUser {
  final String id;
  final String userId;
  final String fullName;
  final String email;
  final String? phone;
  final String? address;
  final double? latitude;
  final double? longitude;
  final bool isSuperAdmin;
  final bool isActive;
  final Set<String> permissions;
  final List<String> roleNames;
  final String? adminNumber;

  const AdminUser({
    required this.id,
    required this.userId,
    required this.fullName,
    required this.email,
    this.phone,
    this.address,
    this.latitude,
    this.longitude,
    required this.isSuperAdmin,
    required this.isActive,
    required this.permissions,
    required this.roleNames,
    this.adminNumber,
  });

  // Backward-compat map: old coarse permission keys → granular CRUD keys they imply.
  // Roles that still carry coarse permissions (e.g. booking.view) continue to pass
  // hasPermission checks for the equivalent CRUD keys without requiring a role edit.
  static const Map<String, List<String>> legacyImplied = {
    'booking.view': [
      'booking.create', 'booking.read', 'booking.update', 'booking.delete',
    ],
    'customer.view': [
      'customer.create', 'customer.read', 'customer.update', 'customer.delete',
    ],
    'vendor.view': [
      'vendor.create', 'vendor.read', 'vendor.update', 'vendor.delete',
    ],
    'category.view': [
      'catalog.create', 'catalog.read', 'catalog.update', 'catalog.delete',
    ],
    'service.view': [
      'catalog.create', 'catalog.read', 'catalog.update', 'catalog.delete',
    ],
    'coupon.view': [
      'coupon.create', 'coupon.read', 'coupon.update', 'coupon.delete',
    ],
    'dodo_team.view': [
      'dodo_team.create', 'dodo_team.read', 'dodo_team.update', 'dodo_team.delete',
    ],
    'settings.manage': [
      'settings.read', 'settings.update',
      'scheduling.create', 'scheduling.read', 'scheduling.update', 'scheduling.delete',
      'notification.create', 'notification.read',
      'support.read', 'support.update',
    ],
    'rbac.manage': [
      'rbac.create', 'rbac.read', 'rbac.update', 'rbac.delete',
    ],
    'refund.view': ['refund.read'],
  };

  // Reverse map: granular read/update permissions satisfy checks for legacy
  // coarse view/manage keys (e.g. holding 'customer.read' satisfies 'customer.view').
  static const Map<String, List<String>> granularImpliesLegacy = {
    'booking.read': ['booking.view'],
    'customer.read': ['customer.view'],
    'vendor.read': ['vendor.view'],
    'catalog.read': ['category.view', 'service.view'],
    'coupon.read': ['coupon.view'],
    'dodo_team.read': ['dodo_team.view'],
    'settings.read': ['settings.manage'],
    'settings.update': ['settings.manage'],
    'rbac.read': ['rbac.manage'],
    'refund.read': ['refund.view'],
  };

  // Super admins bypass all permission checks.
  // Also checks bidirectional compatibility between coarse and granular keys.
  bool hasPermission(String permission) {
    if (isSuperAdmin) return true;
    if (permissions.contains(permission)) return true;
    for (final held in permissions) {
      final implied = legacyImplied[held];
      if (implied != null && implied.contains(permission)) return true;
      final reverseImplied = granularImpliesLegacy[held];
      if (reverseImplied != null && reverseImplied.contains(permission)) {
        return true;
      }
    }
    return false;
  }

  bool hasAnyPermission(List<String> perms) {
    if (isSuperAdmin) return true;
    return perms.any(hasPermission);
  }

  /// Checks whether this admin holds any permission belonging to [modulePrefix]
  /// (e.g. 'customer', 'vendor', 'refund', 'support', 'booking', 'catalog',
  /// 'scheduling', 'coupon', 'dodo_team', 'rbac', 'settings', 'notification',
  /// 'finance', or any future custom module prefix).
  bool hasModuleAccess(String modulePrefix) {
    if (isSuperAdmin) return true;
    final prefix = modulePrefix.trim().toLowerCase();
    if (prefix.isEmpty) return false;

    for (final raw in permissions) {
      final held = raw.trim().toLowerCase();
      if (held == prefix || held.startsWith('$prefix.')) return true;

      final implied = legacyImplied[held];
      if (implied != null &&
          implied.any((p) => p == prefix || p.startsWith('$prefix.'))) {
        return true;
      }

      final reverseImplied = granularImpliesLegacy[held];
      if (reverseImplied != null &&
          reverseImplied.any((p) => p == prefix || p.startsWith('$prefix.'))) {
        return true;
      }
    }
    return false;
  }

  /// Determines which RBAC module prefixes authorize viewing an admin
  /// notification with [notificationType] and [entityType].
  /// Mirrors PostgreSQL `public.fn_admin_notification_required_modules`.
  static List<String> requiredModulesForNotification({
    String? notificationType,
    String? entityType,
  }) {
    final nt = (notificationType ?? '').trim().toLowerCase();
    final et = (entityType ?? '').trim().toLowerCase();

    // 1. Customer operations
    if (const {
          'customer',
          'customers',
          'abandoned_cart',
          'customer_address',
          'customer_loyalty',
        }.contains(et) ||
        const {
          'new_customer',
          'customer_registered',
          'customer_created',
          'customer_updated',
          'customer_deleted',
          'abandoned_cart',
        }.contains(nt) ||
        (nt.startsWith('customer_') && nt != 'customer_question')) {
      return const ['customer'];
    }

    // 2. Support operations
    if (const {
          'support_conversation',
          'support_message',
          'support_ticket',
          'support',
        }.contains(et) ||
        const {
          'new_support_message',
          'support_reminder',
          'support_reply',
        }.contains(nt) ||
        nt.startsWith('support')) {
      return const ['support'];
    }

    // 3. Finance: Refund operations
    if (const {'refund_request', 'refund', 'refunds'}.contains(et) ||
        nt.startsWith('refund')) {
      return const ['refund', 'finance'];
    }

    // 4. Finance: Payouts, settlements, wallet, payments, subscriptions, penalties
    if (const {
          'vendor_settlement',
          'settlement',
          'payout',
          'vendor_payout',
          'wallet_transaction',
          'vendor_wallet',
          'payment',
          'vendor_subscription',
          'subscription',
          'finance',
        }.contains(et) ||
        const {
          'subscription_purchased',
          'subscription_activated',
          'subscription_expired',
          'subscription_payment_paid',
          'subscription_payment_failed',
          'wallet_topup',
          'wallet_alert',
          'wallet_penalty',
          'vendor_settlement',
          'payout_processed',
          'manual_penalty',
          'automatic_penalty',
        }.contains(nt) ||
        nt.startsWith('finance') ||
        nt.startsWith('payout') ||
        nt.startsWith('settlement')) {
      return const ['vendor', 'finance', 'refund'];
    }

    // 5. Vendor operations
    if (const {
          'vendor',
          'vendors',
          'vendor_document',
          'vendor_service_request',
          'vendor_catalog_node',
          'custom_service_question',
          'vendor_global_scheduling',
          'vendor_tier',
          'vendor_serving_area',
          'vendor_instahelp',
        }.contains(et) ||
        const {
          'vendor_service_request',
          'vendor_tree_service_request',
          'vcs_deletion',
          'vendor_document_submitted',
          'vendor_document',
          'vendor_scheduling_pending',
          'vendor_scheduling_approved',
          'vendor_scheduling_rejected',
          'vendor_global_scheduling',
          'vendor_onboarding',
          'vendor_registered',
          'preferred_vendor_status',
        }.contains(nt) ||
        (nt.startsWith('vendor_') &&
            !const {
              'vendor_accepted',
              'vendor_rejected',
              'vendor_assigned',
            }.contains(nt))) {
      return const ['vendor'];
    }

    // 6. Booking, Warranty, AMC, Dispatch, Call Sessions, Reviews
    if (const {
          'booking',
          'bookings',
          'service_warranty',
          'warranty_claim',
          'amc_scheduling_request',
          'amc_resume_request',
          'amc_pause_request',
          'amc_contract',
          'call_session',
          'dispatch',
        }.contains(et) ||
        const {
          'new_booking',
          'booking_created',
          'booking_cancelled',
          'booking_completed',
          'booking_rejected',
          'booking_rescheduled',
          'new_review',
          'vendor_accepted',
          'vendor_rejected',
          'vendor_assigned',
          'dispatch_timeout',
          'dispatch_failed',
          'dispatch_alert',
          'dispatch_exhausted',
          'amc_scheduling_request',
          'amc_cancel_request',
          'amc_resume_request',
          'amc_pause_requested',
          'amc_contract_created',
          'warranty_claim',
        }.contains(nt) ||
        nt.startsWith('booking') ||
        nt.startsWith('dispatch') ||
        nt.startsWith('warranty')) {
      return const ['booking'];
    }

    // 7. Catalog & Customer FAQ Questions
    if (const {
          'customer_question',
          'catalog_node',
          'catalog',
          'category',
          'service',
          'amc_plan',
        }.contains(et) ||
        const {
          'customer_question',
          'question_answered',
          'catalog_update',
        }.contains(nt) ||
        nt.startsWith('catalog')) {
      return const ['catalog'];
    }

    // 8. Global Scheduling
    if (const {
          'global_scheduling',
          'availability_block',
          'scheduling',
        }.contains(et) ||
        nt.startsWith('scheduling')) {
      return const ['scheduling'];
    }

    // 9. Coupons
    if (const {'coupon', 'coupons'}.contains(et) || nt.startsWith('coupon')) {
      return const ['coupon'];
    }

    // 10. DODO Teams
    if (const {'dodo_team', 'dodo_teams'}.contains(et) ||
        nt.startsWith('dodo_team')) {
      return const ['dodo_team'];
    }

    // 11. RBAC
    if (const {
          'rbac',
          'role',
          'roles',
          'admin_user',
          'admin_users',
          'permission',
        }.contains(et) ||
        nt.startsWith('rbac')) {
      return const ['rbac'];
    }

    // 12. Settings
    if (const {'setting', 'settings'}.contains(et) ||
        nt.startsWith('setting')) {
      return const ['settings'];
    }

    // 13. Broadcast / Notification module
    if (const {'notification', 'broadcast_notification'}.contains(et) ||
        nt.startsWith('broadcast')) {
      return const ['notification'];
    }

    // 14. Dynamic fallback for future custom modules
    if (et.isNotEmpty) {
      final firstToken = et.split('_').first;
      return [et, firstToken];
    }
    if (nt.isNotEmpty) {
      final firstToken = nt.split('_').first;
      return [nt, firstToken];
    }

    return const [];
  }

  /// Evaluates whether this admin is authorized to view an admin notification.
  /// Super Admin sees all notifications; other roles see only notifications
  /// matching their assigned module permissions.
  bool canViewNotification({
    required String userType,
    String? targetUserId,
    String? notificationType,
    String? entityType,
  }) {
    if (userType != 'admin') return false;
    if (!isActive) return false;
    if (isSuperAdmin) return true;

    final trimmedTarget = (targetUserId ?? '').trim();
    if (trimmedTarget.isNotEmpty &&
        trimmedTarget != id &&
        trimmedTarget != userId) {
      return false;
    }

    final modules = requiredModulesForNotification(
      notificationType: notificationType,
      entityType: entityType,
    );
    if (modules.isEmpty) return false;

    return modules.any(hasModuleAccess);
  }

  String get displayName => fullName.isNotEmpty ? fullName : email;

  String get primaryRole {
    if (isSuperAdmin) return 'Super Admin';
    return roleNames.isNotEmpty ? roleNames.first : 'Admin';
  }

  AdminUser copyWith({
    String? id,
    String? userId,
    String? fullName,
    String? email,
    String? phone,
    String? address,
    double? latitude,
    double? longitude,
    bool? isSuperAdmin,
    bool? isActive,
    Set<String>? permissions,
    List<String>? roleNames,
    String? adminNumber,
  }) {
    return AdminUser(
      id: id ?? this.id,
      userId: userId ?? this.userId,
      fullName: fullName ?? this.fullName,
      email: email ?? this.email,
      phone: phone ?? this.phone,
      address: address ?? this.address,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      isSuperAdmin: isSuperAdmin ?? this.isSuperAdmin,
      isActive: isActive ?? this.isActive,
      permissions: permissions ?? this.permissions,
      roleNames: roleNames ?? this.roleNames,
      adminNumber: adminNumber ?? this.adminNumber,
    );
  }
}
