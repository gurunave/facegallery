import 'dart:convert';

import 'package:facegallery/api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fake_server.dart';

void main() {
  test('parses people and photos', () async {
    final api = fakeApi(
      persons: [
        personJson(1, name: 'Asha', photos: 3),
        personJson(2),
      ],
      photos: [
        photoJson(5, [1, 2]),
      ],
    );
    final people = await api.persons();
    expect(people.map((p) => p.displayName), ['Asha', 'Person 2']);
    expect(people.first.photoCount, 3);

    final photos = await api.photos();
    expect(photos.single.faces.map((f) => f.personId), [1, 2]);
    expect(api.url(photos.single.url), 'http://server.test/photos/5/image');
  });

  test('uploads a photo as multipart', () async {
    final requests = <http.BaseRequest>[];
    final api = fakeApi(requests: requests);
    final photo = await api.uploadPhoto([1, 2, 3], 'me.jpg');
    expect(photo.faces, hasLength(2));
    // MockClient hands over the multipart upload already encoded.
    final sent = requests.single as http.Request;
    expect(sent.headers['content-type'], startsWith('multipart/form-data'));
    expect(sent.body, contains('name="file"; filename="me.jpg"'));
  });

  test('server error detail becomes the exception message', () async {
    final api = fakeApi();
    expect(
      () => api.person(7),
      throwsA(
        isA<ApiException>().having(
          (e) => e.message,
          'message',
          'Person not found',
        ),
      ),
    );
  });

  test('trailing slash in an address is ignored', () {
    expect(
      GalleryApi(servers: ['http://x:8000/']).url('/persons'),
      'http://x:8000/persons',
    );
  });

  test("sends the phone's key with uploads", () async {
    final requests = <http.BaseRequest>[];
    final api = fakeApi(requests: requests)..deviceToken = 'secret';
    await api.uploadPhoto([1], 'a.jpg');
    expect(requests.single.headers['X-Device-Token'], 'secret');
    expect(serverImageHeaders, {'X-Device-Token': 'secret'});
    api.deviceToken = null;
    expect(serverImageHeaders, isEmpty);
  });

  test(
    'uses the internet address when the office one does not answer',
    () async {
      final hosts = <String>[];
      final api = GalleryApi(
        servers: ['http://office.test', 'https://public.test'],
        client: MockClient((r) async {
          hosts.add(r.url.host);
          if (r.url.host == 'office.test') {
            throw http.ClientException('No route to host');
          }
          if (r.url.path == '/health') {
            return http.Response('{"status":"ok"}', 200);
          }
          return http.Response('[]', 200);
        }),
      );
      expect(await api.persons(), isEmpty);
      expect(api.baseUrl, 'https://public.test');
      expect(hosts, [
        'office.test',
        'office.test',
        'public.test',
        'public.test',
      ]);
    },
  );

  test('stays on the office address while it answers', () async {
    final api = GalleryApi(
      servers: ['http://office.test', 'https://public.test'],
      client: MockClient((r) async => http.Response('{"status":"ok"}', 200)),
    );
    await api.pickServer();
    expect(api.baseUrl, 'http://office.test');
  });

  test('asking for access returns the code, key and WhatsApp link', () async {
    final api = GalleryApi(
      servers: ['http://server.test'],
      client: MockClient((r) async {
        expect(r.url.path, '/team/requests');
        expect(jsonDecode(r.body), {
          'name': 'Priya',
          'phone': '+91 98450 12345',
        });
        return http.Response(
          jsonEncode({
            'id': 3,
            'name': 'Priya',
            'status': 'waiting',
            'code': '4821',
            'whatsapp_url': 'https://wa.me/91?text=hi',
            'token': 'secret',
            'gallery_url': 'https://photos.test/',
          }),
          201,
        );
      }),
    );
    final access = await api.requestAccess('Priya', '+91 98450 12345');
    expect(access.approved, isFalse);
    expect(access.code, '4821');
    expect(access.token, 'secret');
    expect(access.whatsappUrl, 'https://wa.me/91?text=hi');
    expect(access.galleryUrl, 'https://photos.test/');
  });
}
