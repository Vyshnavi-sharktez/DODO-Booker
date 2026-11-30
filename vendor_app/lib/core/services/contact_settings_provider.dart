import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef ContactSettings = ({String? email, String? phone});

/// Streams contact_email and contact_phone from the settings table.
/// Updates in realtime whenever admin changes them.
final contactSettingsProvider = StreamProvider<ContactSettings>((ref) {
  return Supabase.instance.client
      .from('settings')
      .stream(primaryKey: ['setting_key'])
      .map((rows) {
        final map = <String, String?>{};
        for (final r in rows) {
          final key = r['setting_key'] as String?;
          final val = r['setting_value'] as String?;
          if (key != null) map[key] = val;
        }
        return (
          email: (map['contact_email']?.trim().isNotEmpty == true)
              ? map['contact_email']
              : null,
          phone: (map['contact_phone']?.trim().isNotEmpty == true)
              ? map['contact_phone']
              : null,
        );
      });
});
