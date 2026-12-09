import 'package:shared_preferences/shared_preferences.dart';

/// Remembers the server address on this device.
class ServerSettings {
  static const _key = 'server_url';

  static Future<String?> load() async {
    try {
      return (await SharedPreferences.getInstance()).getString(_key);
    } catch (_) {
      return null; // storage unavailable: fall back to the built-in address
    }
  }

  static Future<void> save(String url) async =>
      (await SharedPreferences.getInstance()).setString(_key, url);
}
