import 'package:material_ui/material_ui.dart';

/// A server image with a placeholder while loading and an icon if it fails.
class NetImage extends StatelessWidget {
  const NetImage(this.url, {super.key, this.fit = BoxFit.cover});

  final String url;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Image.network(
      url,
      fit: fit,
      loadingBuilder: (context, child, progress) =>
          progress == null ? child : ColoredBox(color: colors.surfaceContainerHighest),
      errorBuilder: (context, error, stack) => ColoredBox(
        color: colors.surfaceContainerHighest,
        child: Icon(Icons.broken_image_outlined, color: colors.outline),
      ),
    );
  }
}
