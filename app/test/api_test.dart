import 'package:facegallery/api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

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

  test('trailing slash in base URL is ignored', () {
    expect(
      GalleryApi(baseUrl: 'http://x:8000/').url('/persons'),
      'http://x:8000/persons',
    );
  });
}
