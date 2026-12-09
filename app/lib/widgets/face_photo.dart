import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../theme.dart';

/// A photo shown whole, with a soft heather outline around every face found.
class FacePhoto extends StatelessWidget {
  const FacePhoto({
    super.key,
    required this.image,
    required this.width,
    required this.height,
    this.faces = const [],
    this.highlightFaceId,
    this.onFaceTap,
  });

  final Widget image;
  final int width;
  final int height;
  final List<Face> faces;
  final int? highlightFaceId;
  final ValueChanged<Face>? onFaceTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        // The rectangle the photo occupies when fitted inside the space (BoxFit.contain).
        final box = constraints.biggest;
        final scale = (box.width / width) < (box.height / height)
            ? box.width / width
            : box.height / height;
        final w = width * scale, h = height * scale;
        return Center(
          child: SizedBox(
            width: w,
            height: h,
            child: Stack(
              fit: StackFit.expand,
              children: [
                image,
                if (faces.isNotEmpty)
                  TweenAnimationBuilder<double>(
                    tween: Tween(begin: reduceMotion ? 1 : 0, end: 1),
                    duration: const Duration(milliseconds: 700),
                    curve: Curves.easeOutCubic,
                    builder: (context, t, _) => CustomPaint(
                      painter: _FaceOutlinePainter(
                        faces: faces,
                        scale: scale,
                        color: p.heather,
                        highlightFaceId: highlightFaceId,
                        progress: t,
                      ),
                    ),
                  ),
                if (onFaceTap != null)
                  for (final f in faces)
                    Positioned(
                      left: f.bbox[0] * scale,
                      top: f.bbox[1] * scale,
                      width: (f.bbox[2] - f.bbox[0]) * scale,
                      height: (f.bbox[3] - f.bbox[1]) * scale,
                      child: Semantics(
                        button: true,
                        label: 'Face',
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => onFaceTap!(f),
                        ),
                      ),
                    ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _FaceOutlinePainter extends CustomPainter {
  _FaceOutlinePainter({
    required this.faces,
    required this.scale,
    required this.color,
    required this.highlightFaceId,
    required this.progress,
  });

  final List<Face> faces;
  final double scale;
  final Color color;
  final int? highlightFaceId;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    for (final f in faces) {
      final rect =
          Rect.fromLTRB(
            f.bbox[0] * scale,
            f.bbox[1] * scale,
            f.bbox[2] * scale,
            f.bbox[3] * scale,
          ).inflate(
            4 + 6 * (1 - progress),
          ); // outlines settle gently onto each face
      final shape = RSuperellipse.fromRectAndRadius(
        rect,
        Radius.circular(rect.shortestSide * 0.38),
      );
      final highlighted = f.id == highlightFaceId;
      if (highlighted) {
        canvas.drawRSuperellipse(
          shape,
          Paint()..color = color.withValues(alpha: 0.18 * progress),
        );
      }
      // A faint dark halo keeps the outline visible on light and dark photos alike.
      canvas.drawRSuperellipse(
        shape,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = highlighted ? 5 : 4
          ..color = const Color(0xFF000000).withValues(alpha: 0.12 * progress),
      );
      canvas.drawRSuperellipse(
        shape,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = highlighted ? 3 : 2
          ..color = color.withValues(alpha: progress),
      );
    }
  }

  @override
  bool shouldRepaint(_FaceOutlinePainter old) =>
      old.progress != progress ||
      old.highlightFaceId != highlightFaceId ||
      old.faces != faces ||
      old.scale != scale;
}
