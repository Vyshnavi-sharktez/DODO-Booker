import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Fetches a single setting value from the `settings` table.
/// Returns the [fallback] when the key is not found.
Future<String> _fetchSetting(String key, String fallback) async {
  final row = await Supabase.instance.client
      .from('settings')
      .select('setting_value')
      .eq('setting_key', key)
      .maybeSingle();
  return (row?['setting_value'] as String?) ?? fallback;
}

/// Whether the InstaHelp feature is enabled in the customer app.
/// Defaults to true when the setting is absent.
final instahelpEnabledProvider = FutureProvider<bool>((ref) async {
  final value = await _fetchSetting('instahelp_enabled', 'true');
  return value == 'true';
});
