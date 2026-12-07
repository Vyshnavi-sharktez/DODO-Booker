import 'package:package_info_plus/package_info_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class UpdateCheckService {
  static Future<bool> isUpdateRequired() async {
    try {
      final info = await PackageInfo.fromPlatform();
      final current = info.version; // e.g. "2.3.13"

      final rows = await Supabase.instance.client
          .from('settings')
          .select('value')
          .eq('key', 'customer_min_version')
          .maybeSingle();

      final minVersion = (rows?['value'] as String?) ?? '1.0.0';
      return _isOlderThan(current, minVersion);
    } catch (_) {
      return false;
    }
  }

  static bool _isOlderThan(String current, String minimum) {
    final c = _parse(current);
    final m = _parse(minimum);
    for (int i = 0; i < 3; i++) {
      if (c[i] < m[i]) return true;
      if (c[i] > m[i]) return false;
    }
    return false;
  }

  static List<int> _parse(String version) {
    final parts = version.split('.');
    return List.generate(3, (i) => i < parts.length ? (int.tryParse(parts[i]) ?? 0) : 0);
  }
}
