import 'dart:convert';

import 'package:facegallery/api.dart';
import 'package:facegallery/booth/booth_page.dart';
import 'package:facegallery/main.dart';
import 'package:facegallery/screens/person_page.dart';
import 'package:facegallery/screens/photo_view_page.dart';
import 'package:facegallery/screens/settings_page.dart';
import 'package:facegallery/models.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'booth_test.dart' show FakeCamera;
import 'fake_server.dart';

/// Records requests; [routes] answers by "METHOD /path".
GalleryApi api(
  Map<String, Object? Function(http.Request r)> routes,
  List<http.Request> log, {
  String? pin,
}) {
  final client = MockClient((r) async {
    log.add(r);
    final key = '${r.method} ${r.url.path}';
    final route = routes[key];
    if (route == null) {
      return http.Response(jsonEncode({'detail': 'Not found'}), 404);
    }
    final body = route(r);
    if (body is http.Response) return body;
    return http.Response(
      body == null ? '' : jsonEncode(body),
      body == null ? 204 : 200,
      headers: {'content-type': 'application/json'},
    );
  });
  return GalleryApi(baseUrl: 'http://server.test', pin: pin, client: client);
}

Map<String, dynamic> eventJson(int id, String name, {bool active = false}) => {
  'id': id,
  'name': name,
  'created_at': '2026-12-10T10:00:00+00:00',
  'active': active,
  'photo_count': 4,
  'person_count': 2,
};

Future<void> open(WidgetTester tester, Widget page) async {
  await tester.pumpWidget(MaterialApp(home: page));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('admin PIN', () {
    test('is sent with uploads and changes', () async {
      final log = <http.Request>[];
      final a = api({'DELETE /photos/3': (_) => null}, log, pin: ' 2468 ');
      await a.deletePhoto(3);
      expect(log.single.headers['X-Admin-Pin'], '2468');
      expect(serverImageHeaders, {'X-Admin-Pin': '2468'});
      a.pin = '';
      expect(a.pin, isNull);
      expect(serverImageHeaders, isEmpty);
    });

    test('without the right PIN, the app shows what guests see', () async {
      final log = <http.Request>[];
      final a = api({
        'GET /photos': (r) => r.url.queryParameters['include_hidden'] == 'true'
            ? http.Response('{"detail":"This needs the admin PIN"}', 401)
            : [photoJson(5, [])],
      }, log);
      final photos = await a.photos();
      expect(photos.single.id, 5);
      expect(log.map((r) => r.url.queryParameters['include_hidden']), [
        'true',
        null,
      ]);
    });

    test('while the server waits out wrong PINs, the app still shows what guests see', () async {
      final a = api(
        {
          'GET /photos': (r) =>
              r.url.queryParameters['include_hidden'] == 'true'
              ? http.Response(
                  '{"detail":"Too many wrong PINs. Try again in a few minutes."}',
                  429,
                )
              : [photoJson(5, [])],
        },
        [],
        pin: '0000',
      );
      expect((await a.photos()).single.id, 5);
    });

    test('a refused change says what to do', () async {
      final a = api({
        'DELETE /photos/3': (_) => http.Response('{"detail":"x"}', 401),
      }, []);
      expect(
        () => a.deletePhoto(3),
        throwsA(
          isA<ApiException>()
              .having((e) => e.needsPin, 'needsPin', isTrue)
              .having((e) => e.message, 'message', contains('Settings')),
        ),
      );
    });
  });

  group('settings', () {
    testWidgets('lists events and starts a new one', (tester) async {
      final log = <http.Request>[];
      var events = [
        eventJson(2, 'Wedding', active: true),
        eventJson(1, 'Party'),
      ];
      final a = api({
        'GET /events': (_) => events,
        'POST /events': (r) {
          final name = (jsonDecode(r.body) as Map)['name'] as String;
          events = [eventJson(3, name, active: true), ...events];
          return events.first;
        },
      }, log);
      await open(tester, SettingsPage(api: a));
      expect(find.text('Wedding'), findsOneWidget);
      expect(
        find.textContaining('Current · 4 photos · 2 people'),
        findsOneWidget,
      );
      expect(
        find.text('http://server.test/live', findRichText: true),
        findsNothing,
      );
      expect(find.textContaining('http://server.test/live'), findsOneWidget);

      await tester.ensureVisible(find.text('Start a new event'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start a new event'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Birthday');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(
        log.where((r) => r.method == 'POST').single.body,
        '{"name":"Birthday"}',
      );
      expect(find.text('Birthday'), findsOneWidget);
    });

    testWidgets('deleting everything needs DELETE typed', (tester) async {
      final log = <http.Request>[];
      final a = api({
        'GET /events': (_) => [eventJson(1, 'Party', active: true)],
        'DELETE /data': (_) => null,
      }, log);
      await open(tester, SettingsPage(api: a));
      await tester.ensureVisible(
        find.text('Delete all events, photos and people'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete all events, photos and people'));
      await tester.pumpAndSettle();

      final button = find.widgetWithText(FilledButton, 'Delete everything');
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
      await tester.enterText(find.byType(TextField), 'delete');
      await tester.pump();
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(
        log.where((r) => r.method == 'DELETE').single.url.toString(),
        'http://server.test/data?confirm=everything',
      );
    });

    testWidgets('without the PIN, events ask for it', (tester) async {
      final a = api({
        'GET /events': (_) => http.Response('{"detail":"x"}', 401),
      }, []);
      await open(tester, SettingsPage(api: a));
      expect(find.text('Add the admin PIN to manage events'), findsOneWidget);
    });
  });

  group('photos and people', () {
    testWidgets('hide a photo from guests and show it again', (tester) async {
      final log = <http.Request>[];
      final a = api({
        'GET /persons': (_) => [personJson(1)],
        'PATCH /photos/5': (r) => {
          ...photoJson(5, [1]),
          'hidden': (jsonDecode(r.body) as Map)['hidden'],
        },
      }, log);
      final photo = Photo.fromJson(photoJson(5, [1]));
      await open(tester, PhotoViewPage(api: a, photo: photo));

      await tester.tap(find.byTooltip('Hide from guests'));
      await tester.pumpAndSettle();
      expect(find.text('Hidden from guests'), findsOneWidget);
      await tester.tap(find.byTooltip('Show to guests'));
      await tester.pumpAndSettle();
      expect(find.text('Hidden from guests'), findsNothing);
      expect(log.where((r) => r.method == 'PATCH').map((r) => r.body), [
        '{"hidden":true}',
        '{"hidden":false}',
      ]);
    });

    testWidgets('hold a face to file it under someone new', (tester) async {
      final log = <http.Request>[];
      final a = api({
        'GET /persons': (_) => [personJson(1, name: 'Asha'), personJson(2)],
        'PATCH /faces/50': (_) => photoJson(5, [3]),
      }, log);
      await open(
        tester,
        PhotoViewPage(api: a, photo: Photo.fromJson(photoJson(5, [1]))),
      );
      await tester.longPress(find.text('Asha'));
      await tester.pumpAndSettle();
      expect(find.text('Who is this?'), findsOneWidget);
      await tester.tap(find.text('Someone new'));
      await tester.pumpAndSettle();
      expect(
        log.where((r) => r.method == 'PATCH').single.body,
        '{"person_id":null}',
      );
    });

    testWidgets('merge a person split in two', (tester) async {
      final log = <http.Request>[];
      final a = api({
        'GET /persons/2': (_) => {
          ...personJson(2),
          'photos': [
            photoJson(6, [2]),
          ],
        },
        'GET /persons/1': (_) => {
          ...personJson(1, name: 'Asha', photos: 2),
          'photos': [
            photoJson(5, [1]),
            photoJson(6, [1]),
          ],
        },
        'GET /persons': (_) => [personJson(1, name: 'Asha'), personJson(2)],
        'POST /persons/2/merge': (_) => personJson(1, name: 'Asha', photos: 2),
      }, log);
      await open(tester, PersonPage(api: a, personId: 2));
      await tester.tap(find.text('Same person as…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Asha'));
      await tester.pumpAndSettle();
      expect(find.text('Put Person 2 together with Asha?'), findsOneWidget);
      await tester.tap(find.text('Merge'));
      await tester.pumpAndSettle();
      expect(log.where((r) => r.method == 'POST').single.body, '{"into":1}');
      expect(find.text('Asha'), findsOneWidget); // now on Asha's page
      expect(find.text('2 photos'), findsOneWidget);
    });

    testWidgets('hidden photos are marked in grids', (tester) async {
      final a = api({
        'GET /photos': (_) => [
          {...photoJson(5, []), 'hidden': true},
          photoJson(4, []),
        ],
      }, []);
      await tester.pumpWidget(FaceGalleryApp(api: a));
      await tester.tap(find.text('Photos'));
      await tester.pumpAndSettle();
      expect(find.text('Hidden'), findsOneWidget);
    });
  });

  group('booth countdown', () {
    testWidgets('counts down before taking the photo', (tester) async {
      SharedPreferences.setMockInitialValues({BoothPage.countdownKey: 3});
      final camera = FakeCamera();
      await tester.pumpWidget(
        MaterialApp(
          home: BoothPage(
            api: GalleryApi(baseUrl: 'http://server.test'),
            camera: camera,
            keepAwake: false,
            uploadShot: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byTooltip('3 second countdown. Tap to change'),
        findsOneWidget,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeUp);
      await tester.pump();
      expect(find.text('3'), findsOneWidget);
      expect(camera.taken, 0);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('2'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(camera.taken, 1);
      expect(find.text('1'), findsNothing);

      // The button cycles 3 s → 5 s → off.
      await tester.tap(find.byTooltip('3 second countdown. Tap to change'));
      await tester.pump();
      expect(find.text('5s'), findsOneWidget);
      await tester.tap(find.byTooltip('5 second countdown. Tap to change'));
      await tester.pump();
      expect(
        find.byTooltip('Countdown off. Tap for a 3 second countdown'),
        findsOneWidget,
      );
      expect(
        (await SharedPreferences.getInstance()).getInt(BoothPage.countdownKey),
        0,
      );
    });

    testWidgets('a missing PIN is named, and the keys type in the PIN sheet', (
      tester,
    ) async {
      final camera = FakeCamera();
      final a = GalleryApi(baseUrl: 'http://server.test');
      await tester.pumpWidget(
        MaterialApp(
          home: BoothPage(
            api: a,
            camera: camera,
            keepAwake: false,
            uploadShot: (_) async =>
                throw ApiException('needs PIN', statusCode: 401),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeUp);
      await tester.pumpAndSettle();
      expect(find.textContaining('needs the admin PIN'), findsOneWidget);

      await tester.tap(find.textContaining('needs the admin PIN'));
      await tester.pumpAndSettle();
      expect(find.text('Admin PIN'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(camera.taken, 1); // Enter went to the sheet, not the shutter
    });

    testWidgets('too many wrong PINs is named, and opens the PIN sheet', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: BoothPage(
            api: GalleryApi(baseUrl: 'http://server.test'),
            camera: FakeCamera(),
            keepAwake: false,
            uploadShot: (_) async =>
                throw ApiException('Too many wrong PINs.', statusCode: 429),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeUp);
      await tester.pumpAndSettle();
      expect(find.textContaining('too many wrong PINs'), findsOneWidget);
      await tester.tap(find.textContaining('too many wrong PINs'));
      await tester.pumpAndSettle();
      expect(find.text('Admin PIN'), findsOneWidget);
    });
  });
}
