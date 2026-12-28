import 'dart:convert';

import 'package:http/http.dart' as http;

import 'config.dart';
import 'models.dart';

class ApiException implements Exception {
  ApiException(this.message, {this.statusCode});
  final String message;

  /// The HTTP status the server answered with, when there was an answer.
  final int? statusCode;

  /// This phone has no access: never asked, or the host declined or removed it.
  bool get notOnTeam => statusCode == 401;

  /// This phone asked for access and the host hasn't approved it yet.
  bool get waitingForApproval => statusCode == 403;

  /// The server is refusing for a while (too many requests from this network).
  bool get lockedOut => statusCode == 429;

  @override
  String toString() => message;
}

/// The phone's key, also sent when loading images. Kept in step by
/// [GalleryApi.deviceToken].
Map<String, String> serverImageHeaders = const {};

/// Client for the facegallery server.
///
/// The server's addresses are built in ([serverAddresses]): the office network
/// first, the public address when that doesn't answer. Requests that can't
/// reach the server try the other address once.
class GalleryApi {
  GalleryApi({List<String>? servers, String? deviceToken, http.Client? client})
    : servers = [
        for (final s in servers ?? serverAddresses) normaliseServerUrl(s),
      ],
      _client = client ?? http.Client() {
    _baseUrl = this.servers.first;
    this.deviceToken = deviceToken;
  }

  static const deviceHeader = 'X-Device-Token';

  /// The addresses to try, best first.
  final List<String> servers;
  late String _baseUrl;
  String? _token;
  final http.Client _client;

  /// Address of the server in use, without a trailing slash.
  String get baseUrl => _baseUrl;

  /// This phone's key, given by the server when it asked for access.
  String? get deviceToken => _token;
  set deviceToken(String? value) {
    final v = value?.trim();
    _token = (v == null || v.isEmpty) ? null : v;
    serverImageHeaders = _headers();
  }

  Map<String, String> _headers([Map<String, String> extra = const {}]) => {
    deviceHeader: ?_token,
    ...extra,
  };

  /// Whether a facegallery server answers at [address].
  Future<bool> checkServer(String address, {Duration? timeout}) async {
    try {
      final r = await _client
          .get(Uri.parse('${normaliseServerUrl(address)}/health'))
          .timeout(timeout ?? const Duration(seconds: 6));
      return r.statusCode == 200 && r.body.contains('ok');
    } catch (_) {
      return false;
    }
  }

  /// Uses the first address that answers (the office network answers within a
  /// couple of seconds when the phone is on it). Keeps the current one when
  /// none answers.
  Future<void> pickServer() async {
    for (final (i, address) in servers.indexed) {
      final last = i == servers.length - 1;
      if (await checkServer(
        address,
        timeout: Duration(seconds: last ? 8 : 2),
      )) {
        _baseUrl = address;
        return;
      }
    }
  }

  /// Runs [call]; when the server can't be reached, picks another address and
  /// tries once more.
  Future<T> _reaching<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on ApiException {
      rethrow;
    } catch (_) {
      if (servers.length < 2) rethrow;
      final before = _baseUrl;
      await pickServer();
      if (_baseUrl == before) rethrow;
      return call();
    }
  }

  // ---- team access ------------------------------------------------------------

  /// Asks the host for access. The answer carries this phone's key: keep it.
  Future<TeamAccess> requestAccess(String name, String phone) async =>
      TeamAccess.fromJson(
        await _send('POST', '/team/requests', {'name': name, 'phone': phone})
            as Map<String, dynamic>,
      );

  /// Whether the host approved this phone. Throws [ApiException.notOnTeam]
  /// when the request was declined or the phone removed.
  Future<TeamAccess> myAccess() async => TeamAccess.fromJson(
    await _send('GET', '/team/me') as Map<String, dynamic>,
  );

  /// Full address of a server path such as /photos/1/image.
  String url(String path) => '$baseUrl$path';

  Future<Photo> uploadPhoto(List<int> bytes, String filename) =>
      _reaching(() async {
        final request = http.MultipartRequest('POST', Uri.parse(url('/photos')))
          ..headers.addAll(_headers())
          ..files.add(
            http.MultipartFile.fromBytes('file', bytes, filename: filename),
          );
        final response = await http.Response.fromStream(
          await _client.send(request).timeout(const Duration(seconds: 60)),
        );
        return Photo.fromJson(_decode(response) as Map<String, dynamic>);
      });

  // ---- photos and people (what guests see) -------------------------------------

  Future<List<Photo>> photos({int limit = 100, int offset = 0}) async {
    final data =
        await _send('GET', '/photos?limit=$limit&offset=$offset') as List;
    return [for (final p in data) Photo.fromJson(p as Map<String, dynamic>)];
  }

  Future<List<Person>> persons() async {
    final data = await _send('GET', '/persons') as List;
    return [for (final p in data) Person.fromJson(p as Map<String, dynamic>)];
  }

  Future<PersonDetail> person(int id) async => PersonDetail.fromJson(
    await _send('GET', '/persons/$id') as Map<String, dynamic>,
  );

  /// Stars a photo this phone uploaded, or takes it off the gallery
  /// ([hidden]) and puts it back. The server refuses for other phones' photos.
  Future<void> updatePhoto(int id, {bool? starred, bool? hidden}) =>
      _send('PATCH', '/photos/$id', {'starred': ?starred, 'hidden': ?hidden});

  /// Tells the live screen the booth is about to take a photo, so it can
  /// count down with it ([seconds] 0 just shows "Smile!").
  Future<void> liveCountdown(int seconds) =>
      _send('POST', '/live/countdown', {'seconds': seconds});

  // ---- plumbing -----------------------------------------------------------

  Future<Object?> _send(String method, String path, [Object? body]) =>
      _reaching(() async {
        final request = http.Request(method, Uri.parse(url(path)))
          ..headers.addAll(
            _headers(body == null ? {} : {'Content-Type': 'application/json'}),
          );
        if (body != null) request.body = jsonEncode(body);
        return _decode(
          await http.Response.fromStream(
            await _client.send(request).timeout(const Duration(seconds: 20)),
          ),
        );
      });

  Object? _decode(http.Response response) {
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return response.body.isEmpty ? null : jsonDecode(response.body);
    }
    var message = 'Server error ${response.statusCode}';
    try {
      final detail =
          (jsonDecode(response.body) as Map<String, dynamic>)['detail'];
      if (detail is String) message = detail;
    } catch (_) {}
    throw ApiException(message, statusCode: response.statusCode);
  }
}

/// Trims the address, adds http:// when no scheme is given and drops a trailing slash.
String normaliseServerUrl(String value) {
  var v = value.trim();
  if (v.isEmpty) return v;
  if (!v.contains('://')) v = 'http://$v';
  while (v.endsWith('/')) {
    v = v.substring(0, v.length - 1);
  }
  return v;
}
