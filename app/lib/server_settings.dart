import 'package:shared_preferences/shared_preferences.dart';

/// Remembers the server address and admin PIN on this device.
class ServerSettings {
  static const _key = 'server_url';
  static const _pinKey = 'admin_pin';

  static Future<String?> load() => _read(_key);
  static Future<String?> loadPin() => _read(_pinKey);

  static Future<String?> _read(String key) async {
    try {
      return (await SharedPreferences.getInstance()).getString(key);
    } catch (_) {
      return null; // storage unavailable: fall back to the defaults
    }
  }

  static Future<void> save(String url) async =>
      (await SharedPreferences.getInstance()).setString(_key, url);

  static Future<void> savePin(String? pin) async {
    final prefs = await SharedPreferences.getInstance();
    if (pin == null || pin.isEmpty) {
      await prefs.remove(_pinKey);
    } else {
      await prefs.setString(_pinKey, pin);
    }
  }
}
