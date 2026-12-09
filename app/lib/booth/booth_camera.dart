import 'package:camera/camera.dart';
import 'package:flutter/widgets.dart';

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

class DeviceBoothCamera implements BoothCamera {
  CameraController? _controller;
  List<CameraDescription>? _cameras;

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
  }

  @override
  Future<void> close() async {
    final c = _controller;
    _controller = null;
    await c?.dispose();
  }

  @override
  Future<String> takePhoto() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) {
      throw CameraException('closed', 'The camera is not open');
    }
    final file = await c.takePicture();
    return file.path;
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
