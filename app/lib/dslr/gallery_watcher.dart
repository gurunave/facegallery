import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api.dart';
import '../booth/upload_queue.dart';
import 'phone_gallery.dart';

/// Watches the phone's gallery and uploads each new photo.
///
/// Another app brings the camera's photos into the gallery: the camera
/// maker's app (Canon Camera Connect, Nikon SnapBridge, Sony Creators' App)
/// with automatic transfer, or a USB tethering app. Only photos added after
/// [start] are uploaded; photos already on the phone are left alone.
class GalleryWatcher extends ChangeNotifier {
  GalleryWatcher({
    required this.gallery,
    required this.upload,
    this.onUploaded,
    this.every = const Duration(seconds: 2),
    DateTime Function()? clock,
    UploadQueue? queue,
  }) : _clock = clock ?? DateTime.now {
    this.queue = queue ?? UploadQueue(upload: _send);
    this.queue.addListener(notifyListeners);
  }

  final PhoneGallery gallery;

  /// Sends one photo to the server.
  final Future<void> Function(GalleryItem item, List<int> bytes) upload;

  /// Called after a photo is uploaded, for example to delete a copy.
  final void Function(GalleryItem item)? onUploaded;

  /// How often to look for new photos.
  final Duration every;
  final DateTime Function() _clock;

  /// While paused, nothing is uploaded, and photos that arrive are never sent.
  bool get paused => _paused;
  bool _paused = false;
  set paused(bool value) {
    if (_paused == value) return;
    _paused = value;
    queue.held = value;
    notifyListeners();
  }

  /// Photos that arrived while paused, so weren't uploaded.
  int get passedOver => _passedOver;
  int _passedOver = 0;

  late final UploadQueue queue;

  final Set<String> _seen = {};
  final Map<String, Future<List<int>> Function()> _picked = {};
  int _pickedCount = 0;
  final Map<String, GalleryItem> _items = {};
  final List<GalleryItem> _skipped = [];
  Timer? _timer;
  DateTime? _since;
  bool _checking = false;
  bool _disposed = false;
  String? _albumId;
  Object? _lastError;

  /// The folder being watched; null watches every folder.
  String? get albumId => _albumId;

  bool get watching => _timer != null;

  /// Photos that aren't JPEG/PNG (RAW files), so weren't uploaded.
  List<GalleryItem> get skipped => List.unmodifiable(_skipped);

  /// Set when the gallery couldn't be read the last time.
  Object? get lastError => _lastError;

  /// Starts watching. Photos already in the gallery are not uploaded.
  Future<void> start({String? albumId}) async {
    _albumId = albumId;
    final now = _clock();
    // The gallery keeps times to the second; look back a little and remember
    // what is there already, so nothing old is sent and nothing new is missed.
    _since = now.subtract(const Duration(seconds: 5));
    try {
      final existing = await gallery.addedSince(_since!, albumId: albumId);
      _seen.addAll(existing.map((i) => i.id));
      _lastError = null;
    } catch (e) {
      _lastError = e;
    }
    if (_disposed) return;
    _timer?.cancel();
    _timer = Timer.periodic(every, (_) => check());
    notifyListeners();
  }

  /// Watches another folder (or all of them when null), from now on.
  Future<void> switchAlbum(String? albumId) async {
    stop();
    await start(albumId: albumId);
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    notifyListeners();
  }

  /// Looks for new photos once. Called by the timer; tests call it directly.
  Future<void> check() async {
    final since = _since;
    if (since == null || _checking || _disposed) return;
    _checking = true;
    try {
      final items = await gallery.addedSince(since, albumId: _albumId);
      if (_disposed) return;
      _lastError = null;
      // Oldest first, so photos upload in the order they were taken.
      for (final item in items.reversed) {
        if (!_seen.add(item.id)) continue;
        if (_paused) {
          _passedOver++;
        } else if (item.isUploadable) {
          _items[item.id] = item;
          queue.add(Shot(item.id, item.added));
        } else {
          _skipped.add(item);
        }
      }
      notifyListeners();
    } catch (e) {
      if (_disposed) return;
      _lastError = e;
      notifyListeners();
    } finally {
      _checking = false;
    }
  }

  /// Queues a photo the photographer chose by hand, for example an older
  /// one from the phone. It goes through the same queue as the camera's.
  void addPicked(String name, Future<List<int>> Function() read) {
    final id = 'picked-${++_pickedCount}';
    _picked[id] = read;
    _items[id] = GalleryItem(id: id, name: name, added: _clock());
    queue.add(Shot(id, _clock()));
  }

  Future<void> _send(Shot shot) async {
    final item = _items[shot.path]!;
    final picked = _picked[item.id];
    final List<int> bytes;
    try {
      bytes = picked != null ? await picked() : await gallery.read(item.id);
    } on GalleryReadError catch (e) {
      // Not worth retrying: mark it as failed.
      throw ApiException(e.message, statusCode: 410);
    } catch (e) {
      if (picked == null) rethrow;
      throw ApiException("The photo couldn't be read.", statusCode: 410);
    }
    await upload(item, bytes);
    // A photo chosen by hand is the owner's own: never a copy to clean up.
    if (picked == null) onUploaded?.call(item);
  }

  /// The file name of a photo in the queue.
  String nameOf(Shot shot) => _items[shot.path]?.name ?? 'photo';

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    queue.removeListener(notifyListeners);
    queue.dispose();
    super.dispose();
  }
}
