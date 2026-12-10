import 'dart:async';

import 'package:camera/camera.dart';
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:sensors_plus/sensors_plus.dart';

/// The camera the booth shoots with. Tests use a fake.
abstract class BoothCamera {
  /// Opens the camera. [front] picks the selfie camera when there is one.
  Future<void> open({required bool front});

  Future<void> close();

  /// Whether the phone has both a front and a back camera.
  bool get canSwitch;

  /// Takes a photo and returns the path of the saved file.
  Future<String> takePhoto();

  /// The live picture, filling the space it is given.
  Widget preview();
}

/// Which way up the phone is held, from the accelerometer's gravity reading.
///
/// [x] and [y] follow Android's axes (sensors_plus aligns iOS to them): with
/// the phone upright, y is about +9.8; turned so its top points left, x is
/// about +9.8. Returns [previous] while the phone lies nearly flat or sits
/// between two orientations, so the answer doesn't flicker.
DeviceOrientation orientationFromGravity(
  double x,
  double y,
  DeviceOrientation previous,
) {
  const minTilt = 4.0; // m/s²: about 25° from flat
  const lead = 1.5; // one axis must clearly beat the other
  final ax = x.abs(), ay = y.abs();
  if (ax < minTilt && ay < minTilt) return previous;
  if (ax > ay * lead) {
    return x > 0
        ? DeviceOrientation.landscapeLeft
        : DeviceOrientation.landscapeRight;
  }
  if (ay > ax * lead) {
    return y > 0
        ? DeviceOrientation.portraitUp
        : DeviceOrientation.portraitDown;
  }
  return previous;
}

class DeviceBoothCamera implements BoothCamera {
  CameraController? _controller;
  List<CameraDescription>? _cameras;

  /// How the phone is physically held. The camera plugin only follows the
  /// screen's rotation, which stays portrait when auto-rotate is off, so
  /// without this a booth phone turned on its side saves landscape shots as
  /// sideways portrait photos.
  DeviceOrientation _held = DeviceOrientation.portraitUp;
  StreamSubscription<AccelerometerEvent>? _gravity;

  void _watchGravity() {
    _gravity ??=
        accelerometerEventStream(samplingPeriod: SensorInterval.normalInterval)
            .listen(
              (e) => _held = orientationFromGravity(e.x, e.y, _held),
              onError: (
                Object _,
              ) {}, // no accelerometer: fall back to the screen's rotation
              cancelOnError: true,
            );
  }

  @override
  bool get canSwitch {
    final dirs = {for (final c in _cameras ?? const []) c.lensDirection};
    return dirs.contains(CameraLensDirection.front) &&
        dirs.contains(CameraLensDirection.back);
  }

  @override
  Future<void> open({required bool front}) async {
    await close();
    final cameras = _cameras ??= await availableCameras();
    if (cameras.isEmpty) throw CameraException('none', 'No camera found');
    final want = front ? CameraLensDirection.front : CameraLensDirection.back;
    final camera = cameras.firstWhere(
      (c) => c.lensDirection == want,
      orElse: () => cameras.first,
    );
    final controller = CameraController(
      camera,
      // Group photos need detail for small faces; the server scales to 2048 px.
      ResolutionPreset.ultraHigh,
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.jpeg,
    );
    _controller = controller;
    await controller.initialize();
    await controller.setFlashMode(FlashMode.off);
    _watchGravity();
  }

  @override
  Future<void> close() async {
    final c = _controller;
    _controller = null;
    await _gravity?.cancel();
    _gravity = null;
    await c?.dispose();
  }

  @override
  Future<String> takePhoto() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) {
      throw CameraException('closed', 'The camera is not open');
    }
    // Lock the shot to the way the phone is held. This goes to the platform
    // directly, not through the controller, so the live preview isn't rotated.
    final platform = CameraPlatform.instance;
    var locked = false;
    if (_gravity != null) {
      try {
        await platform.lockCaptureOrientation(c.cameraId, _held);
        locked = true;
      } catch (_) {} // the photo still saves, just following the screen
    }
    try {
      final file = await c.takePicture();
      return file.path;
    } finally {
      if (locked) {
        try {
          await platform.unlockCaptureOrientation(c.cameraId);
        } catch (_) {}
      }
    }
  }

  @override
  Widget preview() {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return const SizedBox.expand();
    return _CoverPreview(controller: c);
  }
}

/// Fills the space like a photo with BoxFit.cover, whichever way the phone is turned.
class _CoverPreview extends StatelessWidget {
  const _CoverPreview({required this.controller});

  final CameraController controller;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        // previewSize is reported for landscape; turn it to match the screen.
        final size = controller.value.previewSize ?? const Size(1920, 1080);
        final portrait = box.maxHeight > box.maxWidth;
        final w = portrait ? size.shortestSide : size.longestSide;
        final h = portrait ? size.longestSide : size.shortestSide;
        return SizedBox.expand(
          child: FittedBox(
            fit: BoxFit.cover,
            clipBehavior: Clip.hardEdge,
            child: SizedBox(
              width: w,
              height: h,
              child: CameraPreview(controller),
            ),
          ),
        );
      },
    );
  }
}
