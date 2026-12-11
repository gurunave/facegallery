import 'dart:async';

import 'package:facegallery/api.dart';
import 'package:facegallery/booth/booth_camera.dart';
import 'package:facegallery/booth/booth_page.dart';
import 'package:facegallery/booth/shutter.dart';
import 'package:facegallery/booth/upload_queue.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_server.dart';

KeyDownEvent down(LogicalKeyboardKey key) => KeyDownEvent(
  physicalKey: PhysicalKeyboardKey.audioVolumeUp,
  logicalKey: key,
  timeStamp: Duration.zero,
);

KeyUpEvent up(LogicalKeyboardKey key) => KeyUpEvent(
  physicalKey: PhysicalKeyboardKey.audioVolumeUp,
  logicalKey: key,
  timeStamp: Duration.zero,
);

class FakeCamera implements BoothCamera {
  int opened = 0;
  int taken = 0;
  bool? front;
  Completer<void>? holdShot;

  @override
  bool get canSwitch => true;

  @override
  Future<void> open({required bool front}) async {
    opened++;
    this.front = front;
  }

  @override
  Future<void> close() async {}

  @override
  Future<String> takePhoto() async {
    await holdShot?.future;
    taken++;
    return '/nowhere/shot-$taken.jpg';
  }

  @override
  Widget preview() => const ColoredBox(color: Color(0xFF335544));
}

void main() {
  group('held orientation', () {
    const g = 9.8;
    const up = DeviceOrientation.portraitUp;

    test('reads the four ways a phone can be held', () {
      expect(orientationFromGravity(0, g, DeviceOrientation.landscapeLeft), up);
      expect(orientationFromGravity(g, 0, up), DeviceOrientation.landscapeLeft);
      expect(
        orientationFromGravity(-g, 0, up),
        DeviceOrientation.landscapeRight,
      );
      expect(orientationFromGravity(0, -g, up), DeviceOrientation.portraitDown);
    });

    test('a slight tilt still counts', () {
      expect(
        orientationFromGravity(-8.5, 2.5, up),
        DeviceOrientation.landscapeRight,
      );
    });

    test('keeps the last answer when flat or halfway', () {
      const left = DeviceOrientation.landscapeLeft;
      expect(orientationFromGravity(0.5, 1, left), left); // lying on a table
      expect(orientationFromGravity(6.9, 6.9, left), left); // at 45°
    });
  });

  group('shutter keys', () {
    test('volume, enter and camera keys press the shutter', () {
      var now = DateTime(2026);
      var presses = 0;
      final keys = ShutterKeys(onPress: () => presses++, clock: () => now);
      for (final key in [
        LogicalKeyboardKey.audioVolumeUp,
        LogicalKeyboardKey.audioVolumeDown,
        LogicalKeyboardKey.enter,
        LogicalKeyboardKey.camera,
      ]) {
        expect(keys.handle(down(key)), isTrue);
        now = now.add(const Duration(seconds: 1));
      }
      expect(presses, 4);
    });

    test('other keys are left alone', () {
      var presses = 0;
      final keys = ShutterKeys(onPress: () => presses++);
      expect(keys.handle(down(LogicalKeyboardKey.keyA)), isFalse);
      expect(presses, 0);
    });

    test('key-ups are swallowed without pressing', () {
      var presses = 0;
      final keys = ShutterKeys(onPress: () => presses++);
      expect(keys.handle(up(LogicalKeyboardKey.audioVolumeUp)), isTrue);
      expect(presses, 0);
    });

    test('presses closer than the gap count once', () {
      var now = DateTime(2026);
      var presses = 0;
      final keys = ShutterKeys(onPress: () => presses++, clock: () => now);
      keys.handle(down(LogicalKeyboardKey.audioVolumeUp));
      now = now.add(const Duration(milliseconds: 300));
      keys.handle(down(LogicalKeyboardKey.audioVolumeUp));
      expect(presses, 1);
      now = now.add(const Duration(milliseconds: 600));
      keys.handle(down(LogicalKeyboardKey.audioVolumeUp));
      expect(presses, 2);
    });
  });

  group('upload queue', () {
    Future<void> settle() => Future<void>.delayed(Duration.zero);

    test('uploads one at a time, in order', () async {
      final order = <String>[];
      var inFlight = 0;
      var most = 0;
      final queue = UploadQueue(
        upload: (shot) async {
          inFlight++;
          most = inFlight > most ? inFlight : most;
          await settle();
          order.add(shot.path);
          inFlight--;
        },
      );
      for (final p in ['a', 'b', 'c']) {
        queue.add(Shot(p, DateTime(2026)));
      }
      for (var i = 0; i < 10; i++) {
        await settle();
      }
      expect(order, ['a', 'b', 'c']);
      expect(most, 1);
      expect(queue.uploaded, 3);
      expect(queue.pending, 0);
    });

    test(
      'keeps retrying with growing pauses when the server is away',
      () async {
        final pauses = <Duration>[];
        var calls = 0;
        final uploaded = <String>[];
        final queue = UploadQueue(
          upload: (shot) async {
            calls++;
            if (calls <= 3) throw Exception('no route to host');
          },
          onUploaded: (s) => uploaded.add(s.path),
          pause: (d) async => pauses.add(d),
        );
        queue.add(Shot('a', DateTime(2026)));
        for (var i = 0; i < 20; i++) {
          await settle();
        }
        expect(pauses, [
          const Duration(seconds: 2),
          const Duration(seconds: 4),
          const Duration(seconds: 8),
        ]);
        expect(uploaded, ['a']);
        expect(queue.offline, isFalse);
      },
    );

    test('pauses stop growing at the maximum', () {
      final queue = UploadQueue(upload: (_) async {});
      expect(queue.pauseAfter(1), const Duration(seconds: 2));
      expect(queue.pauseAfter(9), const Duration(seconds: 30));
    });

    test(
      'a photo the server refuses is not retried; retry() tries again',
      () async {
        var refuse = true;
        final seen = <String>[];
        final queue = UploadQueue(
          upload: (shot) async {
            seen.add(shot.path);
            if (refuse && shot.path == 'bad') {
              throw ApiException('The file is not an image', statusCode: 400);
            }
          },
          pause: (_) async => fail('should not pause'),
        );
        queue.add(Shot('bad', DateTime(2026)));
        queue.add(Shot('good', DateTime(2026)));
        for (var i = 0; i < 10; i++) {
          await settle();
        }
        expect(seen, ['bad', 'good']);
        expect(queue.failed, 1);
        expect(queue.uploaded, 1);

        refuse = false;
        queue.retry();
        for (var i = 0; i < 10; i++) {
          await settle();
        }
        expect(queue.failed, 0);
        expect(queue.uploaded, 2);
      },
    );
  });

  group('booth page', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    Future<(FakeCamera, List<String>)> openBooth(WidgetTester tester) async {
      final camera = FakeCamera();
      final sent = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: BoothPage(
            session: approvedSession(
              GalleryApi(servers: ['http://192.168.1.10:8000']),
            ),
            camera: camera,
            keepAwake: false,
            uploadShot: (shot) async => sent.add(shot.path),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return (camera, sent);
    }

    testWidgets('opens the back camera and shows the gallery code', (
      tester,
    ) async {
      final (camera, _) = await openBooth(tester);
      expect(camera.opened, 1);
      expect(camera.front, isFalse);
      expect(
        find.text('Ready. Press the remote to take a photo.'),
        findsOneWidget,
      );
      expect(find.text('Find your photos'), findsOneWidget);
      expect(
        find.bySemanticsLabel(
          'Scan to see your photos at http://192.168.1.10:8000/',
        ),
        findsOneWidget,
      );
    });

    testWidgets('the remote takes a photo and it uploads by itself', (
      tester,
    ) async {
      final (camera, sent) = await openBooth(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeUp);
      await tester.pumpAndSettle();
      expect(camera.taken, 1);
      expect(sent, ['/nowhere/shot-1.jpg']);
      expect(find.text('Photo uploaded'), findsOneWidget);

      // A remote that sends its key twice takes one photo.
      await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeUp);
      await tester.pumpAndSettle();
      expect(camera.taken, 1);
    });

    testWidgets('the on-screen button takes a photo too', (tester) async {
      final (camera, sent) = await openBooth(tester);
      await tester.tap(find.bySemanticsLabel('Take photo'));
      await tester.pumpAndSettle();
      expect(camera.taken, 1);
      expect(sent, hasLength(1));
    });

    testWidgets('leaving asks first', (tester) async {
      await openBooth(tester);
      await tester.tap(find.text('Exit booth'));
      await tester.pumpAndSettle();
      expect(find.text('Leave the booth?'), findsOneWidget);
      await tester.tap(find.text('Stay'));
      await tester.pumpAndSettle();
      expect(find.text('Exit booth'), findsOneWidget);
    });
  });
}
