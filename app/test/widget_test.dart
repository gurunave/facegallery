import 'package:facegallery/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_server.dart';

void main() {
  testWidgets('starts on Add photo with camera and gallery buttons', (
    tester,
  ) async {
    await tester.pumpWidget(
      FaceGalleryApp(session: approvedSession(fakeApi())),
    );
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
    await tester.pumpWidget(FaceGalleryApp(session: approvedSession(api)));
    await tester.tap(find.text('People'));
    await tester.pumpAndSettle();

    expect(find.text('Asha'), findsOneWidget);
    expect(find.text('2 people'), findsOneWidget);
    expect(find.text('2 photos'), findsOneWidget);
    expect(find.text('Person 2'), findsOneWidget);

    await tester.tap(find.text('Asha'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('photo-5')), findsOneWidget);
    expect(find.byKey(const ValueKey('photo-6')), findsOneWidget);
  });

  testWidgets('Photos tab shows an empty state that leads to Add photo', (
    tester,
  ) async {
    await tester.pumpWidget(
      FaceGalleryApp(session: approvedSession(fakeApi())),
    );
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
    await tester.pumpWidget(
      FaceGalleryApp(session: approvedSession(fakeApi())),
    );
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
  });

  testWidgets('people and photos are look-only for the team', (tester) async {
    final api = fakeApi(
      persons: [personJson(1, name: 'Asha')],
      personPhotos: {
        1: [
          photoJson(5, [1]),
        ],
      },
    );
    await tester.pumpWidget(FaceGalleryApp(session: approvedSession(api)));
    await tester.tap(find.text('People'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Asha'));
    await tester.pumpAndSettle();
    for (final label in [
      'Change name',
      'Add a name',
      'Delete person',
      'Same person as…',
    ]) {
      expect(find.text(label), findsNothing);
    }

    await tester.tap(find.byKey(const ValueKey('photo-5')));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Delete photo'), findsNothing);
    expect(find.byTooltip('Hide from guests'), findsNothing);
    expect(find.text('In this photo'), findsOneWidget);
  });
}
