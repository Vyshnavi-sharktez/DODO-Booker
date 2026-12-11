import 'package:audioplayers/audioplayers.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class AlarmSoundService {
  static AudioPlayer? _player;

  // Returns the configured sound name from app settings (default: 'bell').
  static Future<String> fetchSoundName() async {
    try {
      final row = await Supabase.instance.client
          .from('settings')
          .select('setting_value')
          .eq('setting_key', 'instahelp_timer_alarm_sound')
          .maybeSingle();
      final v = row?['setting_value'] as String?;
      if (v != null && v.isNotEmpty) return v;
    } catch (_) {}
    return 'bell';
  }

  static Future<String> _fetchCustomUrl() async {
    try {
      final row = await Supabase.instance.client
          .from('settings')
          .select('setting_value')
          .eq('setting_key', 'instahelp_timer_alarm_sound_custom_url')
          .maybeSingle();
      return (row?['setting_value'] as String?) ?? '';
    } catch (_) {
      return '';
    }
  }

  // Plays the given sound on a loop.
  // 'custom' streams from the admin-uploaded URL; others play bundled assets.
  static Future<void> play(String soundName) async {
    await stop();
    try {
      _player = AudioPlayer();
      await _player!.setReleaseMode(ReleaseMode.loop);

      if (soundName == 'custom') {
        final url = await _fetchCustomUrl();
        if (url.isNotEmpty) {
          await _player!.play(UrlSource(url));
        } else {
          await _player!.play(AssetSource('sounds/bell.wav'));
        }
      } else {
        await _player!.play(AssetSource('sounds/$soundName.wav'));
      }
    } catch (_) {
      _player?.dispose();
      _player = null;
    }
  }

  static Future<void> stop() async {
    try {
      await _player?.stop();
    } catch (_) {}
    _player?.dispose();
    _player = null;
  }

  static bool get isPlaying => _player != null;
}
