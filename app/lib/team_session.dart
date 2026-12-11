import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'models.dart';

/// Where this phone stands with the host.
enum AccessState {
  /// Hasn't asked yet (or was declined or removed).
  none,

  /// Asked; the host hasn't approved it yet.
  waiting,

  /// Can take and upload photos.
  approved,
}

/// This phone's access to the team, kept on the phone so the app opens
/// straight into the camera once approved (even with no network).
class TeamSession extends ChangeNotifier {
  TeamSession(this.api);

  final GalleryApi api;

  static const _tokenKey = 'team_token';
  static const _nameKey = 'team_name';
  static const _codeKey = 'team_code';
  static const _approvedKey = 'team_approved';
  static const _whatsappKey = 'team_whatsapp';
  static const _galleryKey = 'team_gallery';

  AccessState state = AccessState.none;
  String? name;
  String? code;
  String? whatsappUrl;
  String? galleryUrl;

  /// The gallery address for guests: the one the server gave, or the server in use.
  String get guestGalleryUrl => galleryUrl ?? '${api.baseUrl}/';

  Future<SharedPreferences?> _prefs() async {
    try {
      return await SharedPreferences.getInstance();
    } catch (_) {
      return null; // storage unavailable: nothing is remembered
    }
  }

  /// Reads what this phone remembers. Call once at start.
  Future<void> load() async {
    final prefs = await _prefs();
    // Older versions kept a server address and the admin PIN: not used any more.
    await prefs?.remove('server_url');
    await prefs?.remove('admin_pin');
    final token = prefs?.getString(_tokenKey);
    api.deviceToken = token;
    name = prefs?.getString(_nameKey);
    code = prefs?.getString(_codeKey);
    whatsappUrl = prefs?.getString(_whatsappKey);
    galleryUrl = prefs?.getString(_galleryKey);
    state = token == null
        ? AccessState.none
        : (prefs?.getBool(_approvedKey) ?? false)
        ? AccessState.approved
        : AccessState.waiting;
    notifyListeners();
  }

  /// Asks the host for access.
  Future<void> request(String name, String phone) async {
    final access = await api.requestAccess(name, phone);
    api.deviceToken = access.token;
    await (await _prefs())?.setString(_tokenKey, access.token ?? '');
    await _apply(access);
  }

  /// Asks the server whether the host approved this phone. Quietly keeps the
  /// last known state when the server can't be reached.
  Future<void> refresh() async {
    if (api.deviceToken == null) return;
    try {
      await _apply(await api.myAccess());
    } on ApiException catch (e) {
      if (e.notOnTeam) await forget();
    } catch (_) {
      // No network: try again later.
    }
  }

  /// Forgets this phone's access, to ask again.
  Future<void> forget() async {
    final prefs = await _prefs();
    for (final key in [
      _tokenKey,
      _nameKey,
      _codeKey,
      _approvedKey,
      _whatsappKey,
      _galleryKey,
    ]) {
      await prefs?.remove(key);
    }
    api.deviceToken = null;
    state = AccessState.none;
    name = code = whatsappUrl = galleryUrl = null;
    notifyListeners();
  }

  Future<void> _apply(TeamAccess access) async {
    name = access.name;
    code = access.code;
    whatsappUrl = access.whatsappUrl;
    galleryUrl = access.galleryUrl;
    state = access.approved ? AccessState.approved : AccessState.waiting;
    final prefs = await _prefs();
    await prefs?.setString(_nameKey, access.name);
    await prefs?.setString(_codeKey, access.code);
    await prefs?.setBool(_approvedKey, access.approved);
    if (whatsappUrl == null) {
      await prefs?.remove(_whatsappKey);
    } else {
      await prefs?.setString(_whatsappKey, whatsappUrl!);
    }
    if (galleryUrl != null) await prefs?.setString(_galleryKey, galleryUrl!);
    notifyListeners();
  }
}
