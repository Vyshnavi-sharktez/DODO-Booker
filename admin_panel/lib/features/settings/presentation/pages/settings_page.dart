import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/rbac/permission_guard.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../auth/application/providers/auth_provider.dart';
import '../../../vendors/presentation/widgets/vendor_location_picker_dialog.dart';
import '../../application/providers/settings_providers.dart';
import '../widgets/settings_section_card.dart';

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  // â”€â”€ Section + field definitions â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  //
  // To add a new setting:
  //   1. Add its key and default to kSettingDefaults (settings_defaults.dart)
  //   2. Add a SettingFieldDef to the appropriate section below
  //   No other changes required.

  static const List<SettingSectionDef> _sections = [
    SettingSectionDef(
      id: 'business',
      title: 'Business Settings',
      description: 'Platform commissions, booking limits and automation',
      icon: Icons.business_center_rounded,
      color: Color(0xFF3182CE),
      fields: [
        SettingFieldDef(
          key: 'min_booking_amount',
          label: 'Minimum Booking Amount',
          hint: '100',
          type: SettingFieldType.decimal,
          unit: 'â‚¹',
          min: 0,
        ),
        SettingFieldDef(
          key: 'max_booking_amount',
          label: 'Maximum Booking Amount',
          hint: '50000',
          type: SettingFieldType.decimal,
          unit: '₹',
          min: 0,
        ),
        SettingFieldDef(
          key: 'max_carts',
          label: 'Maximum Carts Per Customer',
          hint: 'Total carts (active + saved) a customer can hold at once',
          type: SettingFieldType.integer,
          unit: 'carts',
          min: 1,
        ),
      ],
    ),
    SettingSectionDef(
      id: 'booking',
      title: 'Booking Settings',
      description: 'Cancellation, reschedule and advance booking policies',
      icon: Icons.book_online_rounded,
      color: Color(0xFF38A169),
      fields: [
        SettingFieldDef(
          key: 'booking_reschedule_limit',
          label: 'Reschedule Limit',
          hint: 'Maximum reschedules allowed per booking',
          type: SettingFieldType.integer,
          min: 0,
          max: 10,
        ),
        SettingFieldDef(
          key: 'amc_scheduling_window_days',
          label: 'AMC Scheduling Window',
          hint: 'Days before due date to surface AMC visits in the admin queue',
          type: SettingFieldType.integer,
          unit: 'days',
          min: 1,
          max: 30,
        ),
        SettingFieldDef(
          key: 'default_warranty_days',
          label: 'Default Service Warranty Duration',
          hint: 'Days of active warranty granted upon booking completion',
          type: SettingFieldType.integer,
          unit: 'days',
          min: 1,
          max: 365,
        ),
        SettingFieldDef(
          key: 'default_refund_period_days',
          label: 'Default Refund Eligibility Period',
          hint: 'Days after service completion a customer can request a refund',
          type: SettingFieldType.integer,
          unit: 'days',
          min: 0,
          max: 365,
        ),
      ],
    ),
    SettingSectionDef(
      id: 'slot_locking',
      title: 'Slot Locking',
      description: 'Hold duration during checkout and cooldown after vendor rejection',
      icon: Icons.lock_clock_rounded,
      color: Color(0xFFDD6B20),
      fields: [
        SettingFieldDef(
          key: 'slot_checkout_hold_value',
          label: 'Checkout Hold Duration',
          hint: 'Slot stays locked for this long while customer is in checkout',
          type: SettingFieldType.integer,
          min: 1,
          max: 3600,
        ),
        SettingFieldDef(
          key: 'slot_checkout_hold_unit',
          label: 'Checkout Hold Unit',
          hint: 'Time unit for the checkout hold',
          type: SettingFieldType.dropdown,
          options: ['seconds', 'minutes', 'hours'],
        ),
        SettingFieldDef(
          key: 'slot_rejection_release_value',
          label: 'Post-Rejection Hold Duration',
          hint: 'Slot stays locked for this long after a vendor rejects',
          type: SettingFieldType.integer,
          min: 1,
          max: 3600,
        ),
        SettingFieldDef(
          key: 'slot_rejection_release_unit',
          label: 'Post-Rejection Hold Unit',
          hint: 'Time unit for the post-rejection hold',
          type: SettingFieldType.dropdown,
          options: ['seconds', 'minutes', 'hours'],
        ),
      ],
    ),
    SettingSectionDef(
      id: 'notification',
      title: 'Notification Settings',
      description: 'Control which notification channels are active',
      icon: Icons.notifications_rounded,
      color: Color(0xFF805AD5),
      fields: [
        SettingFieldDef(
          key: 'enable_push_notifications',
          label: 'Push Notifications',
          hint: 'Send in-app push notifications to users',
          type: SettingFieldType.toggle,
        ),
        SettingFieldDef(
          key: 'notification_retention_hours',
          label: 'Notification Retention',
          hint: 'Hours to keep notifications before automatic deletion (e.g. 6, 12, 24, 168)',
          type: SettingFieldType.integer,
          unit: 'hrs',
          min: 1,
          max: 8760,
        ),
      ],
    ),
    SettingSectionDef(
      id: 'service_requests',
      title: 'Service Request Settings',
      description: 'Retention period for rejected and deleted vendor service requests',
      icon: Icons.miscellaneous_services_rounded,
      color: Color(0xFF2D6A4F),
      fields: [
        SettingFieldDef(
          key: 'service_request_retention_hours',
          label: 'Service Request Retention',
          hint: 'Hours to keep rejected or deleted requests before automatic deletion (e.g. 168, 720)',
          type: SettingFieldType.integer,
          unit: 'hrs',
          min: 1,
          max: 8760,
        ),
      ],
    ),
    SettingSectionDef(
      id: 'vendor',
      title: 'Vendor Settings',
      description: 'Onboarding, commissions and settlement rules',
      icon: Icons.store_rounded,
      color: Color(0xFFDD6B20),
      fields: [
        SettingFieldDef(
          key: 'gps_geofence_radius_meters',
          label: 'GPS Geofence Radius',
          hint: 'Maximum allowable distance in meters between vendor GPS logs and service location for geofence validation',
          type: SettingFieldType.integer,
          unit: 'm',
          min: 10,
          max: 10000,
        ),
      ],
    ),
    SettingSectionDef(
      id: 'wallet',
      title: 'Wallet Settings',
      description: 'Vendor prepaid wallet enforcement and penalty rules',
      icon: Icons.account_balance_wallet_rounded,
      color: Color(0xFF2C7A7B),
      fields: [
        SettingFieldDef(
          key: 'wallet_minimum_balance',
          label: 'Minimum Wallet Balance',
          hint: '0 = disabled',
          type: SettingFieldType.decimal,
          unit: 'â‚¹',
          min: 0,
        ),
        SettingFieldDef(
          key: 'penalty_vendor_rejection_enabled',
          label: 'Enable Vendor Rejection Penalty',
          hint: 'Charge penalty when a vendor declines/rejects an assigned booking',
          type: SettingFieldType.toggle,
        ),
        SettingFieldDef(
          key: 'penalty_vendor_rejection_amount',
          label: 'Vendor Rejection Penalty Amount',
          hint: 'Deducted from vendor wallet upon rejection',
          type: SettingFieldType.decimal,
          unit: 'â‚¹',
          min: 0,
        ),
        SettingFieldDef(
          key: 'penalty_vendor_cancellation_enabled',
          label: 'Enable Vendor Cancellation Penalty',
          hint: 'Charge penalty when a vendor cancels an accepted booking',
          type: SettingFieldType.toggle,
        ),
        SettingFieldDef(
          key: 'penalty_vendor_cancellation_amount',
          label: 'Vendor Cancellation Penalty Amount',
          hint: 'Deducted from vendor wallet upon cancellation',
          type: SettingFieldType.decimal,
          unit: 'â‚¹',
          min: 0,
        ),
        SettingFieldDef(
          key: 'penalty_vendor_noshow_enabled',
          label: 'Enable Vendor No-Show Penalty',
          hint: 'Charge penalty when a vendor no-shows for an assigned booking',
          type: SettingFieldType.toggle,
        ),
        SettingFieldDef(
          key: 'penalty_vendor_noshow_amount',
          label: 'Vendor No-Show Penalty Amount',
          hint: 'Deducted from vendor wallet upon no-show',
          type: SettingFieldType.decimal,
          unit: 'â‚¹',
          min: 0,
        ),
      ],
    ),
    SettingSectionDef(
      id: 'support_chat',
      title: 'Support Chat Settings',
      description: 'Admin reminders and inactivity auto-close for support conversations',
      icon: Icons.support_agent_rounded,
      color: Color(0xFF0987A0),
      fields: [
        SettingFieldDef(
          key: 'support_reminder_enabled',
          label: 'Admin Reminders',
          hint: 'Periodically remind admins about unanswered customer messages',
          type: SettingFieldType.toggle,
        ),
        SettingFieldDef(
          key: 'support_reminder_interval_minutes',
          label: 'Reminder Interval',
          hint: 'Minutes between repeat reminder notifications',
          type: SettingFieldType.integer,
          unit: 'min',
          min: 15,
          max: 1440,
        ),
        SettingFieldDef(
          key: 'support_reminder_max_count',
          label: 'Max Reminders per Episode',
          hint: 'Stop reminders after this many per conversation episode',
          type: SettingFieldType.integer,
          min: 1,
          max: 20,
        ),
        SettingFieldDef(
          key: 'support_auto_close_enabled',
          label: 'Auto-Close Inactive Chats',
          hint: 'Automatically close conversations after the idle period elapses',
          type: SettingFieldType.toggle,
        ),
        SettingFieldDef(
          key: 'support_auto_close_idle_hours',
          label: 'Inactivity Period',
          hint: 'Hours of no messages before a conversation is auto-closed',
          type: SettingFieldType.integer,
          unit: 'hrs',
          min: 1,
          max: 720,
        ),
      ],
    ),
    SettingSectionDef(
      id: 'subscription',
      title: 'Subscription Settings',
      description: 'Control the vendor subscription module and enforcement',
      icon: Icons.workspace_premium_rounded,
      color: Color(0xFF6B46C1),
      fields: [
        SettingFieldDef(
          key: 'subscription_enabled',
          label: 'Enable Subscription Module',
          hint: 'Master switch â€” enables subscription plans and enforcement',
          type: SettingFieldType.toggle,
        ),
        SettingFieldDef(
          key: 'subscription_require_active',
          label: 'Require Active Subscription',
          hint: 'Vendors must have an active subscription to receive bookings',
          type: SettingFieldType.toggle,
        ),
        SettingFieldDef(
          key: 'subscription_allow_free_vendors',
          label: 'Allow Free Vendors',
          hint: 'Vendors without a subscription can still operate (limited)',
          type: SettingFieldType.toggle,
        ),
        SettingFieldDef(
          key: 'subscription_auto_disable_cod',
          label: 'Auto Disable COD on Expiry',
          hint: 'Automatically block COD when subscription expires',
          type: SettingFieldType.toggle,
        ),
        SettingFieldDef(
          key: 'subscription_auto_disable_assignment',
          label: 'Auto Disable Assignment on Expiry',
          hint: 'Block manual booking assignment when subscription expires',
          type: SettingFieldType.toggle,
        ),
        SettingFieldDef(
          key: 'subscription_grace_period_days',
          label: 'Grace Period',
          hint: 'Days after expiry before restrictions apply',
          type: SettingFieldType.integer,
          unit: 'days',
          min: 0,
          max: 30,
        ),
        SettingFieldDef(
          key: 'subscription_reminder_days',
          label: 'Reminder Days Before Expiry',
          hint: 'Send expiry reminder N days in advance',
          type: SettingFieldType.integer,
          unit: 'days',
          min: 1,
          max: 60,
        ),
      ],
    ),
    SettingSectionDef(
      id: 'instahelp_subscription',
      title: 'InstaHelp Settings',
      description: 'Feature visibility and vendor subscription enforcement for InstaHelp bookings',
      icon: Icons.flash_on_rounded,
      color: Color(0xFF2B6CB0),
      fields: [
        SettingFieldDef(
          key: 'instahelp_enabled',
          label: 'Enable InstaHelp Feature',
          hint: 'Show or hide the entire InstaHelp section in the customer app',
          type: SettingFieldType.toggle,
        ),
        SettingFieldDef(
          key: 'instahelp_subscription_enabled',
          label: 'Enable InstaHelp Subscription Module',
          hint: 'Master switch — apply subscription rules to InstaHelp bookings',
          type: SettingFieldType.toggle,
        ),
        SettingFieldDef(
          key: 'instahelp_subscription_require_active',
          label: 'Require Active Subscription',
          hint: 'Block vendors without an active subscription from accepting InstaHelp jobs',
          type: SettingFieldType.toggle,
        ),
        SettingFieldDef(
          key: 'instahelp_subscription_allow_free_vendors',
          label: 'Allow Free Vendors',
          hint: 'Vendors without a subscription may still accept InstaHelp jobs (up to allowance)',
          type: SettingFieldType.toggle,
        ),
        SettingFieldDef(
          key: 'instahelp_subscription_free_order_allowance',
          label: 'Free Order Allowance',
          hint: 'InstaHelp jobs a free vendor can complete before being restricted',
          type: SettingFieldType.integer,
          unit: 'jobs',
          min: 0,
          max: 500,
        ),
        SettingFieldDef(
          key: 'instahelp_subscription_order_counting_method',
          label: 'Order Counting Method',
          hint: 'Which bookings count towards the free allowance',
          type: SettingFieldType.dropdown,
          options: ['completed', 'accepted', 'all'],
        ),
        SettingFieldDef(
          key: 'instahelp_subscription_auto_restrict',
          label: 'Auto-Restrict After Allowance',
          hint: 'Automatically restrict vendor once free order allowance is exhausted',
          type: SettingFieldType.toggle,
        ),
        SettingFieldDef(
          key: 'instahelp_subscription_grace_period_days',
          label: 'Subscription Grace Period',
          hint: 'Days after expiry before InstaHelp restrictions are enforced',
          type: SettingFieldType.integer,
          unit: 'days',
          min: 0,
          max: 30,
        ),
        SettingFieldDef(
          key: 'instahelp_subscription_expiry_enforcement',
          label: 'Enforce on Expiry',
          hint: 'Block vendors with expired subscriptions from InstaHelp assignments',
          type: SettingFieldType.toggle,
        ),
        SettingFieldDef(
          key: 'instahelp_timer_alarm_sound',
          label: 'Service Timer Alarm Sound',
          hint: 'Sound played on the vendor\'s phone when an InstaHelp/Scheduled/CarWash timer ends',
          type: SettingFieldType.dropdown,
          options: ['bell', 'alarm', 'chime', 'buzzer', 'custom'],
        ),
        SettingFieldDef(
          key: 'instahelp_timer_alarm_sound_custom_url',
          label: 'Custom Alarm Sound File',
          hint: 'Upload an MP3 or WAV file — only used when "custom" is selected above',
          type: SettingFieldType.audioUpload,
        ),
      ],
    ),
    SettingSectionDef(
      id: 'contact_details',
      title: 'Vendor Contact Details',
      description: 'Support email and phone shown to vendors on their dashboard',
      icon: Icons.contact_support_outlined,
      color: Color(0xFF6B46C1),
      fields: [
        SettingFieldDef(
          key: 'contact_email',
          label: 'Support Email',
          hint: 'e.g. support@dodobooker.com',
          type: SettingFieldType.email,
        ),
        SettingFieldDef(
          key: 'contact_phone',
          label: 'Support Phone',
          hint: 'e.g. +91 98765 43210',
          type: SettingFieldType.phone,
        ),
      ],
    ),
    SettingSectionDef(
      id: 'app_versions',
      title: 'App Version Control',
      description: 'Minimum app versions — users on older builds see an update prompt',
      icon: Icons.system_update_rounded,
      color: Color(0xFF3182CE),
      fields: [
        SettingFieldDef(
          key: 'customer_min_version',
          label: 'Customer App Minimum Version',
          hint: 'e.g. 2.3.13',
          type: SettingFieldType.text,
        ),
        SettingFieldDef(
          key: 'vendor_min_version',
          label: 'Vendor App Minimum Version',
          hint: 'e.g. 1.0.3',
          type: SettingFieldType.text,
        ),
      ],
    ),
    SettingSectionDef(
      id: 'marketing',
      title: 'Marketing Settings',
      description: 'Abandoned cart detection and campaign configuration',
      icon: Icons.campaign_outlined,
      color: Color(0xFFD69E2E),
      fields: [
        SettingFieldDef(
          key: 'abandoned_cart_inactivity_value',
          label: 'Abandoned Cart Inactivity Duration',
          hint: 'Flag carts inactive for this long as abandoned',
          type: SettingFieldType.integer,
          min: 1,
          max: 720,
        ),
        SettingFieldDef(
          key: 'abandoned_cart_inactivity_unit',
          label: 'Inactivity Unit',
          hint: 'Time unit for the abandoned-cart threshold',
          type: SettingFieldType.dropdown,
          options: ['minutes', 'hours', 'days'],
        ),
      ],
    ),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canReadPlatformSettings =
        ref.watch(hasPermissionProvider('settings.read'));

    if (!canReadPlatformSettings) {
      return const _SettingsBody(sections: [], showPlatformSettings: false);
    }

    final settingsAsync = ref.watch(settingsNotifierProvider);

    return settingsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => _ErrorView(
        error: e.toString(),
        onRetry: () =>
            ref.read(settingsNotifierProvider.notifier).refresh(),
      ),
      data: (_) =>
          const _SettingsBody(sections: _sections, showPlatformSettings: true),
    );
  }
}

// ── Body ──────────────────────────────────────────────────────────────────────

class _SettingsBody extends StatelessWidget {
  const _SettingsBody({
    required this.sections,
    this.showPlatformSettings = true,
  });
  final List<SettingSectionDef> sections;
  final bool showPlatformSettings;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final twoCol = constraints.maxWidth >= 860;

          Widget? sectionGrid;
          if (showPlatformSettings && sections.isNotEmpty) {
            if (!twoCol) {
              sectionGrid = Column(
                children: [
                  for (final s in sections) ...[
                    SettingsSectionCard(key: ValueKey(s.id), section: s),
                    const SizedBox(height: 20),
                  ],
                ],
              );
            } else {
              // Two-column layout: even-index sections on left, odd on right.
              final pairs = sections.asMap().entries;
              final left = pairs
                  .where((e) => e.key.isEven)
                  .map((e) => e.value)
                  .toList();
              final right =
                  pairs.where((e) => e.key.isOdd).map((e) => e.value).toList();

              sectionGrid = Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      children: [
                        for (final s in left) ...[
                          SettingsSectionCard(key: ValueKey(s.id), section: s),
                          const SizedBox(height: 20),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 20),
                  Expanded(
                    child: Column(
                      children: [
                        for (final s in right) ...[
                          SettingsSectionCard(key: ValueKey(s.id), section: s),
                          const SizedBox(height: 20),
                        ],
                      ],
                    ),
                  ),
                ],
              );
            }
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (twoCol)
                const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: _MyAccountCard()),
                    SizedBox(width: 20),
                    Expanded(child: _ChangePasswordCard()),
                  ],
                )
              else ...[
                const _MyAccountCard(),
                const SizedBox(height: 20),
                const _ChangePasswordCard(),
              ],
              if (sectionGrid != null) ...[
                const SizedBox(height: 24),
                sectionGrid,
              ],
            ],
          );
        },
      ),
    );
  }
}

// ── My Account card (self-service profile management for every admin) ─────────

class _MyAccountCard extends ConsumerStatefulWidget {
  const _MyAccountCard();

  @override
  ConsumerState<_MyAccountCard> createState() => _MyAccountCardState();
}

class _MyAccountCardState extends ConsumerState<_MyAccountCard> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  double? _latitude;
  double? _longitude;
  String? _loadedAdminId;
  bool _saving = false;
  bool _success = false;
  String? _errorMsg;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _addressCtrl.dispose();
    super.dispose();
  }

  void _syncFromUser() {
    final user = ref.read(currentAdminUserProvider);
    if (user == null || _loadedAdminId == user.id) return;
    _loadedAdminId = user.id;
    _nameCtrl.text = user.fullName;
    _phoneCtrl.text = user.phone ?? '';
    _addressCtrl.text = user.address ?? '';
    _latitude = user.latitude;
    _longitude = user.longitude;
  }

  Future<void> _pickOnMap() async {
    final result = await showDialog<VendorLocationPickerResult>(
      context: context,
      builder: (_) => VendorLocationPickerDialog(
        initialLatitude: _latitude,
        initialLongitude: _longitude,
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      _latitude = result.latitude;
      _longitude = result.longitude;
      if (result.address?.isNotEmpty == true) {
        _addressCtrl.text = result.address!;
      }
      _success = false;
    });
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final user = ref.read(currentAdminUserProvider);
    if (user == null) return;

    setState(() {
      _saving = true;
      _success = false;
      _errorMsg = null;
    });

    try {
      await ref.read(authRepositoryProvider).updateOwnProfile(
            adminId: user.id,
            fullName: _nameCtrl.text.trim(),
            phone: _phoneCtrl.text.trim(),
            address: _addressCtrl.text.trim(),
            latitude: _latitude,
            longitude: _longitude,
          );
      ref.invalidate(adminUserProvider);
      if (mounted) {
        setState(() {
          _saving = false;
          _success = true;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _errorMsg = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(currentAdminUserProvider);
    if (user != null && _loadedAdminId != user.id) {
      _syncFromUser();
    }

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: const [
          BoxShadow(
              color: Color(0x08000000), blurRadius: 8, offset: Offset(0, 2)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
            ),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.person_outline_rounded,
                      color: AppColors.primary, size: 20),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Text('My Account',
                              style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary)),
                          if (user != null) ...[
                            const SizedBox(width: 10),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color:
                                    AppColors.primary.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                user.primaryRole,
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.primary,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      const Text('Manage your personal admin profile details',
                          style: TextStyle(
                              fontSize: 12, color: AppColors.textSecondary)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(24),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextFormField(
                    key: ValueKey('email_${user?.email ?? ''}'),
                    initialValue: user?.email ?? '',
                    readOnly: true,
                    decoration: InputDecoration(
                      labelText: 'Email',
                      filled: true,
                      fillColor: AppColors.background,
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10)),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 14),
                      suffixIcon: const Icon(Icons.lock_outline_rounded,
                          size: 18, color: AppColors.textSecondary),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: _nameCtrl,
                    decoration: InputDecoration(
                      labelText: 'Full Name',
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10)),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 14),
                    ),
                    onChanged: (_) {
                      if (_success) setState(() => _success = false);
                    },
                    validator: (v) =>
                        (v == null || v.trim().isEmpty) ? 'Required' : null,
                  ),
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: _phoneCtrl,
                    keyboardType: TextInputType.phone,
                    decoration: InputDecoration(
                      labelText: 'Phone Number',
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10)),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 14),
                    ),
                    onChanged: (_) {
                      if (_success) setState(() => _success = false);
                    },
                  ),
                  const SizedBox(height: 14),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _addressCtrl,
                          decoration: InputDecoration(
                            labelText: 'Address',
                            border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10)),
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 14),
                          ),
                          onChanged: (v) {
                            if (v.trim().isEmpty) {
                              _latitude = null;
                              _longitude = null;
                            }
                            if (_success) setState(() => _success = false);
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        height: 48,
                        child: OutlinedButton.icon(
                          onPressed: _saving ? null : _pickOnMap,
                          icon: const Icon(Icons.map_rounded, size: 16),
                          label: const Text('Map'),
                        ),
                      ),
                    ],
                  ),
                  if (_success) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF38A169).withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                            color: const Color(0xFF38A169)
                                .withValues(alpha: 0.3)),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.check_circle_rounded,
                              size: 16, color: Color(0xFF38A169)),
                          SizedBox(width: 8),
                          Text('Profile updated successfully',
                              style: TextStyle(
                                  fontSize: 13,
                                  color: Color(0xFF38A169),
                                  fontWeight: FontWeight.w500)),
                        ],
                      ),
                    ),
                  ],
                  if (_errorMsg != null) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                        color: AppColors.error.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                            color: AppColors.error.withValues(alpha: 0.3)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.error_outline_rounded,
                              size: 16, color: AppColors.error),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(_errorMsg!,
                                style: const TextStyle(
                                    fontSize: 13,
                                    color: AppColors.error,
                                    fontWeight: FontWeight.w500)),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  FilledButton.icon(
                    onPressed: _saving ? null : _submit,
                    icon: _saving
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.save_rounded, size: 18),
                    label: Text(_saving ? 'Saving...' : 'Save Profile'),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 24, vertical: 12),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Change Password card ──────────────────────────────────────────────────────

class _ChangePasswordCard extends ConsumerStatefulWidget {
  const _ChangePasswordCard();

  @override
  ConsumerState<_ChangePasswordCard> createState() =>
      _ChangePasswordCardState();
}

class _ChangePasswordCardState extends ConsumerState<_ChangePasswordCard> {
  final _formKey = GlobalKey<FormState>();
  final _newCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  bool _obscureNew = true;
  bool _obscureConfirm = true;
  bool _success = false;

  @override
  void dispose() {
    _newCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _success = false);
    await ref.read(updatePasswordProvider.notifier).update(_newCtrl.text);
    final asyncState = ref.read(updatePasswordProvider);
    if (asyncState is AsyncData && mounted) {
      setState(() => _success = true);
      _newCtrl.clear();
      _confirmCtrl.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final asyncState = ref.watch(updatePasswordProvider);
    final isLoading = asyncState is AsyncLoading;
    final errorMsg =
        asyncState is AsyncError ? asyncState.error.toString() : null;

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: const [
          BoxShadow(
              color: Color(0x08000000), blurRadius: 8, offset: Offset(0, 2)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
            decoration: const BoxDecoration(
              border:
                  Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
            ),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.lock_reset_rounded,
                      color: AppColors.primary, size: 20),
                ),
                const SizedBox(width: 14),
                const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Change Password',
                        style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary)),
                    SizedBox(height: 2),
                    Text('Update your admin panel login password',
                        style: TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondary)),
                  ],
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(24),
            child: Form(
              key: _formKey,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth >= 600;
                  final newField = _PasswordField(
                    controller: _newCtrl,
                    label: 'New Password',
                    obscure: _obscureNew,
                    onToggle: () =>
                        setState(() => _obscureNew = !_obscureNew),
                    validator: (v) {
                      if (v == null || v.isEmpty) return 'Required';
                      if (v.length < 8) return 'Minimum 8 characters';
                      return null;
                    },
                  );
                  final confirmField = _PasswordField(
                    controller: _confirmCtrl,
                    label: 'Confirm Password',
                    obscure: _obscureConfirm,
                    onToggle: () =>
                        setState(() => _obscureConfirm = !_obscureConfirm),
                    validator: (v) {
                      if (v == null || v.isEmpty) return 'Required';
                      if (v != _newCtrl.text) return 'Passwords do not match';
                      return null;
                    },
                  );

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (wide)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: newField),
                            const SizedBox(width: 16),
                            Expanded(child: confirmField),
                          ],
                        )
                      else ...[
                        newField,
                        const SizedBox(height: 14),
                        confirmField,
                      ],
                      if (_success) ...[
                        const SizedBox(height: 14),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 10),
                          decoration: BoxDecoration(
                            color: const Color(0xFF38A169)
                                .withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                                color: const Color(0xFF38A169)
                                    .withValues(alpha: 0.3)),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.check_circle_rounded,
                                  size: 16, color: Color(0xFF38A169)),
                              SizedBox(width: 8),
                              Text('Password updated successfully',
                                  style: TextStyle(
                                      fontSize: 13,
                                      color: Color(0xFF38A169),
                                      fontWeight: FontWeight.w500)),
                            ],
                          ),
                        ),
                      ],
                      if (errorMsg != null) ...[
                        const SizedBox(height: 14),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 10),
                          decoration: BoxDecoration(
                            color: AppColors.error.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                                color:
                                    AppColors.error.withValues(alpha: 0.3)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.error_outline_rounded,
                                  size: 16, color: AppColors.error),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(errorMsg,
                                    style: const TextStyle(
                                        fontSize: 13,
                                        color: AppColors.error,
                                        fontWeight: FontWeight.w500)),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 18),
                      FilledButton.icon(
                        onPressed: isLoading ? null : _submit,
                        icon: isLoading
                            ? const SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white))
                            : const Icon(Icons.save_rounded, size: 18),
                        label: Text(
                            isLoading ? 'Updating...' : 'Update Password'),
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 24, vertical: 12),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PasswordField extends StatelessWidget {
  const _PasswordField({
    required this.controller,
    required this.label,
    required this.obscure,
    required this.onToggle,
    required this.validator,
  });

  final TextEditingController controller;
  final String label;
  final bool obscure;
  final VoidCallback onToggle;
  final String? Function(String?) validator;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      obscureText: obscure,
      validator: validator,
      decoration: InputDecoration(
        labelText: label,
        border:
            OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        suffixIcon: IconButton(
          icon: Icon(
              obscure
                  ? Icons.visibility_off_rounded
                  : Icons.visibility_rounded,
              size: 20),
          onPressed: onToggle,
        ),
      ),
    );
  }
}

// â”€â”€ Error view â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.error, required this.onRetry});
  final String error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: AppColors.error.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.error_outline_rounded,
                size: 32,
                color: AppColors.error,
              ),
            ),
            const SizedBox(height: 20),
            const Text(
              'Failed to load settings',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Text(
                error,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 13,
                ),
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Ensure the settings table exists in Supabase.\nRun migration: 20260609000002_create_settings_table.sql',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppColors.textSecondary,
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 28),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Retry'),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.primary,
                padding: const EdgeInsets.symmetric(
                  horizontal: 28,
                  vertical: 12,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
