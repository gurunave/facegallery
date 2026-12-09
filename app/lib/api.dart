import 'dart:convert';

import 'package:http/http.dart' as http;

import 'config.dart';
import 'models.dart';

class ApiException implements Exception {
  ApiException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Client for the facegallery server.
class GalleryApi {
  GalleryApi({String baseUrl = apiBaseUrl, http.Client? client})
    : baseUrl = baseUrl.endsWith('/')
          ? baseUrl.substring(0, baseUrl.length - 1)
          : baseUrl,
      _client = client ?? http.Client();

  final String baseUrl;
  final http.Client _client;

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
    throw ApiException(message);
  }
}
