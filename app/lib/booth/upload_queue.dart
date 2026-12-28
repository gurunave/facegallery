import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../api.dart';

enum ShotStatus { waiting, uploading, uploaded, failed }

/// A photo taken in the booth, saved on the phone until it is uploaded.
class Shot {
  Shot(this.path, this.takenAt);

  final String path;
  final DateTime takenAt;
  ShotStatus status = ShotStatus.waiting;
  int attempts = 0;
  Object? lastError;
}

/// Uploads booth photos one at a time, in the order they were taken.
///
/// When the server can't be reached, it keeps retrying with growing pauses,
/// so a Wi-Fi dropout only delays photos. A photo the server refuses (for
/// example, not an image) is marked failed and not retried.
class UploadQueue extends ChangeNotifier {
  UploadQueue({
    required this.upload,
    this.onUploaded,
    this.timeout = const Duration(seconds: 60),
    this.maxPause = const Duration(seconds: 30),
    Future<void> Function(Duration)? pause,
  }) : _pause = pause ?? ((d) => Future.delayed(d));

  /// Sends one photo to the server.
  final Future<void> Function(Shot shot) upload;

  /// Called after a photo is uploaded, for example to delete the local copy.
  final void Function(Shot shot)? onUploaded;

  final Duration timeout;
  final Duration maxPause;
  final Future<void> Function(Duration) _pause;

  final List<Shot> _shots = [];
  bool _running = false;
  bool _disposed = false;
  bool _offline = false;
  Completer<void>? _wake;

  List<Shot> get shots => List.unmodifiable(_shots);
  int get uploaded => _count(ShotStatus.uploaded);
  int get failed => _count(ShotStatus.failed);
  int get pending => _count(ShotStatus.waiting) + _count(ShotStatus.uploading);

  /// Whether the last attempt couldn't reach the server.
  bool get offline => _offline;

  /// While held, nothing is uploaded; waiting photos go once it is let go.
  bool get held => _held;
  bool _held = false;
  set held(bool value) {
    if (_held == value) return;
    _held = value;
    notifyListeners();
    if (!value) {
      _wake?.complete();
      _wake = null;
      _run();
    }
  }

  int _count(ShotStatus s) => _shots.where((x) => x.status == s).length;

  void add(Shot shot) {
    _shots.add(shot);
    notifyListeners();
    _wake?.complete();
    _wake = null;
    _run();
  }

  /// Tries the failed photos again, and retries waiting ones right away.
  void retry() {
    for (final s in _shots) {
      if (s.status == ShotStatus.failed) s.status = ShotStatus.waiting;
    }
    notifyListeners();
    _wake?.complete();
    _wake = null;
    _run();
  }

  /// The pause before attempt number [attempt] + 1: 2 s, 4 s, 8 s … up to [maxPause].
  Duration pauseAfter(int attempt) {
    final seconds = pow(2, min(attempt, 10)).toInt();
    final d = Duration(seconds: seconds);
    return d > maxPause ? maxPause : d;
  }

  Future<void> _run() async {
    if (_running) return;
    _running = true;
    try {
      while (!_disposed) {
        final next = _shots
            .where((s) => s.status == ShotStatus.waiting)
            .firstOrNull;
        if (next == null || _held) break;
        next.status = ShotStatus.uploading;
        next.attempts++;
        notifyListeners();
        try {
          await upload(next).timeout(timeout);
          if (_disposed) return;
          next.status = ShotStatus.uploaded;
          next.lastError = null;
          _offline = false;
          notifyListeners();
          onUploaded?.call(next);
        } catch (e) {
          if (_disposed) return;
          next.lastError = e;
          final refused =
              e is ApiException &&
              e.statusCode != null &&
              e.statusCode! >= 400 &&
              e.statusCode! < 500;
          if (refused) {
            next.status = ShotStatus.failed;
            notifyListeners();
            continue;
          }
          // No answer or a server error: wait, then try the same photo again.
          next.status = ShotStatus.waiting;
          _offline = true;
          notifyListeners();
          final wake = _wake = Completer<void>();
          await Future.any([_pause(pauseAfter(next.attempts)), wake.future]);
          if (identical(_wake, wake)) _wake = null;
        }
      }
    } finally {
      _running = false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _wake?.complete();
    super.dispose();
  }
}
