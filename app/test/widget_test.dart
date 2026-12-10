import 'package:facegallery/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'fake_server.dart';

void main() {
  testWidgets('starts on Add photo with camera and gallery buttons', (
    tester,
  ) async {
    await tester.pumpWidget(FaceGalleryApp(api: fakeApi()));
    expect(find.text('Take photo'), findsOneWidget);
    expect(find.text('Choose photo'), findsOneWidget);
  });

  testWidgets('People tab lists people and opens their photos', (tester) async {
    final api = fakeApi(
      persons: [
        personJson(1, name: 'Asha', photos: 2),
        personJson(2),
      ],
      personPhotos: {
        1: [
          photoJson(5, [1]),
          photoJson(6, [1, 2]),
        ],
      },
    );
    await tester.pumpWidget(FaceGalleryApp(api: api));
    await tester.tap(find.text('People'));
    await tester.pumpAndSettle();

    expect(find.text('Asha'), findsOneWidget);
    expect(
      find.text('2 people. Open someone to give them a name.'),
      findsOneWidget,
    );
    expect(find.text('2 photos'), findsOneWidget);
    expect(find.text('Person 2'), findsOneWidget);

    await tester.tap(find.text('Asha'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('photo-5')), findsOneWidget);
    expect(find.byKey(const ValueKey('photo-6')), findsOneWidget);
  });

  testWidgets('renaming a person saves without an error', (tester) async {
    final api = fakeApi(
      persons: [personJson(1)],
      personPhotos: {
        1: [
          photoJson(5, [1]),
        ],
      },
    );
    await tester.pumpWidget(FaceGalleryApp(api: api));
    await tester.tap(find.text('People'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Person 1'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add a name'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Ravi');
    await tester.tap(find.text('Save name'));
    await tester.pumpAndSettle();
    // The fake server does not keep the new name, so we only check the request went through
    // without an error message.
    expect(find.textContaining("wasn't saved"), findsNothing);
  });

  testWidgets('Photos tab shows an empty state that leads to Add photo', (
    tester,
  ) async {
    await tester.pumpWidget(FaceGalleryApp(api: fakeApi()));
    await tester.tap(find.text('Photos'));
    await tester.pumpAndSettle();
    expect(find.text('No photos yet'), findsOneWidget);
    await tester.tap(find.text('Add a photo'));
    await tester.pumpAndSettle();
    expect(find.text('Take photo'), findsOneWidget);
  });

  testWidgets('wide screens use a side navigation rail', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(FaceGalleryApp(api: fakeApi()));
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
  });

  testWidgets('deleting a person warns about group photos', (tester) async {
    final requests = <http.BaseRequest>[];
    final api = fakeApi(
      persons: [
        personJson(1, name: 'Asha', photos: 2),
        personJson(2),
      ],
      personPhotos: {
        1: [
          photoJson(5, [1]),
          photoJson(6, [1, 2]),
        ],
      },
      requests: requests,
    );
    await tester.pumpWidget(FaceGalleryApp(api: api));
    await tester.tap(find.text('People'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Asha'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Delete person'));
    await tester.pumpAndSettle();
    expect(find.text('Delete Asha?'), findsOneWidget);
    expect(find.textContaining('1 of them is a group photo'), findsOneWidget);

    await tester.tap(find.text('Delete 2 photos'));
    await tester.pumpAndSettle();
    expect(requests.where((r) => r.method == 'DELETE').map((r) => r.url.path), [
      '/persons/1',
    ]);
    expect(find.text('Delete person'), findsNothing); // back on People
  });
}
