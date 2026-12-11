import 'package:facegallery/api.dart';
import 'package:facegallery/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fake_server.dart';

void main() {
  testWidgets('shows a retry message when the server cannot be reached', (
    tester,
  ) async {
    final api = GalleryApi(
      servers: ['http://server.test'],
      client: MockClient(
        (_) async => throw http.ClientException('Connection refused'),
      ),
    );
    await tester.pumpWidget(FaceGalleryApp(session: approvedSession(api)));
    await tester.tap(find.text('People'));
    await tester.pumpAndSettle();
    expect(find.text("Can't reach the server"), findsOneWidget);
    expect(find.textContaining('internet connection'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
  });
}
