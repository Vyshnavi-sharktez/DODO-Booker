import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../features/auth/application/providers/auth_provider.dart';
import '../../features/auth/presentation/pages/login_page.dart';
import '../../features/auth/presentation/pages/reset_password_page.dart';
import '../../features/dashboard/presentation/pages/dashboard_shell.dart';
import '../../features/dashboard/presentation/pages/dashboard_home_page.dart';
import '../../features/rbac/presentation/pages/rbac_page.dart';
import '../../features/categories/presentation/pages/categories_page.dart';
import '../../features/sub_categories/presentation/pages/sub_categories_page.dart';
import '../../features/services/presentation/pages/services_page.dart';
import '../../features/service_attributes/presentation/pages/service_attributes_page.dart';
import '../../features/vendors/presentation/pages/vendors_page.dart';
import '../../features/dodo_teams/presentation/pages/dodo_teams_page.dart';
import '../../features/vendors/presentation/pages/vendor_details_page.dart';
import '../../features/bookings/presentation/pages/bookings_page.dart';
import '../../features/customers/presentation/pages/customers_page.dart';
import '../../features/customers/presentation/pages/customer_profile_page.dart';
import '../../features/coupons/presentation/pages/coupons_page.dart';
import '../../features/vendor_settlement/presentation/pages/vendor_settlement_page.dart';
import '../../features/settings/presentation/pages/settings_page.dart';
import '../../features/catalog_v2/presentation/pages/catalog_v2_page.dart';
import '../../features/marketing/presentation/pages/abandoned_carts_page.dart';
import '../../features/loyalty/presentation/pages/loyalty_page.dart';
import '../../features/tax_settings/presentation/pages/tax_settings_page.dart';
import '../../features/global_scheduling/presentation/pages/global_scheduling_page.dart';
import '../../features/commission/presentation/pages/commission_settings_page.dart';
import '../../features/vendor_serving_areas/presentation/pages/vendor_serving_areas_page.dart';
import '../../features/service_availability_areas/presentation/pages/service_availability_areas_page.dart';
import '../../features/surge_fees/presentation/pages/surge_fee_settings_page.dart';
import '../../features/seo/presentation/pages/seo_management_page.dart';
import '../../features/landing_page_cms/presentation/pages/landing_page_cms_page.dart';
import '../../features/payment_config/presentation/pages/payment_config_page.dart';
import '../../features/invoice_config/presentation/pages/invoice_config_page.dart';
import '../../features/payment_config/presentation/pages/upi_config_page.dart';
import '../../features/whatsapp_config/presentation/pages/whatsapp_config_page.dart';
import '../../features/bot_config/presentation/pages/bot_config_page.dart';
import '../../features/sms_config/presentation/pages/sms_config_page.dart';
import '../../features/push_config/presentation/pages/push_config_page.dart';
import '../../features/vendor_subscriptions/presentation/pages/vendor_subscriptions_page.dart';
import '../../features/vendor_tiers/presentation/pages/vendor_tiers_page.dart';
import '../../features/amc_plans/presentation/pages/amc_plans_page.dart';
import '../../features/amc_plans/presentation/pages/amc_scheduling_requests_page.dart';
import '../../features/dispatch_analytics/presentation/pages/dispatch_analytics_page.dart';
import '../../features/gps_audit/presentation/pages/gps_audit_page.dart';
import '../../features/gps_audit/presentation/pages/gps_analytics_page.dart';
import '../../features/warranties/presentation/pages/warranty_claims_page.dart';
import '../../features/warranties/presentation/pages/warranty_analytics_page.dart';
import '../../features/call_monitoring/presentation/pages/call_sessions_page.dart';
import '../../features/vendor_service_requests/presentation/pages/vendor_service_requests_page.dart';
import '../../features/vendor_catalog/presentation/pages/vendor_catalog_page.dart';
import '../../features/refunds/presentation/pages/refund_requests_page.dart';
import '../../features/support/presentation/pages/support_inbox_page.dart';
import '../../features/availability_blocks/presentation/pages/availability_blocks_page.dart';
import '../../features/broadcast_notifications/presentation/pages/broadcast_notifications_page.dart';
import '../../features/bookings/presentation/pages/restore_bin_page.dart';
import '../../features/service_addons/presentation/pages/addons_page.dart';
import '../../features/app_branding/presentation/pages/app_branding_page.dart';
import '../../features/campaigns/presentation/pages/campaigns_page.dart';
import '../../features/call_config/presentation/pages/call_config_page.dart';
import '../../features/vendor_root_categories/presentation/pages/vendor_root_categories_page.dart';
import '../../features/instahelp/presentation/pages/instahelp_orders_page.dart';
import '../../features/instahelp/presentation/pages/vendor_instahelp_page.dart';
import '../../features/cancellation_policy/presentation/pages/cancellation_policy_page.dart';
import '../../features/vendor_global_scheduling/presentation/pages/vendor_global_scheduling_approvals_page.dart';
import '../../shared/pages/unauthorized_page.dart';
import '../rbac/permission_guard.dart';

// ── Router notifier — owns redirect logic ─────────────────────────────────────

class RouterNotifier extends ChangeNotifier {
  final Ref _ref;

  RouterNotifier(this._ref) {
    _ref.listen<AsyncValue<AuthState>>(
      authStateProvider,
      (_, next) => notifyListeners(),
    );
    _ref.listen<AsyncValue<dynamic>>(
      adminUserProvider,
      (_, next) => notifyListeners(),
    );
  }

  String? redirect(BuildContext context, GoRouterState state) {
    final authValue = _ref.read(authStateProvider);

    // During initial stream setup fall back to synchronous session check.
    final bool isLoggedIn = authValue.whenOrNull(
          data: (s) => s.session != null,
        ) ??
        (Supabase.instance.client.auth.currentSession != null);

    final location = state.matchedLocation;
    final bool isOnLoginPage = location == '/login';
    // /reset-password is public: the Supabase recovery session makes the user
    // technically "logged in", and we must not redirect them away from it.
    final bool isOnResetPage = location == '/reset-password';

    if (!isLoggedIn && !isOnLoginPage && !isOnResetPage) return '/login';

    if (isLoggedIn && isOnLoginPage) {
      final adminAsync = _ref.read(adminUserProvider);
      // Admin user check still in flight — hold on login page until resolved.
      if (adminAsync.isLoading) return null;
      // Resolved to null: inactive admin (signOut already fired) or unknown.
      // Stay on login so AuthNotifier's error message is visible.
      if (adminAsync.valueOrNull == null) return null;
      return '/dashboard';
    }
    // Never redirect away from /reset-password (recovery session is active).

    // Permission check for protected routes (skip for dashboard and unauthorized).
    if (isLoggedIn && !isOnLoginPage && location != '/dashboard' &&
        location != '/unauthorized') {
      final strippedPath = _stripDashboardPrefix(location);
      final requiredPermission = resolveRoutePermission(strippedPath);
      if (requiredPermission != null) {
        final adminUser = _ref.read(currentAdminUserProvider);
        // While user data is loading, allow through — guard will react when ready.
        if (adminUser != null && !adminUser.hasPermission(requiredPermission)) {
          return '/unauthorized';
        }
      }
    }

    return null;
  }

  String _stripDashboardPrefix(String location) {
    if (location.startsWith('/dashboard/')) {
      return location.replaceFirst('/dashboard', '');
    }
    return location;
  }
}

final routerNotifierProvider = ChangeNotifierProvider<RouterNotifier>((ref) {
  return RouterNotifier(ref);
});

// ── GoRouter provider ─────────────────────────────────────────────────────────

final routerProvider = Provider<GoRouter>((ref) {
  final notifier = ref.read(routerNotifierProvider);

  return GoRouter(
    initialLocation: '/login',
    debugLogDiagnostics: false,
    refreshListenable: notifier,
    redirect: notifier.redirect,
    routes: [
      // ── Public ──────────────────────────────────────────────────────────────
      GoRoute(
        path: '/login',
        name: 'login',
        pageBuilder: (context, state) => const NoTransitionPage(
          child: LoginPage(),
        ),
      ),
      GoRoute(
        path: '/reset-password',
        name: 'resetPassword',
        pageBuilder: (context, state) => const NoTransitionPage(
          child: ResetPasswordPage(),
        ),
      ),

      // ── Authenticated shell ──────────────────────────────────────────────────
      ShellRoute(
        builder: (context, state, child) => DashboardShell(child: child),
        routes: [
          GoRoute(
            path: '/dashboard',
            name: 'dashboard',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: DashboardHomePage(),
            ),
          ),
          GoRoute(
            path: '/unauthorized',
            name: 'unauthorized',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: UnauthorizedPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/rbac',
            name: 'rbac',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: RbacPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/catalog',
            name: 'catalog',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: CatalogV2Page(),
            ),
          ),
          GoRoute(
            path: '/dashboard/categories',
            name: 'categories',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: CategoriesPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/sub-categories',
            name: 'subCategories',
            pageBuilder: (context, state) => NoTransitionPage(
              child: SubCategoriesPage(
                filterCategoryId:
                    state.uri.queryParameters['categoryId'],
              ),
            ),
          ),
          GoRoute(
            path: '/dashboard/services',
            name: 'services',
            pageBuilder: (context, state) => NoTransitionPage(
              child: ServicesPage(
                filterSubCategoryId:
                    state.uri.queryParameters['subCategoryId'],
              ),
            ),
          ),
          GoRoute(
            path: '/dashboard/service-attributes',
            name: 'serviceAttributes',
            pageBuilder: (context, state) => NoTransitionPage(
              child: ServiceAttributesPage(
                filterServiceId:
                    state.uri.queryParameters['serviceId'],
              ),
            ),
          ),
          GoRoute(
            path: '/dashboard/vendors',
            name: 'vendors',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: VendorsPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/dodo-teams',
            name: 'dodoTeams',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: DodoTeamsPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/vendors/:vendorId',
            name: 'vendorDetails',
            pageBuilder: (context, state) => NoTransitionPage(
              child: VendorDetailsPage(
                vendorId: state.pathParameters['vendorId']!,
                initialTab: int.tryParse(
                        state.uri.queryParameters['tab'] ?? '') ??
                    0,
              ),
            ),
          ),
          GoRoute(
            path: '/dashboard/bookings',
            name: 'bookings',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: BookingsPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/instahelp-orders',
            name: 'instaHelpOrders',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: InstaHelpOrdersPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/warranty-claims',
            name: 'warrantyClaims',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: WarrantyClaimsPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/warranty-analytics',
            name: 'warrantyAnalytics',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: WarrantyAnalyticsPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/call-sessions',
            name: 'callSessions',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: CallSessionsPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/dispatch-analytics',
            name: 'dispatchAnalytics',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: DispatchAnalyticsPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/customers',
            name: 'customers',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: CustomersPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/customers/:customerId',
            name: 'customerProfile',
            pageBuilder: (context, state) => NoTransitionPage(
              child: CustomerProfilePage(
                customerId: state.pathParameters['customerId']!,
              ),
            ),
          ),
          GoRoute(
            path: '/dashboard/coupons',
            name: 'coupons',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: CouponsPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/vendor-settlement',
            name: 'vendorSettlement',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: VendorSettlementPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/gps-audit',
            name: 'gpsAudit',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: GpsAuditPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/gps-analytics',
            name: 'gpsAnalytics',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: GpsAnalyticsPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/abandoned-carts',
            name: 'abandonedCarts',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: AbandonedCartsPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/settings',
            name: 'settings',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: SettingsPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/loyalty',
            name: 'loyalty',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: LoyaltyPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/tax-settings',
            name: 'taxSettings',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: TaxSettingsPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/global-scheduling',
            name: 'globalScheduling',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: GlobalSchedulingPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/commission',
            name: 'commission',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: CommissionSettingsPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/service-areas',
            name: 'serviceAreas',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: VendorServingAreasPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/service-availability-areas',
            name: 'serviceAvailabilityAreas',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: ServiceAvailabilityAreasPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/surge-fees',
            name: 'surgeFees',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: SurgeFeeSettingsPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/seo',
            name: 'seo',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: SeoManagementPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/landing-page',
            name: 'landingPage',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: LandingPageCmsPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/payment-config',
            name: 'paymentConfig',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: PaymentConfigPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/invoice-config',
            name: 'invoiceConfig',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: InvoiceConfigPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/upi-config',
            name: 'upiConfig',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: UpiConfigPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/whatsapp-config',
            name: 'whatsappConfig',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: WhatsappConfigPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/bot-config',
            name: 'botConfig',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: BotConfigPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/push-config',
            name: 'pushConfig',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: PushConfigPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/sms-config',
            name: 'smsConfig',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: SmsConfigPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/vendor-subscriptions',
            name: 'vendorSubscriptions',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: VendorSubscriptionsPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/vendor-tiers',
            name: 'vendorTiers',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: VendorTiersPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/addons',
            name: 'addons',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: AddonsPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/amc-plans',
            name: 'amcPlans',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: AmcPlansPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/amc-scheduling-requests',
            name: 'amcSchedulingRequests',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: AmcSchedulingRequestsPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/vendor-service-requests',
            name: 'vendorServiceRequests',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: VendorServiceRequestsPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/vendor-catalog',
            name: 'vendorCatalog',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: VendorCatalogPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/vendor-instahelp',
            name: 'vendorInstaHelp',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: VendorInstaHelpPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/vendor-global-scheduling',
            name: 'vendorGlobalScheduling',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: VendorGlobalSchedulingApprovalsPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/support',
            name: 'supportInbox',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: SupportInboxPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/refunds',
            name: 'refundRequests',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: RefundRequestsPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/availability-blocks',
            name: 'availabilityBlocks',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: AvailabilityBlocksPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/notifications',
            name: 'broadcastNotifications',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: BroadcastNotificationsPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/restore-bin',
            name: 'restoreBin',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: RestoreBinPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/app-branding',
            name: 'appBranding',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: AppBrandingPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/campaigns',
            name: 'campaigns',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: CampaignsPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/call-config',
            name: 'callConfig',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: CallConfigPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/vendor-root-categories',
            name: 'vendorRootCategories',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: VendorRootCategoriesPage(),
            ),
          ),
          GoRoute(
            path: '/dashboard/cancellation-policy',
            name: 'cancellationPolicy',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: CancellationPolicyPage(),
            ),
          ),
        ],
      ),
    ],
  );
});
