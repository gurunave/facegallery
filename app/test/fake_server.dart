import 'dart:convert';

import 'package:facegallery/api.dart';
import 'package:facegallery/team_session.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, dynamic> photoJson(int id, List<int> personIds) => {
  'id': id,
  'url': '/photos/$id/image',
  'width': 400,
  'height': 300,
  'created_at': '2026-12-09T10:00:00+00:00',
  'faces': [
    for (final (i, p) in personIds.indexed)
      {
        'id': id * 10 + i,
        'person_id': p,
        'bbox': [1, 2, 3, 4],
        'score': 0.9,
        'thumb_url': '/faces/${id * 10 + i}/thumb',
      },
  ],
};

Map<String, dynamic> personJson(int id, {String? name, int photos = 1}) => {
  'id': id,
  'name': name,
  'face_count': photos,
  'photo_count': photos,
  'cover_url': '/faces/$id/thumb',
};

/// A GalleryApi backed by an in-memory fake of the server; records requests.
GalleryApi fakeApi({
  List<Map<String, dynamic>> persons = const [],
  List<Map<String, dynamic>> photos = const [],
  Map<int, List<Map<String, dynamic>>> personPhotos = const {},
  List<http.BaseRequest>? requests,
}) {
  final client = MockClient((request) async {
    requests?.add(request);
    final path = request.url.path;
    http.Response json(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );

    if (request.method == 'GET' && path == '/persons') return json(persons);
    if (request.method == 'GET' && path == '/photos') return json(photos);
    final m = RegExp(r'^/persons/(\d+)$').firstMatch(path);
    if (m != null) {
      final id = int.parse(m.group(1)!);
      final person = persons.where((p) => p['id'] == id).firstOrNull;
      if (person == null) return json({'detail': 'Person not found'}, 404);
      if (request.method == 'DELETE') return http.Response('', 204);
      if (request.method == 'PATCH') {
        final name = (jsonDecode(request.body) as Map)['name'];
        return json({...person, 'name': name});
      }
      return json({...person, 'photos': personPhotos[id] ?? []});
    }
    if (request.method == 'PATCH' && RegExp(r'^/photos/\d+$').hasMatch(path)) {
      return json(photoJson(99, [1, 2]));
    }
    if (request.method == 'POST' && path == '/photos') {
      return json(photoJson(99, [1, 2]), 201);
    }
    return json({'detail': 'Not found'}, 404);
  });
  return GalleryApi(servers: ['http://server.test'], client: client);
}

/// A phone the host has approved, as the app has it after starting.
TeamSession approvedSession(GalleryApi api, {String name = 'Priya'}) =>
    TeamSession(api)
      ..state = AccessState.approved
      ..name = name;
