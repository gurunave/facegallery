import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../api.dart';
import '../screens/server_sheet.dart';
import '../theme.dart';
import 'booth_camera.dart';
import 'shutter.dart';
import 'upload_queue.dart';

const _backdrop = Color(0xFF111714);
const _onBackdrop = Color(0xFFE4ECE8);
const _scrim = Color(0x99111714);

/// Photo booth: the phone sits on a tripod with a live camera on screen.
/// Each press of a Bluetooth shutter remote takes a photo, which uploads in
/// the background while the booth keeps shooting.
class BoothPage extends StatefulWidget {
  const BoothPage({
    super.key,
    required this.api,
    this.camera,
    this.uploadShot,
    this.keepAwake = true,
  });

  final GalleryApi api;

  /// The camera to use; the phone's camera when null.
  final BoothCamera? camera;

  /// Sends a photo; reads the file and uploads it to [api] when null.
  final Future<void> Function(Shot shot)? uploadShot;

  /// Keeps the screen on while the booth is open.
  final bool keepAwake;

  static const frontCameraKey = 'booth_front_camera';
  static const countdownKey = 'booth_countdown';

  /// Countdown choices in seconds; 0 takes the photo straight away.
  static const countdowns = [0, 3, 5];

  @override
  State<BoothPage> createState() => BoothPageState();
}

class BoothPageState extends State<BoothPage>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  late final BoothCamera _camera = widget.camera ?? DeviceBoothCamera();
  late final UploadQueue queue = UploadQueue(
    upload: widget.uploadShot ?? _upload,
    onUploaded: (shot) => _deleteQuietly(shot.path),
  );
  late final ShutterKeys _keys = ShutterKeys(onPress: shoot);
  late final AnimationController _flash = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
    value: 0,
  );

  bool _front = false;
  bool _cameraReady = false;
  String? _cameraError;
  bool _taking = false;
  bool _showQr = true;
  int _taken = 0;
  String? _shotError;
  int _delay = 0; // countdown length in seconds
  int? _count; // the number showing during a countdown

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_onKey);
    queue.addListener(_changed);
    if (widget.keepAwake) WakelockPlus.enable().ignore();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _start();
  }

  Future<void> _start() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _front = prefs.getBool(BoothPage.frontCameraKey) ?? false;
      final delay = prefs.getInt(BoothPage.countdownKey) ?? 0;
      _delay = BoothPage.countdowns.contains(delay) ? delay : 0;
    } catch (_) {}
    await _openCamera();
  }

  Future<void> _openCamera() async {
    if (!mounted) return;
    setState(() {
      _cameraReady = false;
      _cameraError = null;
    });
    try {
      await _camera.open(front: _front);
      if (mounted) setState(() => _cameraReady = true);
    } catch (e) {
      if (mounted) {
        setState(
          () => _cameraError = "The camera didn't open. Check that Face Gallery is allowed to use it.",
        );
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The camera has to be let go when the app is in the background.
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      if (_cameraReady) {
        _cameraReady = false;
        _camera.close().ignore();
        if (mounted) setState(() {});
      }
    } else if (state == AppLifecycleState.resumed) {
      if (!_cameraReady) _openCamera();
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    }
  }

  /// Remote presses count only while the booth is in front: in a dialog or
  /// the PIN sheet, Enter and Space are for typing.
  bool _onKey(KeyEvent event) {
    if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    return _keys.handle(event);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _upload(Shot shot) async {
    final bytes = await File(shot.path).readAsBytes();
    final t = shot.takenAt;
    String two(int n) => n.toString().padLeft(2, '0');
    final name =
        'booth-${t.year}${two(t.month)}${two(t.day)}-${two(t.hour)}${two(t.minute)}${two(t.second)}.jpg';
    await widget.api.uploadPhoto(bytes, name);
  }

  static void _deleteQuietly(String path) {
    try {
      File(path).deleteSync();
    } catch (_) {}
  }

  /// Takes a photo, after the countdown when one is set, and queues it for
  /// upload. Presses during the countdown or while a photo is being taken
  /// are ignored.
  Future<void> shoot() async {
    if (_taking || !_cameraReady) return;
    _taking = true;
    _shotError = null;
    // Best effort: the live screen counts down too. A slow or missing server never holds up the shot.
    unawaited(
      widget.api
          .liveCountdown(_delay)
          .timeout(const Duration(seconds: 3))
          .catchError((Object _) {}),
    );
    for (var n = _delay; n > 0; n--) {
      setState(() => _count = n);
      await Future<void>.delayed(const Duration(seconds: 1));
      if (!mounted || !_cameraReady) {
        _taking = false;
        if (mounted) setState(() => _count = null);
        return;
      }
    }
    if (_count != null) setState(() => _count = null);
    if (!MediaQuery.disableAnimationsOf(context)) {
      _flash.value = 1;
      _flash.animateTo(0, curve: Curves.easeOut);
    }
    try {
      final path = await _camera.takePhoto();
      _taken++;
      queue.add(Shot(path, DateTime.now()));
    } catch (e) {
      if (mounted) {
        setState(() => _shotError = "That photo wasn't taken. Try again.");
      }
    } finally {
      _taking = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _cycleCountdown() async {
    const options = BoothPage.countdowns;
    setState(
      () => _delay = options[(options.indexOf(_delay) + 1) % options.length],
    );
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(BoothPage.countdownKey, _delay);
    } catch (_) {}
  }

  Future<void> _switchCamera() async {
    _front = !_front;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(BoothPage.frontCameraKey, _front);
    } catch (_) {}
    await _openCamera();
  }

  Future<void> _leave() async {
    final pending = queue.pending;
    final failed = queue.failed;
    final message = pending > 0
        ? '${_photos(pending)} still ${pending == 1 ? "has" : "have"} to upload. '
              "${pending == 1 ? "It" : "They"}'ll be lost if you leave now."
        : failed > 0
        ? "${_photos(failed)} couldn't be uploaded and will be lost."
        : 'The camera stops, and the remote stops taking photos.';
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Leave the booth?'),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Stay'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Leave'),
          ),
        ],
      ),
    );
    if (leave == true && mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_onKey);
    queue.removeListener(_changed);
    queue.dispose();
    _flash.dispose();
    _camera.close().ignore();
    if (widget.keepAwake) WakelockPlus.disable().ignore();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final galleryUrl = '${widget.api.baseUrl}/';
    final wide = MediaQuery.sizeOf(context).width > 600;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        backgroundColor: _backdrop,
        body: Stack(
          fit: StackFit.expand,
          children: [
            if (_cameraReady)
              Semantics(label: 'Camera preview', child: _camera.preview())
            else
              Center(
                child: _cameraError == null
                    ? const CircularProgressIndicator(color: _onBackdrop)
                    : _CameraProblem(
                        message: _cameraError!,
                        onRetry: _openCamera,
                      ),
              ),
            if (_count != null)
              IgnorePointer(
                child: Center(
                  child: Semantics(
                    liveRegion: true,
                    label: '$_count',
                    child: AnimatedSwitcher(
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 260),
                      transitionBuilder: (child, a) => FadeTransition(
                        opacity: a,
                        child: ScaleTransition(
                          scale: Tween(begin: 1.3, end: 1.0).animate(a),
                          child: child,
                        ),
                      ),
                      child: Container(
                        key: ValueKey(_count),
                        width: 180,
                        height: 180,
                        alignment: Alignment.center,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          color: _scrim,
                        ),
                        child: Text(
                          '$_count',
                          style: serif(
                            110,
                            weight: 420,
                            color: _onBackdrop,
                            height: 1,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            IgnorePointer(
              child: FadeTransition(
                opacity: _flash,
                child: const ColoredBox(color: Color(0xEEFFFFFF)),
              ),
            ),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        _GlassButton(
                          icon: Icons.close,
                          label: 'Exit booth',
                          onPressed: _leave,
                        ),
                        const Spacer(),
                        _GlassButton(
                          icon: _delay == 0
                              ? Icons.timer_off_outlined
                              : Icons.timer_outlined,
                          label: _delay == 0 ? null : '${_delay}s',
                          tooltip: _delay == 0
                              ? 'Countdown off. Tap for a 3 second countdown'
                              : '$_delay second countdown. Tap to change',
                          onPressed: _cycleCountdown,
                        ),
                        const SizedBox(width: 8),
                        if (_cameraReady && _camera.canSwitch)
                          _GlassButton(
                            icon: Icons.cameraswitch_outlined,
                            tooltip: _front
                                ? 'Use the back camera'
                                : 'Use the front camera',
                            onPressed: _switchCamera,
                          ),
                        const SizedBox(width: 8),
                        _GlassButton(
                          icon: Icons.qr_code_2,
                          tooltip: _showQr
                              ? 'Hide the gallery code'
                              : 'Show the gallery code',
                          selected: _showQr,
                          onPressed: () => setState(() => _showQr = !_showQr),
                        ),
                      ],
                    ),
                    const Spacer(),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: Align(
                            alignment: wide
                                ? Alignment.bottomLeft
                                : Alignment.bottomCenter,
                            child: _StatusPill(
                              queue: queue,
                              taken: _taken,
                              cameraReady: _cameraReady,
                              shotError: _shotError,
                              onRetry: queue.retry,
                              onFixPin: () async {
                                if (await showServerSheet(
                                  context,
                                  widget.api,
                                )) {
                                  queue.retry();
                                }
                              },
                            ),
                          ),
                        ),
                        if (_showQr && wide) ...[
                          const SizedBox(width: 16),
                          _GalleryCode(url: galleryUrl),
                        ],
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _ShutterButton(
                          enabled: _cameraReady && !_taking,
                          onPressed: shoot,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (_showQr && !wide)
              SafeArea(
                child: Align(
                  alignment: Alignment.topRight,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 76, 16, 16),
                    child: _GalleryCode(url: galleryUrl, compact: true),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

String _photos(int n) => n == 1 ? '1 photo' : '$n photos';

class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.queue,
    required this.taken,
    required this.cameraReady,
    required this.shotError,
    required this.onRetry,
    required this.onFixPin,
  });

  final UploadQueue queue;
  final int taken;
  final bool cameraReady;
  final String? shotError;
  final VoidCallback onRetry;
  final VoidCallback onFixPin;

  @override
  Widget build(BuildContext context) {
    final pending = queue.pending;
    final failed = queue.failed;
    final uploaded = queue.uploaded;
    IconData icon;
    String text;
    var alert = false;
    var busy = false;
    VoidCallback? tap;
    if (shotError != null) {
      icon = Icons.error_outline;
      text = shotError!;
      alert = true;
    } else if (pending > 0 && queue.offline) {
      icon = Icons.wifi_off_rounded;
      text =
          "Can't reach the server. ${_photos(pending)} waiting; trying again.";
      alert = true;
      tap = onRetry;
    } else if (pending > 0) {
      icon = Icons.cloud_upload_outlined;
      text = 'Uploading ${_photos(pending)}…';
      busy = true;
    } else if (failed > 0) {
      bool failedWith(bool Function(ApiException) test) => queue.shots.any(
        (s) =>
            s.status == ShotStatus.failed &&
            s.lastError is ApiException &&
            test(s.lastError as ApiException),
      );
      final needsPin = failedWith((e) => e.needsPin);
      final lockedOut = !needsPin && failedWith((e) => e.lockedOut);
      icon = needsPin || lockedOut ? Icons.lock_outline : Icons.error_outline;
      text = needsPin
          ? "${_photos(failed)} couldn't be uploaded: the server needs the admin PIN. "
                'Tap to add it.'
          : lockedOut
          ? "${_photos(failed)} couldn't be uploaded: too many wrong PINs. "
                'Check the PIN, then try again in a few minutes.'
          : "${_photos(failed)} couldn't be uploaded. Tap to try again.";
      alert = true;
      tap = needsPin || lockedOut ? onFixPin : onRetry;
    } else if (uploaded > 0) {
      icon = Icons.cloud_done_outlined;
      text = uploaded == 1 ? 'Photo uploaded' : 'All $uploaded photos uploaded';
    } else if (!cameraReady) {
      icon = Icons.photo_camera_outlined;
      text = 'Opening the camera…';
    } else {
      icon = Icons.settings_remote_outlined;
      text = 'Ready. Press the remote to take a photo.';
    }
    final fg = alert ? const Color(0xFFF2C4BC) : _onBackdrop;
    return Semantics(
      liveRegion: true,
      button: tap != null,
      child: Material(
        color: alert ? const Color(0xCC3C2522) : _scrim,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: tap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (busy)
                  const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: _onBackdrop,
                    ),
                  )
                else
                  Icon(icon, size: 20, color: fg),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(text, style: sans(15, weight: 520, color: fg)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ShutterButton extends StatelessWidget {
  const _ShutterButton({required this.enabled, required this.onPressed});

  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: enabled,
      label: 'Take photo',
      child: GestureDetector(
        onTap: enabled ? onPressed : null,
        child: AnimatedOpacity(
          opacity: enabled ? 1 : 0.5,
          duration: const Duration(milliseconds: 150),
          child: Container(
            width: 78,
            height: 78,
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: _onBackdrop, width: 4),
            ),
            child: const DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _onBackdrop,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GlassButton extends StatelessWidget {
  const _GlassButton({
    required this.icon,
    required this.onPressed,
    this.label,
    this.tooltip,
    this.selected = false,
  });

  final IconData icon;
  final String? label;
  final String? tooltip;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? _backdrop : _onBackdrop;
    final button = Material(
      color: selected ? _onBackdrop : _scrim,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: label == null ? 12 : 16,
            vertical: 12,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 22, color: fg),
              if (label != null) ...[
                const SizedBox(width: 8),
                Text(label!, style: sans(15, weight: 560, color: fg)),
              ],
            ],
          ),
        ),
      ),
    );
    return tooltip == null
        ? button
        : Tooltip(
            message: tooltip,
            child: Semantics(
              selected: selected,
              button: true,
              label: tooltip,
              excludeSemantics: true,
              child: button,
            ),
          );
  }
}

/// A QR code guests scan to open the gallery on their own phones.
class _GalleryCode extends StatelessWidget {
  const _GalleryCode({required this.url, this.compact = false});

  final String url;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    const p = Palette.light;
    final size = compact ? 104.0 : 132.0;
    return Semantics(
      label: 'Scan to see your photos at $url',
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: p.paper,
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(compact ? 20 : 24),
          ),
        ),
        child: Padding(
          padding: EdgeInsets.all(compact ? 10 : 14),
          child: SizedBox(
            width: size,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                QrImageView(
                  data: url,
                  size: size,
                  padding: EdgeInsets.zero,
                  backgroundColor: p.paper,
                  eyeStyle: QrEyeStyle(
                    eyeShape: QrEyeShape.square,
                    color: p.ink,
                  ),
                  dataModuleStyle: QrDataModuleStyle(
                    dataModuleShape: QrDataModuleShape.square,
                    color: p.ink,
                  ),
                ),
                SizedBox(height: compact ? 6 : 10),
                Text(
                  'Find your photos',
                  textAlign: TextAlign.center,
                  style: serif(compact ? 14 : 16, weight: 500, color: p.ink),
                ),
                if (!compact) ...[
                  const SizedBox(height: 2),
                  Text(
                    url.replaceFirst(RegExp(r'^https?://'), ''),
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: sans(12, color: p.lichen, height: 1.3),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CameraProblem extends StatelessWidget {
  const _CameraProblem({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.no_photography_outlined,
            size: 40,
            color: _onBackdrop,
          ),
          const SizedBox(height: 14),
          Text(
            message,
            textAlign: TextAlign.center,
            style: sans(16, color: _onBackdrop),
          ),
          const SizedBox(height: 18),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: _onBackdrop,
              foregroundColor: _backdrop,
            ),
            onPressed: onRetry,
            child: const Text('Try again'),
          ),
        ],
      ),
    );
  }
}
