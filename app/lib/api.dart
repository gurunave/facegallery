import 'dart:convert';

import 'package:http/http.dart' as http;

import 'config.dart';
import 'models.dart';

class ApiException implements Exception {
  ApiException(this.message, {this.statusCode});
  final String message;

  /// The HTTP status the server answered with, when there was an answer.
  final int? statusCode;

  /// The server wants the admin PIN, or a different one.
  bool get needsPin => statusCode == 401;

  /// Too many wrong PINs came from this phone's address; the server waits a
  /// few minutes before it takes any PIN again. Viewing still works.
  bool get lockedOut => statusCode == 429;

  @override
  String toString() => message;
}

/// Header with the admin PIN, also sent when loading images, so the app can
/// show photos that are hidden from guests. Kept in step by [GalleryApi.pin].
Map<String, String> serverImageHeaders = const {};

/// Client for the facegallery server.
class GalleryApi {
  GalleryApi({String baseUrl = apiBaseUrl, String? pin, http.Client? client})
    : _baseUrl = normaliseServerUrl(baseUrl),
      _client = client ?? http.Client() {
    this.pin = pin;
  }

  static const pinHeader = 'X-Admin-Pin';

  String _baseUrl;
  String? _pin;
  final http.Client _client;

  /// Address of the server, without a trailing slash.
  String get baseUrl => _baseUrl;
  set baseUrl(String value) => _baseUrl = normaliseServerUrl(value);

  /// The admin PIN, when the server has one. Uploads and changes need it.
  String? get pin => _pin;
  set pin(String? value) {
    final v = value?.trim();
    _pin = (v == null || v.isEmpty) ? null : v;
    serverImageHeaders = _headers();
  }

  Map<String, String> _headers([Map<String, String> extra = const {}]) => {
    pinHeader: ?_pin,
    ...extra,
  };

  /// Whether a facegallery server answers at [address] (defaults to the current one).
  Future<bool> checkServer([String? address]) async =>
      (await serverStatus(address)) != null;

  /// The server's status, or null when nothing answers at [address].
  Future<ServerStatus?> serverStatus([String? address]) async {
    final base = address == null ? _baseUrl : normaliseServerUrl(address);
    try {
      final r = await _client
          .get(Uri.parse('$base/health'))
          .timeout(const Duration(seconds: 6));
      if (r.statusCode != 200 || !r.body.contains('ok')) return null;
      final j = jsonDecode(r.body) as Map<String, dynamic>;
      return ServerStatus(pinRequired: j['pin_required'] == true);
    } catch (_) {
      return null;
    }
  }

  /// Whether [pin] (defaults to the saved one) is right. Throws when the server can't be reached.
  Future<bool> checkPin([String? pin, String? address]) async {
    final p = (pin ?? _pin ?? '').trim();
    final base = address == null ? _baseUrl : normaliseServerUrl(address);
    final r = await _client
        .get(
          Uri.parse('$base/admin'),
          headers: p.isEmpty ? const {} : {pinHeader: p},
        )
        .timeout(const Duration(seconds: 6));
    if (r.statusCode == 204) return true;
    if (r.statusCode == 401) return false;
    _decode(r); // throws with the server's message (e.g. too many tries)
    return false;
  }

  /// Full address of a server path such as /photos/1/image.
  String url(String path) => '$baseUrl$path';

  Future<Photo> uploadPhoto(List<int> bytes, String filename) async {
    final request = http.MultipartRequest('POST', Uri.parse(url('/photos')))
      ..headers.addAll(_headers())
      ..files.add(
        http.MultipartFile.fromBytes('file', bytes, filename: filename),
      );
    final response = await http.Response.fromStream(
      await _client.send(request),
    );
    return Photo.fromJson(_decode(response) as Map<String, dynamic>);
  }

  // ---- photos and people --------------------------------------------------
  // The app is for organisers, so it asks for hidden photos too. Without the
  // right PIN the server refuses that, and the app shows what guests see.

  Future<List<Photo>> photos({int limit = 100, int offset = 0}) async {
    final data = await _getAll('/photos?limit=$limit&offset=$offset') as List;
    return [for (final p in data) Photo.fromJson(p as Map<String, dynamic>)];
  }

  Future<List<Person>> persons() async {
    final data = await _getAll('/persons') as List;
    return [for (final p in data) Person.fromJson(p as Map<String, dynamic>)];
  }

  Future<PersonDetail> person(int id) async => PersonDetail.fromJson(
    await _getAll('/persons/$id') as Map<String, dynamic>,
  );

  Future<Person> renamePerson(int id, String? name) async => Person.fromJson(
    await _send('PATCH', '/persons/$id', {'name': name})
        as Map<String, dynamic>,
  );

  /// Deletes a person and every photo they are in.
  Future<void> deletePerson(int id) => _send('DELETE', '/persons/$id');

  /// Moves all of [id]'s faces to [into]; returns the person who remains.
  Future<Person> mergePerson(int id, {required int into}) async =>
      Person.fromJson(
        await _send('POST', '/persons/$id/merge', {'into': into})
            as Map<String, dynamic>,
      );

  /// Files a face under [personId], or under someone new when null.
  Future<Photo> moveFace(int faceId, int? personId) async => Photo.fromJson(
    await _send('PATCH', '/faces/$faceId', {'person_id': personId})
        as Map<String, dynamic>,
  );

  Future<void> deletePhoto(int id) => _send('DELETE', '/photos/$id');

  /// Hides a photo from the gallery (or shows it again).
  Future<Photo> setHidden(int id, bool hidden) async => Photo.fromJson(
    await _send('PATCH', '/photos/$id', {'hidden': hidden})
        as Map<String, dynamic>,
  );

  // ---- events -------------------------------------------------------------

  Future<List<Event>> events() async {
    final data = await _send('GET', '/events') as List;
    return [for (final e in data) Event.fromJson(e as Map<String, dynamic>)];
  }

  /// Starts a new event; new photos go to it from now on.
  Future<Event> createEvent(String name) async => Event.fromJson(
    await _send('POST', '/events', {'name': name}) as Map<String, dynamic>,
  );

  Future<Event> updateEvent(int id, {String? name, bool? active}) async =>
      Event.fromJson(
        await _send('PATCH', '/events/$id', {'name': ?name, 'active': ?active})
            as Map<String, dynamic>,
      );

  /// Deletes an event with all its photos and people.
  Future<void> deleteEvent(int id) => _send('DELETE', '/events/$id');

  /// Deletes every event, photo and person on the server.
  /// Tells the live screen the booth is about to take a photo, so it can
  /// count down with it ([seconds] 0 just shows "Smile!").
  Future<void> liveCountdown(int seconds) =>
      _send('POST', '/live/countdown', {'seconds': seconds});

  Future<void> deleteEverything() =>
      _send('DELETE', '/data?confirm=everything');

  // ---- plumbing -----------------------------------------------------------

  /// GET with hidden photos included, falling back to what guests see when
  /// the server wants a PIN the app doesn't have (or is waiting out wrong ones).
  Future<Object?> _getAll(String path) async {
    final sep = path.contains('?') ? '&' : '?';
    try {
      return await _send('GET', '$path${sep}include_hidden=true');
    } on ApiException catch (e) {
      if (!e.needsPin && !e.lockedOut) rethrow;
      return _send('GET', path);
    }
  }

  Future<Object?> _send(String method, String path, [Object? body]) async {
    final request = http.Request(method, Uri.parse(url(path)))
      ..headers.addAll(
        _headers(body == null ? {} : {'Content-Type': 'application/json'}),
      );
    if (body != null) request.body = jsonEncode(body);
    return _decode(await http.Response.fromStream(await _client.send(request)));
  }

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
    if (response.statusCode == 401) {
      message = _pin == null
          ? 'The server needs the admin PIN. Add it in Settings.'
          : "The admin PIN isn't right. Check it in Settings.";
    }
    throw ApiException(message, statusCode: response.statusCode);
  }
}

class ServerStatus {
  const ServerStatus({required this.pinRequired});
  final bool pinRequired;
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
