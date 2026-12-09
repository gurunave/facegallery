import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../models.dart';
import '../screens/photo_view_page.dart';
import 'net_image.dart';

/// Grid of photo tiles; tapping one opens it full size.
class PhotoGrid extends StatelessWidget {
  const PhotoGrid({super.key, required this.api, required this.photos, this.onChanged});

  final GalleryApi api;
  final List<Photo> photos;

  /// Called after a photo was deleted from the viewer.
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      padding: const EdgeInsets.all(8),
      physics: const AlwaysScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 200,
        mainAxisSpacing: 6,
        crossAxisSpacing: 6,
      ),
      itemCount: photos.length,
      itemBuilder: (context, i) {
        final photo = photos[i];
        return InkWell(
          key: ValueKey('photo-${photo.id}'),
          onTap: () async {
            final deleted = await Navigator.of(context).push<bool>(
              MaterialPageRoute(builder: (_) => PhotoViewPage(api: api, photo: photo)),
            );
            if (deleted == true) onChanged?.call();
          },
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Hero(tag: 'photo-${photo.id}', child: NetImage(api.url(photo.url))),
          ),
        );
      },
    );
  }
}

/// Shows a message in the middle of the page, with an optional retry button.
class MessageView extends StatelessWidget {
  const MessageView({super.key, required this.icon, required this.text, this.onRetry});

  final IconData icon;
  final String text;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: colors.outline),
            const SizedBox(height: 12),
            Text(text, textAlign: TextAlign.center),
            if (onRetry != null) ...[
              const SizedBox(height: 12),
              OutlinedButton(onPressed: onRetry, child: const Text('Try again')),
            ],
          ],
        ),
      ),
    );
  }
}
