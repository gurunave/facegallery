import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// A face in a soft pebble shape (a superellipse rather than a circle).
class Pebble extends StatelessWidget {
  const Pebble({
    super.key,
    required this.child,
    this.size,
    this.selected = false,
  });

  final Widget child;
  final double? size;

  /// Draws a heather ring, the colour that always marks faces.
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final side = size ?? constraints.biggest.shortestSide;
        final radius = BorderRadius.circular(side * 0.4);
        // Centre loosens any tight constraints, so the pebble stays square.
        return Center(
          child: SizedBox.square(
            dimension: side,
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: ShapeDecoration(
                shape: RoundedSuperellipseBorder(
                  borderRadius: radius,
                  side: selected
                      ? BorderSide(
                          color: p.heather,
                          width: 3,
                          strokeAlign: BorderSide.strokeAlignOutside,
                        )
                      : BorderSide.none,
                ),
              ),
              child: ClipRSuperellipse(
                borderRadius: radius,
                child: ColoredBox(color: p.heatherSoft, child: child),
              ),
            ),
          ),
        );
      },
    );
  }
}
