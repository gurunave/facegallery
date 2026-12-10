import 'dart:convert';

import 'package:http/http.dart' as http;

import 'config.dart';
import 'models.dart';

class ApiException implements Exception {
  ApiException(this.message, {this.statusCode});
  final String message;

  /// The HTTP status the server answered with, when there was an answer.
  final int? statusCode;
  @override
  String toString() => message;
}

/// Client for the facegallery server.
class GalleryApi {
  GalleryApi({String baseUrl = apiBaseUrl, http.Client? client})
    : _baseUrl = normaliseServerUrl(baseUrl),
      _client = client ?? http.Client();

  String _baseUrl;
  final http.Client _client;

  /// Address of the server, without a trailing slash.
  String get baseUrl => _baseUrl;
  set baseUrl(String value) => _baseUrl = normaliseServerUrl(value);

  /// Whether a facegallery server answers at [address] (defaults to the current one).
  Future<bool> checkServer([String? address]) async {
    final base = address == null ? _baseUrl : normaliseServerUrl(address);
    try {
      final r = await _client
          .get(Uri.parse('$base/health'))
          .timeout(const Duration(seconds: 6));
      return r.statusCode == 200 && r.body.contains('ok');
    } catch (_) {
      return false;
    }
  }

  /// Full address of a server path such as /photos/1/image.
  String url(String path) => '$baseUrl$path';

  Future<Photo> uploadPhoto(List<int> bytes, String filename) async {
    final request = http.MultipartRequest('POST', Uri.parse(url('/photos')))
      ..files.add(
        http.MultipartFile.fromBytes('file', bytes, filename: filename),
      );
    final response = await http.Response.fromStream(
      await _client.send(request),
    );
    return Photo.fromJson(_decode(response) as Map<String, dynamic>);
  }

  Future<List<Photo>> photos({int limit = 100, int offset = 0}) async {
    final data = await _get('/photos?limit=$limit&offset=$offset') as List;
    return [for (final p in data) Photo.fromJson(p as Map<String, dynamic>)];
  }

  Future<List<Person>> persons() async {
    final data = await _get('/persons') as List;
    return [for (final p in data) Person.fromJson(p as Map<String, dynamic>)];
  }

  Future<PersonDetail> person(int id) async =>
      PersonDetail.fromJson(await _get('/persons/$id') as Map<String, dynamic>);

  Future<Person> renamePerson(int id, String? name) async {
    final response = await _client.patch(
      Uri.parse(url('/persons/$id')),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'name': name}),
    );
    return Person.fromJson(_decode(response) as Map<String, dynamic>);
  }

  /// Deletes a person and every photo they are in.
  Future<void> deletePerson(int id) async {
    _decode(await _client.delete(Uri.parse(url('/persons/$id'))));
  }

  Future<void> deletePhoto(int id) async {
    _decode(await _client.delete(Uri.parse(url('/photos/$id'))));
  }

  Future<Object?> _get(String path) async =>
      _decode(await _client.get(Uri.parse(url(path))));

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
