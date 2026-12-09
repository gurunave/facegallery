import 'package:facegallery/api.dart';
import 'package:facegallery/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  testWidgets('shows a retry message when the server cannot be reached', (
    tester,
  ) async {
    final api = GalleryApi(
      baseUrl: 'http://server.test',
      client: MockClient(
        (_) async => throw http.ClientException('Connection refused'),
      ),
    );
    await tester.pumpWidget(FaceGalleryApp(api: api));
    await tester.tap(find.text('People'));
    await tester.pumpAndSettle();
    expect(find.text("Can't reach the server"), findsOneWidget);
    expect(find.textContaining('http://server.test'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
  });
}
