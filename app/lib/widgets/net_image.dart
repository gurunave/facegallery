import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../theme.dart';

/// A server image that fades in softly, with a quiet placeholder.
class NetImage extends StatelessWidget {
  const NetImage(
    this.url, {
    super.key,
    this.fit = BoxFit.cover,
    this.semanticLabel,
  });

  final String url;
  final BoxFit fit;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Image.network(
      url,
      headers: url.startsWith('http') ? serverImageHeaders : null,
      fit: fit,
      semanticLabel: semanticLabel,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        if (wasSynchronouslyLoaded || reduceMotion) return child;
        return AnimatedOpacity(
          opacity: frame == null ? 0 : 1,
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOut,
          child: child,
        );
      },
      errorBuilder: (context, error, stack) => ColoredBox(
        color: p.line,
        child: Center(
          child: Icon(
            Icons.image_not_supported_outlined,
            color: p.lichen,
            size: 22,
          ),
        ),
      ),
    );
  }
}
