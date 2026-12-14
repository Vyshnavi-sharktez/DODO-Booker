import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/rbac/permission_guard.dart';
import '../../../../features/auth/application/providers/auth_provider.dart';
import '../../../../features/app_branding/application/providers/app_branding_providers.dart';
import '../../../../features/vendor_global_scheduling/presentation/providers/vendor_scheduling_providers.dart';

// ── Data models ──────────────────────────────────────────────────────────────

class _NavItem {
  const _NavItem({
    required this.label,
    required this.icon,
    required this.route,
    this.requiredPermission,
  });
  final String label;
  final IconData icon;
  final String route;
  final String? requiredPermission;
}

class _NavGroup {
  const _NavGroup({
    required this.label,
    required this.icon,
    required this.children,
  });
  final String label;
  final IconData icon;
  final List<_NavItem> children;
}

class _FlatNavItem {
  const _FlatNavItem({required this.item, this.groupLabel});
  final _NavItem item;
  final String? groupLabel;
}

// ── Standalone direct items ───────────────────────────────────────────────────

const _kDashboard = _NavItem(
  label: 'Dashboard',
  icon: Icons.dashboard_rounded,
  route: '/dashboard',
);

const _kNotifications = _NavItem(
  label: 'Notifications',
  icon: Icons.campaign_rounded,
  route: '/dashboard/notifications',
  requiredPermission: 'notification.read',
);

const _kSettings = _NavItem(
  label: 'Settings',
  icon: Icons.settings_rounded,
  route: '/dashboard/settings',
);

// ── Grouped navigation structure ─────────────────────────────────────────────

const _kNavGroups = <_NavGroup>[
  _NavGroup(
    label: 'Admin Management',
    icon: Icons.admin_panel_settings_rounded,
    children: [
      _NavItem(
        label: 'RBAC',
        icon: Icons.admin_panel_settings_rounded,
        route: '/dashboard/rbac',
        requiredPermission: 'rbac.read',
      ),
      _NavItem(
        label: 'SEO',
        icon: Icons.travel_explore_rounded,
        route: '/dashboard/seo',
        requiredPermission: 'settings.read',
      ),
    ],
  ),
  _NavGroup(
    label: 'Catalog',
    icon: Icons.layers_rounded,
    children: [
      _NavItem(
        label: 'Catalog',
        icon: Icons.layers_rounded,
        route: '/dashboard/catalog',
        requiredPermission: 'catalog.read',
      ),
      _NavItem(
        label: 'Service Areas',
        icon: Icons.map_rounded,
        route: '/dashboard/service-availability-areas',
        requiredPermission: 'settings.read',
      ),
      _NavItem(
        label: 'Add-ons',
        icon: Icons.extension_rounded,
        route: '/dashboard/addons',
        requiredPermission: 'catalog.read',
      ),
      _NavItem(
        label: 'AMC Plans',
        icon: Icons.auto_mode_rounded,
        route: '/dashboard/amc-plans',
        requiredPermission: 'catalog.read',
      ),
    ],
  ),
  _NavGroup(
    label: 'Bookings',
    icon: Icons.book_online_rounded,
    children: [
      _NavItem(
        label: 'Bookings',
        icon: Icons.book_online_rounded,
        route: '/dashboard/bookings',
        requiredPermission: 'booking.read',
      ),
      _NavItem(
        label: 'InstaHelp Orders',
        icon: Icons.flash_on_rounded,
        route: '/dashboard/instahelp-orders',
        requiredPermission: 'booking.read',
      ),
      _NavItem(
        label: 'AMC Requests',
        icon: Icons.schedule_send_rounded,
        route: '/dashboard/amc-scheduling-requests',
        requiredPermission: 'booking.read',
      ),
      _NavItem(
        label: 'Refund Requests',
        icon: Icons.assignment_return_rounded,
        route: '/dashboard/refunds',
        requiredPermission: 'refund.view',
      ),
      _NavItem(
        label: 'Warranty Claims',
        icon: Icons.shield_rounded,
        route: '/dashboard/warranty-claims',
        requiredPermission: 'booking.read',
      ),
      _NavItem(
        label: 'Restore Bin',
        icon: Icons.restore_from_trash_rounded,
        route: '/dashboard/restore-bin',
        requiredPermission: 'booking.delete',
      ),
    ],
  ),
  _NavGroup(
    label: 'Vendors',
    icon: Icons.store_rounded,
    children: [
      _NavItem(
        label: 'All Vendors',
        icon: Icons.store_rounded,
        route: '/dashboard/vendors',
        requiredPermission: 'vendor.read',
      ),
      _NavItem(
        label: 'DODO Teams',
        icon: Icons.groups_rounded,
        route: '/dashboard/dodo-teams',
        requiredPermission: 'dodo_team.read',
      ),
      _NavItem(
        label: 'Service Areas',
        icon: Icons.location_on_rounded,
        route: '/dashboard/service-areas',
        requiredPermission: 'vendor.read',
      ),
      _NavItem(
        label: 'Vendor Payouts',
        icon: Icons.account_balance_wallet_rounded,
        route: '/dashboard/vendor-settlement',
        requiredPermission: 'vendor.read',
      ),
      _NavItem(
        label: 'Service Requests',
        icon: Icons.post_add_rounded,
        route: '/dashboard/vendor-service-requests',
        requiredPermission: 'vendor.read',
      ),
      _NavItem(
        label: 'Vendor InstaHelp',
        icon: Icons.flash_on_rounded,
        route: '/dashboard/vendor-instahelp',
        requiredPermission: 'vendor.read',
      ),
      _NavItem(
        label: 'Vendor Scheduling',
        icon: Icons.schedule_rounded,
        route: '/dashboard/vendor-global-scheduling',
        requiredPermission: 'vendor.read',
      ),
      _NavItem(
        label: 'Subscriptions',
        icon: Icons.workspace_premium_rounded,
        route: '/dashboard/vendor-subscriptions',
        requiredPermission: 'vendor.read',
      ),
      _NavItem(
        label: 'Vendor Tiers',
        icon: Icons.layers_rounded,
        route: '/dashboard/vendor-tiers',
        requiredPermission: 'vendor.read',
      ),
      _NavItem(
        label: 'Vendor Root Categories',
        icon: Icons.category_rounded,
        route: '/dashboard/vendor-root-categories',
        requiredPermission: 'vendor.read',
      ),
    ],
  ),
  _NavGroup(
    label: 'Customers',
    icon: Icons.people_rounded,
    children: [
      _NavItem(
        label: 'Customers',
        icon: Icons.people_rounded,
        route: '/dashboard/customers',
        requiredPermission: 'customer.read',
      ),
      _NavItem(
        label: 'Abandoned Carts',
        icon: Icons.shopping_cart_outlined,
        route: '/dashboard/abandoned-carts',
        requiredPermission: 'customer.read',
      ),
    ],
  ),
  _NavGroup(
    label: 'Loyalty & Coupons',
    icon: Icons.stars_rounded,
    children: [
      _NavItem(
        label: 'Loyalty',
        icon: Icons.stars_rounded,
        route: '/dashboard/loyalty',
        requiredPermission: 'settings.read',
      ),
      _NavItem(
        label: 'Coupons',
        icon: Icons.local_offer_rounded,
        route: '/dashboard/coupons',
        requiredPermission: 'coupon.read',
      ),
    ],
  ),
  _NavGroup(
    label: 'Scheduling',
    icon: Icons.schedule_rounded,
    children: [
      _NavItem(
        label: 'Global Schedule',
        icon: Icons.schedule_rounded,
        route: '/dashboard/global-scheduling',
        requiredPermission: 'scheduling.read',
      ),
      _NavItem(
        label: 'Availability Blocks',
        icon: Icons.event_busy_rounded,
        route: '/dashboard/availability-blocks',
        requiredPermission: 'scheduling.read',
      ),
    ],
  ),
  _NavGroup(
    label: 'Analytics',
    icon: Icons.insights_rounded,
    children: [
      _NavItem(
        label: 'Dispatch Analytics',
        icon: Icons.insights_rounded,
        route: '/dashboard/dispatch-analytics',
        requiredPermission: 'booking.read',
      ),
      _NavItem(
        label: 'GPS Audit',
        icon: Icons.my_location_rounded,
        route: '/dashboard/gps-audit',
        requiredPermission: 'booking.read',
      ),
      _NavItem(
        label: 'GPS Analytics',
        icon: Icons.analytics_rounded,
        route: '/dashboard/gps-analytics',
        requiredPermission: 'booking.read',
      ),
      _NavItem(
        label: 'Warranty Analytics',
        icon: Icons.analytics_rounded,
        route: '/dashboard/warranty-analytics',
        requiredPermission: 'booking.read',
      ),
    ],
  ),
  _NavGroup(
    label: 'Configuration',
    icon: Icons.settings_rounded,
    children: [
      _NavItem(
        label: 'Tax Settings',
        icon: Icons.receipt_long_rounded,
        route: '/dashboard/tax-settings',
        requiredPermission: 'settings.read',
      ),
      _NavItem(
        label: 'Platform Commission',
        icon: Icons.percent_rounded,
        route: '/dashboard/commission',
        requiredPermission: 'settings.read',
      ),
      _NavItem(
        label: 'Surge Fee',
        icon: Icons.bolt_rounded,
        route: '/dashboard/surge-fees',
        requiredPermission: 'settings.read',
      ),
      _NavItem(
        label: 'Invoice Config',
        icon: Icons.receipt_long_rounded,
        route: '/dashboard/invoice-config',
        requiredPermission: 'settings.read',
      ),
      _NavItem(
        label: 'Online Payments',
        icon: Icons.payment_rounded,
        route: '/dashboard/payment-config',
        requiredPermission: 'settings.read',
      ),
      _NavItem(
        label: 'UPI QR',
        icon: Icons.qr_code_rounded,
        route: '/dashboard/upi-config',
        requiredPermission: 'settings.read',
      ),
      _NavItem(
        label: 'WhatsApp Link',
        icon: Icons.chat_rounded,
        route: '/dashboard/whatsapp-config',
        requiredPermission: 'settings.read',
      ),
      _NavItem(
        label: 'Support Bot',
        icon: Icons.smart_toy_rounded,
        route: '/dashboard/bot-config',
        requiredPermission: 'settings.read',
      ),
      _NavItem(
        label: 'Push Notifications',
        icon: Icons.notifications_active_rounded,
        route: '/dashboard/push-config',
        requiredPermission: 'settings.read',
      ),
      _NavItem(
        label: 'SMS / OTP',
        icon: Icons.sms_rounded,
        route: '/dashboard/sms-config',
        requiredPermission: 'settings.read',
      ),
      _NavItem(
        label: 'Landing Page',
        icon: Icons.web_rounded,
        route: '/dashboard/landing-page',
        requiredPermission: 'settings.read',
      ),
      _NavItem(
        label: 'App Branding',
        icon: Icons.palette_rounded,
        route: '/dashboard/app-branding',
        requiredPermission: 'settings.read',
      ),
      _NavItem(
        label: 'Call Provider',
        icon: Icons.phone_in_talk_rounded,
        route: '/dashboard/call-config',
        requiredPermission: 'call.config',
      ),
      _NavItem(
        label: 'SMS Campaigns',
        icon: Icons.sms_rounded,
        route: '/dashboard/campaigns',
        requiredPermission: 'campaign.read',
      ),
      _NavItem(
        label: 'Cancellation Policy',
        icon: Icons.money_off_rounded,
        route: '/dashboard/cancellation-policy',
        requiredPermission: 'settings.read',
      ),
      _NavItem(
        label: 'Settings',
        icon: Icons.settings_rounded,
        route: '/dashboard/settings',
      ),
    ],
  ),
  _NavGroup(
    label: 'Support',
    icon: Icons.support_agent_rounded,
    children: [
      _NavItem(
        label: 'Support Chat',
        icon: Icons.support_agent_rounded,
        route: '/dashboard/support',
        requiredPermission: 'support.read',
      ),
      _NavItem(
        label: 'Call Sessions',
        icon: Icons.phone_in_talk_rounded,
        route: '/dashboard/call-sessions',
        requiredPermission: 'booking.read',
      ),
    ],
  ),
];

// ── Flat searchable item list (built once at startup) ─────────────────────────
// Excludes the standalone _kSettings to avoid duplicating the identical entry
// that already lives inside the Configuration group.

final _kSearchableItems = <_FlatNavItem>[
  _FlatNavItem(item: _kDashboard),
  _FlatNavItem(item: _kNotifications),
  for (final group in _kNavGroups)
    for (final item in group.children) _FlatNavItem(item: item, groupLabel: group.label),
];

// ── SidebarNav ────────────────────────────────────────────────────────────────

class SidebarNav extends ConsumerStatefulWidget {
  const SidebarNav({super.key});

  @override
  ConsumerState<SidebarNav> createState() => _SidebarNavState();
}

class _SidebarNavState extends ConsumerState<SidebarNav> {
  String? _expandedGroup;
  final Set<String> _userClosedGroups = {};
  String _searchQuery = '';

  bool _isActive(String location, String route) {
    if (route == '/dashboard') return location == '/dashboard';
    return location.startsWith(route);
  }

  int? _badgeFor(String route) {
    if (route == '/dashboard/vendor-global-scheduling') {
      return ref.watch(pendingVendorSchedulingCountProvider).valueOrNull;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final location = GoRouterState.of(context).matchedLocation;
    final adminUser = ref.watch(currentAdminUserProvider);

    // Which groups contain the active route.
    final activeGroupLabels = <String>{};
    for (final group in _kNavGroups) {
      if (group.children.any((item) => _isActive(location, item.route))) {
        activeGroupLabels.add(group.label);
      }
    }

    // Accordion: at most ONE group is ever open.
    // If the user manually expanded a group, only that group shows.
    // Otherwise the active route's group auto-expands (unless manually closed).
    final effectiveExpanded = _expandedGroup != null
        ? {_expandedGroup!}
        : activeGroupLabels.difference(_userClosedGroups);

    final isSearching = _searchQuery.trim().isNotEmpty;

    return Container(
      color: AppColors.sidebarBg,
      child: Column(
        children: [
          _SidebarBrand(),
          _SidebarSearchBar(
            query: _searchQuery,
            onChanged: (v) => setState(() => _searchQuery = v),
          ),
          if (isSearching)
            Expanded(
              child: _SidebarSearchResults(
                query: _searchQuery.trim(),
                onNavigate: () => setState(() => _searchQuery = ''),
              ),
            )
          else
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(vertical: 8),
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(20, 16, 20, 8),
                    child: Text(
                      'MAIN MENU',
                      style: TextStyle(
                        color: Color(0xFF4A6FA5),
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.2,
                      ),
                    ),
                  ),
                  _NavTile(
                    item: _kDashboard,
                    isActive: location == '/dashboard',
                  ),
                  if (ref.watch(hasPermissionProvider('notification.read')))
                    _NavTile(
                      item: _kNotifications,
                      isActive: _isActive(location, '/dashboard/notifications'),
                    ),
                  for (final group in _kNavGroups)
                    _buildGroup(group, location, effectiveExpanded, activeGroupLabels),
                  if (!ref.watch(hasPermissionProvider('settings.read')))
                    _NavTile(
                      item: _kSettings,
                      isActive: _isActive(location, '/dashboard/settings'),
                    ),
                ],
              ),
            ),
          _SidebarFooter(
            displayName: adminUser?.displayName ?? 'Admin',
            role: adminUser?.primaryRole ?? '',
            onLogout: () async {
              await ref.read(authNotifierProvider.notifier).logout();
            },
          ),
        ],
      ),
    );
  }

  Widget _buildGroup(
    _NavGroup group,
    String location,
    Set<String> effectiveExpanded,
    Set<String> activeGroupLabels,
  ) {
    final visibleChildren = group.children.where((item) {
      if (item.requiredPermission == null) return true;
      return ref.watch(hasPermissionProvider(item.requiredPermission!));
    }).toList();

    if (visibleChildren.isEmpty) return const SizedBox.shrink();

    final isExpanded = effectiveExpanded.contains(group.label);
    final isGroupActive = activeGroupLabels.contains(group.label);

    return _NavGroupTile(
      label: group.label,
      icon: group.icon,
      isExpanded: isExpanded,
      isActive: isGroupActive,
      onToggle: () {
        setState(() {
          if (isExpanded) {
            if (_expandedGroup == group.label) _expandedGroup = null;
            _userClosedGroups.add(group.label);
          } else {
            _expandedGroup = group.label;
            _userClosedGroups.remove(group.label);
            // Close any auto-expanded active groups (accordion: only one open at a time).
            _userClosedGroups.addAll(activeGroupLabels);
          }
        });
      },
      children: [
        for (final item in visibleChildren)
          _NavTile(
            item: item,
            isActive: _isActive(location, item.route),
            isChild: true,
            badgeCount: _badgeFor(item.route),
          ),
      ],
    );
  }
}

// ── _NavGroupTile ─────────────────────────────────────────────────────────────

class _NavGroupTile extends StatefulWidget {
  const _NavGroupTile({
    required this.label,
    required this.icon,
    required this.isExpanded,
    required this.isActive,
    required this.onToggle,
    required this.children,
  });

  final String label;
  final IconData icon;
  final bool isExpanded;
  final bool isActive;
  final VoidCallback onToggle;
  final List<Widget> children;

  @override
  State<_NavGroupTile> createState() => _NavGroupTileState();
}

class _NavGroupTileState extends State<_NavGroupTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: widget.onToggle,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: widget.isActive
                    ? AppColors.accent.withValues(alpha: 0.18)
                    : _hovered
                        ? Colors.white.withValues(alpha: 0.06)
                        : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
                border: widget.isActive
                    ? Border.all(color: AppColors.accent.withValues(alpha: 0.4))
                    : Border.all(color: Colors.transparent),
              ),
              child: Row(
                children: [
                  Icon(
                    widget.icon,
                    size: 18,
                    color: widget.isActive
                        ? AppColors.sidebarActiveText
                        : AppColors.sidebarText,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      widget.label,
                      style: TextStyle(
                        color: widget.isActive
                            ? AppColors.sidebarActiveText
                            : AppColors.sidebarText,
                        fontSize: 13.5,
                        fontWeight: widget.isActive
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                  ),
                  AnimatedRotation(
                    turns: widget.isExpanded ? 0.25 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: Icon(
                      Icons.chevron_right_rounded,
                      size: 16,
                      color: widget.isActive
                          ? AppColors.sidebarActiveText
                          : AppColors.sidebarText,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeInOut,
          child: widget.isExpanded
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: widget.children,
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}

// ── _NavTile ──────────────────────────────────────────────────────────────────

class _NavTile extends StatefulWidget {
  const _NavTile({
    required this.item,
    required this.isActive,
    this.isChild = false,
    this.badgeCount,
  });
  final _NavItem item;
  final bool isActive;
  final bool isChild;
  final int? badgeCount;

  @override
  State<_NavTile> createState() => _NavTileState();
}

class _NavTileState extends State<_NavTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final active = widget.isActive;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () => context.go(widget.item.route),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          margin: EdgeInsets.only(
            left: widget.isChild ? 26 : 12,
            right: 12,
            top: 1,
            bottom: 1,
          ),
          padding: EdgeInsets.symmetric(
            horizontal: 12,
            vertical: widget.isChild ? 8 : 10,
          ),
          decoration: BoxDecoration(
            color: active
                ? AppColors.accent.withValues(alpha: 0.18)
                : _hovered
                    ? Colors.white.withValues(alpha: 0.06)
                    : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            border: active
                ? Border.all(color: AppColors.accent.withValues(alpha: 0.4))
                : Border.all(color: Colors.transparent),
          ),
          child: Row(
            children: [
              if (widget.isChild) ...[
                Container(
                  width: 2,
                  height: 14,
                  decoration: BoxDecoration(
                    color: active
                        ? AppColors.accent
                        : AppColors.sidebarText.withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(1),
                  ),
                ),
                const SizedBox(width: 10),
              ] else ...[
                Icon(
                  widget.item.icon,
                  size: 18,
                  color: active
                      ? AppColors.sidebarActiveText
                      : AppColors.sidebarText,
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Text(
                  widget.item.label,
                  style: TextStyle(
                    color: active
                        ? AppColors.sidebarActiveText
                        : AppColors.sidebarText,
                    fontSize: widget.isChild ? 13 : 13.5,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
              if (widget.badgeCount != null && widget.badgeCount! > 0) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE65100),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '${widget.badgeCount}',
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
              if (active)
                Container(
                  width: 6,
                  height: 6,
                  decoration: const BoxDecoration(
                    color: AppColors.accent,
                    shape: BoxShape.circle,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── _SidebarBrand ─────────────────────────────────────────────────────────────

class _SidebarBrand extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Loads the admin-panel icon URL from Supabase at runtime.
    // Falls back to the local asset while loading or on error.
    final iconUrl =
        ref.watch(adminPanelBrandingIconProvider).valueOrNull;

    return Container(
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: const BoxDecoration(
        border: Border(
          bottom: BorderSide(color: Color(0xFF2D5282), width: 1),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(8),
            ),
            padding: const EdgeInsets.all(3),
            child: iconUrl != null && iconUrl.isNotEmpty
                ? Image.network(
                    iconUrl,
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) => Image.asset(
                      'assets/images/logo.png',
                      fit: BoxFit.contain,
                    ),
                  )
                : Image.asset(
                    'assets/images/logo.png',
                    fit: BoxFit.contain,
                  ),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'DODO BOOKER',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.5,
                  ),
                ),
                Text(
                  'Admin Panel',
                  style: TextStyle(
                    color: Color(0xFF6B8EB5),
                    fontSize: 11,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── _SidebarFooter ────────────────────────────────────────────────────────────

class _SidebarFooter extends StatelessWidget {
  const _SidebarFooter({
    required this.displayName,
    required this.role,
    required this.onLogout,
  });

  final String displayName;
  final String role;
  final VoidCallback onLogout;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: const BoxDecoration(
        border: Border(
          top: BorderSide(color: Color(0xFF2D5282), width: 1),
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: AppColors.accent.withValues(alpha: 0.2),
                child: Text(
                  displayName.isNotEmpty ? displayName[0].toUpperCase() : 'A',
                  style: const TextStyle(
                    color: AppColors.accent,
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (role.isNotEmpty)
                      Text(
                        role,
                        style: const TextStyle(
                          color: Color(0xFF6B8EB5),
                          fontSize: 11,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _LogoutButton(onLogout: onLogout),
        ],
      ),
    );
  }
}

// ── _SidebarSearchBar ─────────────────────────────────────────────────────────

class _SidebarSearchBar extends StatefulWidget {
  const _SidebarSearchBar({required this.query, required this.onChanged});
  final String query;
  final ValueChanged<String> onChanged;

  @override
  State<_SidebarSearchBar> createState() => _SidebarSearchBarState();
}

class _SidebarSearchBarState extends State<_SidebarSearchBar> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.query);
  }

  @override
  void didUpdateWidget(_SidebarSearchBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.query.isEmpty && _controller.text.isNotEmpty) {
      _controller.clear();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
      child: Container(
        height: 36,
        decoration: BoxDecoration(
          color: const Color(0xFF152D4A),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFF2D5282)),
        ),
        child: Row(
          children: [
            const SizedBox(width: 10),
            const Icon(Icons.search_rounded, size: 15, color: Color(0xFF6B8EB5)),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _controller,
                onChanged: widget.onChanged,
                style: const TextStyle(color: Colors.white, fontSize: 13),
                cursorColor: AppColors.accent,
                cursorHeight: 14,
                decoration: const InputDecoration(
                  hintText: 'Search pages...',
                  hintStyle: TextStyle(color: Color(0xFF6B8EB5), fontSize: 13),
                  isDense: true,
                  contentPadding: EdgeInsets.zero,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                ),
              ),
            ),
            if (widget.query.isNotEmpty)
              GestureDetector(
                onTap: () {
                  _controller.clear();
                  widget.onChanged('');
                },
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8),
                  child: Icon(Icons.close_rounded, size: 14, color: Color(0xFF6B8EB5)),
                ),
              )
            else
              const SizedBox(width: 10),
          ],
        ),
      ),
    );
  }
}

// ── _SidebarSearchResults ─────────────────────────────────────────────────────

class _SidebarSearchResults extends ConsumerWidget {
  const _SidebarSearchResults({required this.query, required this.onNavigate});
  final String query;
  final VoidCallback onNavigate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final q = query.toLowerCase();
    final results = _kSearchableItems.where((flat) {
      final perm = flat.item.requiredPermission;
      if (perm != null && !ref.watch(hasPermissionProvider(perm))) return false;
      return flat.item.label.toLowerCase().contains(q) ||
          (flat.groupLabel?.toLowerCase().contains(q) ?? false);
    }).toList();

    if (results.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.search_off_rounded, size: 28, color: Color(0xFF4A6FA5)),
              const SizedBox(height: 8),
              Text(
                'No pages found for\n"$query"',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Color(0xFF6B8EB5), fontSize: 12),
              ),
            ],
          ),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 6),
      itemCount: results.length,
      itemBuilder: (context, i) =>
          _SearchResultTile(flat: results[i], onNavigate: onNavigate),
    );
  }
}

// ── _SearchResultTile ─────────────────────────────────────────────────────────

class _SearchResultTile extends StatefulWidget {
  const _SearchResultTile({required this.flat, required this.onNavigate});
  final _FlatNavItem flat;
  final VoidCallback onNavigate;

  @override
  State<_SearchResultTile> createState() => _SearchResultTileState();
}

class _SearchResultTileState extends State<_SearchResultTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.flat.item;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () {
          context.go(item.route);
          widget.onNavigate();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 1),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: _hovered
                ? Colors.white.withValues(alpha: 0.06)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Icon(item.icon, size: 16, color: AppColors.accent),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      item.label,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (widget.flat.groupLabel != null)
                      Text(
                        widget.flat.groupLabel!,
                        style: const TextStyle(
                          color: Color(0xFF6B8EB5),
                          fontSize: 11,
                        ),
                      ),
                  ],
                ),
              ),
              const Icon(
                Icons.arrow_forward_ios_rounded,
                size: 10,
                color: Color(0xFF4A6FA5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── _LogoutButton ─────────────────────────────────────────────────────────────

class _LogoutButton extends StatefulWidget {
  const _LogoutButton({required this.onLogout});
  final VoidCallback onLogout;

  @override
  State<_LogoutButton> createState() => _LogoutButtonState();
}

class _LogoutButtonState extends State<_LogoutButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: widget.onLogout,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: _hovered
                ? AppColors.error.withValues(alpha: 0.12)
                : Colors.white.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.logout_rounded,
                size: 16,
                color: _hovered ? AppColors.error : const Color(0xFF6B8EB5),
              ),
              const SizedBox(width: 8),
              Text(
                'Sign Out',
                style: TextStyle(
                  color: _hovered ? AppColors.error : const Color(0xFF6B8EB5),
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
