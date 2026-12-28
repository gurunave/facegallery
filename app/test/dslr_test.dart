import 'dart:typed_data';

import 'package:facegallery/api.dart';
import 'package:facegallery/booth/upload_queue.dart';
import 'package:facegallery/dslr/dslr_page.dart';
import 'package:facegallery/dslr/gallery_watcher.dart';
import 'package:facegallery/dslr/phone_gallery.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'fake_server.dart';

/// A phone gallery in memory: tests add photos as a camera app would.
class FakeGallery implements PhoneGallery {
  FakeGallery({this.access = GalleryAccess.all});

  GalleryAccess access;
  final List<(GalleryItem, String album)> items = [];
  final Set<String> unreadable = {};
  int settingsOpened = 0;
  int _next = 1;

  GalleryItem add(String name, {String album = 'cam', String? mime}) {
    final item = GalleryItem(
      id: '${_next++}',
      name: name,
      added: DateTime(2026, 12, 24, 20),
      mimeType:
          mime ?? (name.toLowerCase().endsWith('.jpg') ? 'image/jpeg' : null),
    );
    items.add((item, album));
    return item;
  }

  @override
  Future<GalleryAccess> askAccess() async => access;

  @override
  Future<void> openSettings() async => settingsOpened++;

  @override
  Future<List<GalleryAlbum>> albums() async => const [
    GalleryAlbum('cam', 'Camera Connect'),
    GalleryAlbum('shots', 'Screenshots'),
  ];

  @override
  Future<List<GalleryItem>> addedSince(
    DateTime since, {
    String? albumId,
  }) async => [
    // Newest first, like the real gallery.
    for (final (item, album) in items.reversed)
      if (albumId == null || album == albumId) item,
  ];

  @override
  Future<Uint8List> read(String id, {int maxSide = 2048}) async {
    if (unreadable.contains(id)) throw const GalleryReadError('gone');
    return Uint8List.fromList([0xFF, 0xD8, int.parse(id)]);
  }
}

void main() {
  group('gallery watcher', () {
    late FakeGallery gallery;
    late List<String> sent;
    late GalleryWatcher watcher;

    setUp(() {
      gallery = FakeGallery();
      sent = [];
      watcher = GalleryWatcher(
        gallery: gallery,
        every: const Duration(hours: 1),
        upload: (item, bytes) async => sent.add(item.name),
      );
    });

    tearDown(() => watcher.dispose());

    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    test('uploads only photos added after it started, oldest first', () async {
      gallery.add('OLD_0001.JPG');
      await watcher.start();
      gallery.add('IMG_0002.JPG');
      gallery.add('IMG_0003.JPG');
      await watcher.check();
      await settle();
      expect(sent, ['IMG_0002.JPG', 'IMG_0003.JPG']);
      expect(watcher.queue.uploaded, 2);
    });

    test(
      'paused: nothing uploads, and photos taken meanwhile are never sent',
      () async {
        await watcher.start();
        watcher.paused = true;
        gallery.add('IMG_0001.JPG');
        await watcher.check();
        await settle();
        expect(sent, isEmpty);
        expect(watcher.passedOver, 1);
        watcher.paused = false;
        gallery.add('IMG_0002.JPG');
        await watcher.check();
        await settle();
        expect(sent, ['IMG_0002.JPG']);
      },
    );

    test('a photo waiting when paused goes after resuming', () async {
      await watcher.start();
      watcher.queue.held = true;
      gallery.add('IMG_0001.JPG');
      await watcher.check();
      await settle();
      expect(sent, isEmpty);
      expect(watcher.queue.pending, 1);
      watcher.queue.held = false;
      await settle();
      expect(sent, ['IMG_0001.JPG']);
    });

    test(
      'tells when a photo is uploaded, so its copy can be removed',
      () async {
        final done = <String>[];
        final w = GalleryWatcher(
          gallery: gallery,
          every: const Duration(hours: 1),
          upload: (item, bytes) async {},
          onUploaded: (item) => done.add(item.name),
        );
        await w.start();
        gallery.add('IMG_0001.JPG');
        await w.check();
        await settle();
        expect(done, ['IMG_0001.JPG']);
        w.dispose();
      },
    );

    test('sends each photo once', () async {
      await watcher.start();
      gallery.add('IMG_0001.JPG');
      await watcher.check();
      await watcher.check();
      await settle();
      expect(sent, ['IMG_0001.JPG']);
    });

    test('skips RAW files', () async {
      await watcher.start();
      gallery.add('IMG_0001.CR3', mime: 'image/x-canon-cr3');
      gallery.add('IMG_0001.JPG');
      await watcher.check();
      await settle();
      expect(sent, ['IMG_0001.JPG']);
      expect(watcher.skipped.map((i) => i.name), ['IMG_0001.CR3']);
    });

    test('watches only the chosen folder', () async {
      await watcher.start(albumId: 'cam');
      gallery.add('Screenshot.png', album: 'shots', mime: 'image/png');
      gallery.add('DSC_0001.JPG');
      await watcher.check();
      await settle();
      expect(sent, ['DSC_0001.JPG']);
    });

    test('a photo that cannot be read fails without retrying', () async {
      await watcher.start();
      final item = gallery.add('IMG_0001.JPG');
      gallery.unreadable.add(item.id);
      await watcher.check();
      await settle();
      expect(sent, isEmpty);
      expect(watcher.queue.failed, 1);
      expect(watcher.queue.shots.single.status, ShotStatus.failed);
    });
  });

  test('file types the server can read', () {
    GalleryItem item(String name, [String? mime]) =>
        GalleryItem(id: '1', name: name, added: DateTime(2026), mimeType: mime);
    expect(item('a.JPG', 'image/jpeg').isUploadable, isTrue);
    expect(item('a.jpeg').isUploadable, isTrue);
    expect(item('a.png', 'image/png').isUploadable, isTrue);
    expect(item('a.NEF', 'image/x-nikon-nef').isUploadable, isFalse);
    expect(item('a.ARW').isUploadable, isFalse);
    expect(item('a.heic', 'image/heic').isUploadable, isFalse);
  });

  group('DSLR page', () {
    Future<DslrPageState> open(
      WidgetTester tester,
      FakeGallery gallery,
      GalleryApi api,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: DslrPage(
            session: approvedSession(api),
            gallery: gallery,
            keepAwake: false,
            every: const Duration(hours: 1),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return tester.state<DslrPageState>(find.byType(DslrPage));
    }

    testWidgets('waits for photos, then uploads new ones', (tester) async {
      final requests = <http.BaseRequest>[];
      final gallery = FakeGallery()..add('OLD.JPG');
      final state = await open(tester, gallery, fakeApi(requests: requests));
      expect(find.text('Waiting for photos from the camera'), findsOneWidget);
      expect(find.text('Connect the camera'), findsOneWidget);

      gallery.add('IMG_0042.JPG');
      await tester.runAsync(() async {
        await state.watcher.check();
        for (var i = 0; i < 50 && state.watcher.queue.pending > 0; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pumpAndSettle();

      final uploads = requests.where(
        (r) => r.method == 'POST' && r.url.path == '/photos',
      );
      expect(uploads, hasLength(1));
      // The mock client turns the upload into a plain request; check its body.
      final body = String.fromCharCodes(
        (uploads.single as http.Request).bodyBytes,
      );
      expect(body, contains('filename="IMG_0042.jpg"'));
      expect(find.text('1 photo uploaded'), findsOneWidget);
    });

    testWidgets('shows the last photos; one can be starred and taken down', (
      tester,
    ) async {
      final requests = <http.BaseRequest>[];
      final gallery = FakeGallery();
      final state = await open(tester, gallery, fakeApi(requests: requests));
      expect(find.text('Last photos'), findsNothing);

      gallery.add('IMG_0042.JPG');
      await tester.runAsync(() async {
        await state.watcher.check();
        for (var i = 0; i < 50 && state.watcher.queue.pending > 0; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pumpAndSettle();
      expect(find.text('Last photos'), findsOneWidget);
      expect(state.recent.items.single.id, 99);

      await tester.tap(find.byKey(const ValueKey('recent-99')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Star this photo'));
      await tester.pumpAndSettle();
      expect(find.text('Remove the star'), findsOneWidget);
      await tester.tap(find.text('Take it off the gallery'));
      await tester.pumpAndSettle();
      expect(find.text('Put it back on the gallery'), findsOneWidget);

      final changes = [
        for (final r in requests)
          if (r.method == 'PATCH') (r.url.path, (r as http.Request).body),
      ];
      expect(changes, [
        ('/photos/99', '{"starred":true}'),
        ('/photos/99', '{"hidden":true}'),
      ]);
      expect(state.recent.items.single.starred, isTrue);
      expect(state.recent.items.single.removed, isTrue);
    });

    testWidgets('sends photos chosen from the phone', (tester) async {
      final requests = <http.BaseRequest>[];
      final gallery = FakeGallery();
      late DslrPageState state;
      await tester.pumpWidget(
        MaterialApp(
          home: DslrPage(
            session: approvedSession(fakeApi(requests: requests)),
            gallery: gallery,
            keepAwake: false,
            every: const Duration(hours: 1),
            pickPhotos: () async => [
              PickedPhoto(
                'holiday.png',
                () async => Uint8List.fromList([0xFF, 0xD8, 7]),
              ),
              PickedPhoto(
                'team.jpg',
                () async => Uint8List.fromList([0xFF, 0xD8, 8]),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      state = tester.state<DslrPageState>(find.byType(DslrPage));

      await tester.tap(find.text('Send photos from this phone'));
      await tester.runAsync(() async {
        for (var i = 0; i < 50; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          if (state.watcher.queue.uploaded == 2) break;
        }
      });
      await tester.pumpAndSettle();

      final names = [
        for (final r in requests)
          if (r.method == 'POST' && r.url.path == '/photos')
            RegExp('filename="([^"]+)"').firstMatch(
              String.fromCharCodes((r as http.Request).bodyBytes),
            )![1],
      ];
      expect(names, ['holiday.jpg', 'team.jpg']);
      expect(find.text('2 photos uploaded'), findsOneWidget);
    });

    testWidgets('asks for access to the photos', (tester) async {
      final gallery = FakeGallery(access: GalleryAccess.none);
      await open(tester, gallery, fakeApi());
      expect(find.text("The app can't see the phone's photos"), findsOneWidget);
      await tester.tap(find.text('Open settings'));
      await tester.pumpAndSettle();
      expect(gallery.settingsOpened, 1);
    });

    testWidgets('says when RAW photos are skipped', (tester) async {
      final gallery = FakeGallery();
      final state = await open(tester, gallery, fakeApi());
      gallery.add('IMG_0001.CR3', mime: 'image/x-canon-cr3');
      await tester.runAsync(state.watcher.check);
      await tester.pumpAndSettle();
      expect(find.textContaining('1 photo skipped'), findsOneWidget);
    });
  });
}
