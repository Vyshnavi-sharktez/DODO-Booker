import 'package:package_info_plus/package_info_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class UpdateCheckService {
  static Future<bool> isUpdateRequired() async {
    try {
      final info = await PackageInfo.fromPlatform();
      final current = info.version;

      final row = await Supabase.instance.client
          .from('settings')
          .select('value')
          .eq('key', 'vendor_min_version')
          .maybeSingle();

      final minVersion = (row?['value'] as String?) ?? '1.0.0';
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
