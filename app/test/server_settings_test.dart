import 'package:facegallery/api.dart';
import 'package:facegallery/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('server addresses are tidied', () {
    expect(
      normaliseServerUrl(' 192.168.1.10:8000/ '),
      'http://192.168.1.10:8000',
    );
    expect(
      normaliseServerUrl('https://photos.example.com'),
      'https://photos.example.com',
    );
    expect(normaliseServerUrl(''), '');
  });

  testWidgets('server address can be checked and saved from Add photo', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final requested = <Uri>[];
    final api = GalleryApi(
      baseUrl: 'http://localhost:8000',
      client: MockClient((r) async {
        requested.add(r.url);
        return r.url.host == '192.168.1.10'
            ? http.Response('{"status":"ok"}', 200)
            : http.Response('', 404);
      }),
    );
    await tester.pumpWidget(FaceGalleryApp(api: api));
    await tester.tap(find.byTooltip('Server address'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '192.168.1.10:8000');
    await tester.tap(find.text('Check connection'));
    await tester.pumpAndSettle();
    expect(find.text('Connected to the server.'), findsOneWidget);
    expect(requested.last.toString(), 'http://192.168.1.10:8000/health');

    await tester.tap(find.text('Save address'));
    await tester.pumpAndSettle();
    expect(api.baseUrl, 'http://192.168.1.10:8000');
    expect(
      (await SharedPreferences.getInstance()).getString('server_url'),
      'http://192.168.1.10:8000',
    );
  });

  testWidgets('an unreachable server offers to change the address', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final api = GalleryApi(
      baseUrl: 'http://server.test',
      client: MockClient(
        (_) async => throw http.ClientException('Connection refused'),
      ),
    );
    await tester.pumpWidget(FaceGalleryApp(api: api));
    await tester.tap(find.text('People'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Change server address'));
    await tester.pumpAndSettle();
    expect(find.text('Server address'), findsWidgets);

    await tester.tap(find.text('Check connection'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No answer from that address'), findsOneWidget);
  });
}
