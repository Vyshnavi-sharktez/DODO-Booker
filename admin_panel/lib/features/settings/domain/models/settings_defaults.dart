// Default values for all settings keys.
//
// Scalability: adding a new setting requires only:
//   1. One new entry here (the default value)
//   2. One new SettingFieldDef entry in the relevant section in settings_page.dart
//
// No changes to the repository, notifier, or database schema are needed —
// the settings table is generic key-value storage.
const Map<String, String> kSettingDefaults = {
  // Business
  'min_booking_amount': '100',
  'max_booking_amount': '50000',
  'max_carts': '2',

  // Booking
  'booking_reschedule_limit': '2',
  'amc_scheduling_window_days': '5',
  'default_warranty_days': '30',
  'default_refund_period_days': '30',

  // Notification
  'enable_push_notifications': 'true',
  'notification_retention_hours': '168',

  // Vendor
  'gps_geofence_radius_meters': '100',

  // Wallet
  'wallet_minimum_balance': '0',
  'penalty_vendor_rejection_enabled': 'false',
  'penalty_vendor_rejection_amount': '0',
  'penalty_vendor_cancellation_enabled': 'false',
  'penalty_vendor_cancellation_amount': '0',
  'penalty_vendor_noshow_enabled': 'false',
  'penalty_vendor_noshow_amount': '0',

  // Support Chat
  'support_reminder_enabled': 'true',
  'support_reminder_interval_minutes': '60',
  'support_reminder_max_count': '3',
  'support_auto_close_enabled': 'false',
  'support_auto_close_idle_hours': '24',

  // Restore Bin
  'deleted_bookings_retention_value': '30',
  'deleted_bookings_retention_unit': 'days',

  // Slot Locking
  'slot_checkout_hold_value':      '5',
  'slot_checkout_hold_unit':       'minutes',
  'slot_rejection_release_value':  '1',
  'slot_rejection_release_unit':   'minutes',

  // Marketing
  'abandoned_cart_inactivity_value': '6',
  'abandoned_cart_inactivity_unit': 'hours',

  // Subscription
  'subscription_enabled': 'false',
  'subscription_require_active': 'false',
  'subscription_allow_free_vendors': 'true',
  'subscription_grace_period_days': '3',
  'subscription_reminder_days': '7',
  'subscription_auto_disable_cod': 'false',
  'subscription_auto_disable_assignment': 'false',

  // InstaHelp
  'instahelp_enabled': 'true',
  'instahelp_timer_alarm_sound': 'bell',
  'instahelp_timer_alarm_sound_custom_url': '',

  // Contact Details (shown to vendors on their dashboard)
  'contact_email': '',
  'contact_phone': '',

  // App Versions
  'customer_min_version': '1.0.0',
  'vendor_min_version': '1.0.0',

  // Catalog
  'catalog_active': 'true',

  // VCS Payment
  'vcs_online_payment_enabled': 'true',
  'vcs_instahelp_online_payment_enabled': 'true',

  // Vendor Services
  'service_request_retention_hours': '720',

  // InstaHelp Subscription
  'instahelp_subscription_enabled': 'false',
  'instahelp_subscription_require_active': 'false',
  'instahelp_subscription_allow_free_vendors': 'false',
  'instahelp_subscription_free_order_allowance': '0',
  'instahelp_subscription_order_counting_method': 'completed',
  'instahelp_subscription_auto_restrict': 'true',
  'instahelp_subscription_grace_period_days': '0',
  'instahelp_subscription_expiry_enforcement': 'true',
};
