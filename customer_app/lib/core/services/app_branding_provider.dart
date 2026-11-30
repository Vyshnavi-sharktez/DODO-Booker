import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Fetches the customer-app branding icon URL from Supabase.
/// Falls back to the admin_panel row's icon if no customer-specific icon is set,
/// so uploading a single logo in the admin branding page works for all apps.
/// Invalidated by [CustomerRealtimeSync] on `app_branding` UPDATE events and by
/// [CustomerRealtimeSync.refetchAll] on app resume — no app restart needed.
/// Returns null when no icon is configured, falling back to the bundled asset.
final customerBrandingIconProvider = FutureProvider<String?>((ref) async {
  final rows = await Supabase.instance.client
      .from('app_branding')
      .select('app_id, icon_url')
      .inFilter('app_id', ['customer_app', 'admin_panel']);
  final map = {
    for (final r in rows as List<dynamic>)
      (r as Map<String, dynamic>)['app_id'] as String: r['icon_url'] as String?
  };
  final own = map['customer_app'];
  if (own != null && own.isNotEmpty) return own;
  return map['admin_panel'];
});
