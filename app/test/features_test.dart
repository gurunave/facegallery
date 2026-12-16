import 'dart:convert';

import 'package:facegallery/api.dart';
import 'package:facegallery/booth/booth_page.dart';
import 'package:facegallery/main.dart';
import 'package:facegallery/screens/settings_page.dart';
import 'package:facegallery/team_session.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'booth_test.dart' show FakeCamera;
import 'fake_server.dart';

/// A fake server for team access. [status] is what /team/me answers:
/// 'waiting', 'approved' or 'removed'.
class TeamServer {
  String status = 'waiting';
  String? whatsapp;
  final log = <http.Request>[];

  Map<String, Object?> access({String? token}) => {
    'id': 3,
    'name': 'Priya',
    'status': status,
    'code': '4821',
    'whatsapp_url': whatsapp,
    'token': token,
    'gallery_url': 'https://photos.test/',
  };

  GalleryApi api() => GalleryApi(
    servers: ['http://server.test'],
    client: MockClient((r) async {
      log.add(r);
      http.Response json(Object? body, [int code = 200]) => http.Response(
        jsonEncode(body),
        code,
        headers: {'content-type': 'application/json'},
      );
      switch ('${r.method} ${r.url.path}') {
        case 'POST /team/requests':
          return json(access(token: 'secret'), 201);
        case 'GET /team/me':
          if (status == 'removed') {
            return json({
              'detail': "This phone isn't on the team any more.",
            }, 401);
          }
          return json(access());
        case 'GET /persons' || 'GET /photos':
          return json([]);
      }
      return json({'detail': 'Not found'}, 404);
    }),
  );
}

Future<TeamSession> startApp(WidgetTester tester, GalleryApi api) async {
  final session = TeamSession(api);
  await session.load();
  await tester.pumpWidget(FaceGalleryApp(session: session));
  await tester.pumpAndSettle();
  return session;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('team access', () {
    testWidgets('a new phone asks the host, waits, then gets the camera', (
      tester,
    ) async {
      final server = TeamServer();
      final session = await startApp(tester, server.api());
      expect(find.text('Join the photo team'), findsOneWidget);
      expect(find.text('Take photo'), findsNothing);

      // Both fields are needed.
      await tester.tap(find.text('Ask the host'));
      await tester.pumpAndSettle();
      expect(find.text('Please type your name'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Your name'),
        'Priya',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Your WhatsApp number'),
        '+91 98450 12345',
      );
      await tester.tap(find.text('Ask the host'));
      await tester.pumpAndSettle();

      expect(find.text('Waiting for the host'), findsOneWidget);
      expect(find.text('4821'), findsOneWidget);
      expect(
        find.text('Send on WhatsApp'),
        findsNothing,
      ); // host has no number set
      expect(session.api.deviceToken, 'secret');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('team_token'), 'secret');

      await tester.tap(find.text('Check now'));
      await tester.pumpAndSettle();
      expect(find.text("Not yet. The host hasn't said yes."), findsOneWidget);

      server.status = 'approved';
      await tester.tap(find.text('Check now'));
      await tester.pumpAndSettle();
      expect(find.text('Take photo'), findsOneWidget);
      expect(prefs.getBool('team_approved'), isTrue);
      expect(
        server.log
            .where((r) => r.url.path == '/team/me')
            .last
            .headers['X-Device-Token'],
        'secret',
      );
    });

    testWidgets('offers WhatsApp once the host has set a number', (
      tester,
    ) async {
      final server = TeamServer()..whatsapp = 'https://wa.me/91?text=hi';
      SharedPreferences.setMockInitialValues({
        'team_token': 'secret',
        'team_name': 'Priya',
        'team_code': '4821',
        'team_whatsapp': 'https://wa.me/91?text=hi',
      });
      await startApp(tester, server.api());
      expect(find.text('Waiting for the host'), findsOneWidget);
      expect(find.text('Send on WhatsApp'), findsOneWidget);
      await tester.pumpWidget(
        const SizedBox(),
      ); // stop the waiting page's timer
    });

    testWidgets(
      'an approved phone opens straight into the camera, even offline',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'team_token': 'secret',
          'team_name': 'Priya',
          'team_approved': true,
          'admin_pin': '2468', // from an older version: forgotten
        });
        final api = GalleryApi(
          servers: ['http://server.test'],
          client: MockClient(
            (_) async => throw http.ClientException('offline'),
          ),
        );
        final session = await startApp(tester, api);
        expect(find.text('Take photo'), findsOneWidget);
        await session.refresh(); // no network: stays approved
        await tester.pumpAndSettle();
        expect(find.text('Take photo'), findsOneWidget);
        expect(
          (await SharedPreferences.getInstance()).getString('admin_pin'),
          isNull,
        );
      },
    );

    testWidgets('a removed phone goes back to asking, even from the booth', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'team_token': 'secret',
        'team_name': 'Priya',
        'team_approved': true,
      });
      final server = TeamServer()..status = 'removed';
      final session = await startApp(tester, server.api());
      Navigator.of(
        tester.element(find.text('Take photo')),
      ).push(MaterialPageRoute<void>(builder: (_) => const Text('Some page')));
      await tester.pumpAndSettle();
      expect(find.text('Some page'), findsOneWidget);

      await session.refresh();
      await tester.pumpAndSettle();
      expect(find.text('Some page'), findsNothing);
      expect(find.text('Join the photo team'), findsOneWidget);
      expect(
        (await SharedPreferences.getInstance()).getString('team_token'),
        isNull,
      );
    });
  });

  group('settings', () {
    testWidgets('shows this phone and the guest screens, and can leave', (
      tester,
    ) async {
      final session = approvedSession(TeamServer().api())
        ..galleryUrl = 'https://photos.test/';
      await tester.pumpWidget(
        MaterialApp(home: SettingsPage(session: session)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Priya'), findsOneWidget);
      expect(find.textContaining('https://photos.test/live'), findsOneWidget);
      // The host's admin page is one tap away, behind the PIN.
      expect(find.text('Admin'), findsOneWidget);
      expect(find.textContaining('admin PIN every time'), findsOneWidget);
      // Nothing else for the host: no events, PIN or deleting.
      for (final text in [
        'Events',
        'Server address and PIN',
        'Delete everything',
      ]) {
        expect(find.text(text), findsNothing);
      }

      await tester.tap(find.text('Take this phone off the team'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Take it off'));
      await tester.pumpAndSettle();
      expect(session.state, AccessState.none);
    });
  });

  group('booth', () {
    testWidgets('counts down before taking the photo', (tester) async {
      SharedPreferences.setMockInitialValues({BoothPage.countdownKey: 3});
      final camera = FakeCamera();
      await tester.pumpWidget(
        MaterialApp(
          home: BoothPage(
            session: approvedSession(
              GalleryApi(servers: ['http://server.test']),
            ),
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

    testWidgets('the QR code points guests at the gallery address', (
      tester,
    ) async {
      final session = approvedSession(
        GalleryApi(servers: ['http://192.168.41.226']),
      )..galleryUrl = 'https://photos.test/';
      await tester.pumpWidget(
        MaterialApp(
          home: BoothPage(
            session: session,
            camera: FakeCamera(),
            keepAwake: false,
            uploadShot: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.bySemanticsLabel(
          'Scan to see your photos at https://photos.test/',
        ),
        findsOneWidget,
      );
    });

    testWidgets('a removed phone is named, and tapping asks the server again', (
      tester,
    ) async {
      final server = TeamServer()..status = 'removed';
      final session = approvedSession(server.api())..api.deviceToken = 'secret';
      await tester.pumpWidget(
        MaterialApp(
          home: BoothPage(
            session: session,
            camera: FakeCamera(),
            keepAwake: false,
            uploadShot: (_) async =>
                throw ApiException('Not on the team', statusCode: 401),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeUp);
      await tester.pumpAndSettle();
      expect(find.textContaining('removed this phone'), findsOneWidget);

      await tester.tap(find.textContaining('removed this phone'));
      await tester.pumpAndSettle();
      expect(session.state, AccessState.none);
    });
  });
}
