import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A camera on the phone's USB port (OTG cable).
///
/// The Android side copies each new photo from the camera into the phone's
/// gallery ("Pictures/Face Gallery"); the gallery watcher then uploads it like
/// any other new photo. This class starts and stops that, and says how it's going.
class CameraLink extends ChangeNotifier {
  static const _methods = MethodChannel('facegallery/camera');
  static const _events = EventChannel('facegallery/camera/events');

  StreamSubscription<dynamic>? _sub;

  /// waiting (no camera), permission, live (copies as you shoot), batch
  /// (copies when plugged in), or off (not on Android).
  String state = 'off';

  /// One line for the person holding the phone.
  String message = '';

  /// Photos copied from the camera since the page opened.
  int saved = 0;

  /// What happened lately, newest last.
  final List<String> log = [];

  bool get connected => state == 'live' || state == 'batch';

  Future<void> start() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      _sub ??= _events.receiveBroadcastStream().listen(
        _onEvent,
        onError: (_) {},
      );
      await _methods.invokeMethod<void>('start');
    } catch (_) {
      // No camera support on this phone: DSLR mode still uploads gallery photos.
    }
  }

  void _onEvent(dynamic event) {
    if (event is! Map) return;
    if (event['state'] is String) state = event['state'] as String;
    if (event['message'] is String) message = event['message'] as String;
    if (event['saved'] is int) saved = event['saved'] as int;
    final line = event['log'];
    if (line is String) {
      log.add(line);
      if (log.length > 40) log.removeAt(0);
    }
    notifyListeners();
  }

  /// While paused, photos taken on the camera are not copied, now or later.
  Future<void> setPaused(bool paused) => _call('pause', paused);

  /// Copies the newest [count] photos on the card again (all of them when 0).
  /// False when no camera is connected.
  Future<bool> sendAgain(int count) async =>
      await _call('sendAgain', count) == true;

  /// Deletes the phone's copy of a photo that came from the camera.
  Future<void> deleteCopy(String galleryId) => _call('deleteCopy', galleryId);

  /// A loud beep and a buzz.
  Future<void> alarm() => _call('alarm');

  /// The phone's battery and free space; null when it can't be read.
  Future<PhoneHealth?> health() async {
    final h = await _call('health');
    if (h is! Map) return null;
    final free = h['freeMb'], battery = h['battery'];
    if (free is! int || battery is! int) return null;
    return PhoneHealth(
      freeMb: free,
      battery: battery,
      charging: h['charging'] == true,
    );
  }

  /// Keeps the app uploading while the screen is off or another app is open
  /// (Android shows a notification with [text] meanwhile).
  Future<void> background(bool on, [String text = '']) =>
      _call('background', {'on': on, 'text': text});

  Future<Object?> _call(String method, [Object? argument]) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      return await _methods.invokeMethod<Object?>(method, argument);
    } catch (_) {
      return null;
    }
  }

  Future<void> stop() async {
    await background(false);
    await _sub?.cancel();
    _sub = null;
    try {
      await _methods.invokeMethod<void>('stop');
    } catch (_) {}
  }
}

/// How the phone is doing: a full or flat phone stops the photos.
class PhoneHealth {
  const PhoneHealth({
    required this.freeMb,
    required this.battery,
    required this.charging,
  });

  /// Free space for photos, in megabytes.
  final int freeMb;

  /// Battery, 0 to 100.
  final int battery;
  final bool charging;

  bool get almostFull => freeMb < 300;
  bool get batteryLow => battery <= 15 && !charging;

  String get freeText => freeMb >= 1024
      ? '${(freeMb / 1024).toStringAsFixed(freeMb >= 10240 ? 0 : 1)} GB free'
      : '$freeMb MB free';
}
