import 'package:supabase_flutter/supabase_flutter.dart';

class SettingsRepository {
  final SupabaseClient _supabase;

  const SettingsRepository(this._supabase);

  Future<Map<String, String>> fetchAll() async {
    final data = await _supabase
        .from('settings')
        .select('setting_key, setting_value');
    return {
      for (final row in data as List<dynamic>)
        (row as Map<String, dynamic>)['setting_key'] as String:
            (row['setting_value'] as String?) ?? '',
    };
  }

  Future<void> upsertMany(Map<String, String> keyValues) async {
    if (keyValues.isEmpty) return;
    final rows = keyValues.entries
        .map(
          (e) => {
            'setting_key': e.key,
            'setting_value': e.value,
          },
        )
        .toList();
    await _supabase.from('settings').upsert(rows, onConflict: 'setting_key');
  }

  Future<int> triggerNotificationPurge() async {
    final result = await _supabase.rpc('admin_trigger_notification_purge');
    final map = result as Map<String, dynamic>;
    return (map['notifications_deleted'] as num? ?? 0).toInt();
  }

  Future<int> triggerServiceRequestPurge() async {
    final result = await _supabase.rpc('admin_trigger_service_request_purge');
    final map = result as Map<String, dynamic>;
    return (map['service_requests_deleted'] as num? ?? 0).toInt();
  }
}
