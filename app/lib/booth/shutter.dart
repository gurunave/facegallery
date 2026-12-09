import 'package:flutter/services.dart';

/// Keys that Bluetooth shutter remotes send.
///
/// Most remotes pair as a keyboard and send volume up (the key phone camera
/// apps use for the shutter); some send volume down, Enter, Space, the camera
/// key or play/pause instead.
final shutterKeys = <LogicalKeyboardKey>{
  LogicalKeyboardKey.audioVolumeUp,
  LogicalKeyboardKey.audioVolumeDown,
  LogicalKeyboardKey.enter,
  LogicalKeyboardKey.numpadEnter,
  LogicalKeyboardKey.space,
  LogicalKeyboardKey.camera,
  LogicalKeyboardKey.mediaPlayPause,
};

bool isShutterKey(LogicalKeyboardKey key) => shutterKeys.contains(key);

/// Turns a stream of shutter key events into shutter presses.
///
/// Only a key going down counts, and presses closer together than [gap] are
/// one press: remotes often send a key twice, and a held key repeats.
class ShutterKeys {
  ShutterKeys({
    required this.onPress,
    this.gap = const Duration(milliseconds: 800),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final void Function() onPress;
  final Duration gap;
  final DateTime Function() _clock;
  DateTime? _last;

  /// Handles [event]; returns whether it was a shutter key, so the caller can
  /// keep it from reaching the system (where volume keys would change volume).
  bool handle(KeyEvent event) {
    if (!isShutterKey(event.logicalKey)) return false;
    if (event is KeyDownEvent) {
      final now = _clock();
      final last = _last;
      if (last == null || now.difference(last) >= gap) {
        _last = now;
        onPress();
      }
    }
    return true; // repeats and key-ups are swallowed too
  }
}
