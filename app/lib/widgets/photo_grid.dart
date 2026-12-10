import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../models.dart';
import '../screens/photo_view_page.dart';
import '../theme.dart';
import 'net_image.dart';

/// Photo tiles as a sliver; tapping one opens it full size.
class PhotoGridSliver extends StatelessWidget {
  const PhotoGridSliver({
    super.key,
    required this.api,
    required this.photos,
    this.onChanged,
  });

  final GalleryApi api;
  final List<Photo> photos;

  /// Called after a photo was deleted, hidden or changed in the viewer.
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      sliver: SliverGrid.builder(
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 180,
          mainAxisSpacing: 6,
          crossAxisSpacing: 6,
        ),
        itemCount: photos.length,
        itemBuilder: (context, i) {
          final photo = photos[i];
          final faces = photo.faces.length;
          return Semantics(
            button: true,
            label:
                '${faces == 0 ? 'Photo' : 'Photo with $faces ${faces == 1 ? 'person' : 'people'}'}'
                '${photo.hidden ? ', hidden from guests' : ''}',
            child: ClipRSuperellipse(
              borderRadius: BorderRadius.circular(14),
              child: Material(
                type: MaterialType.transparency,
                child: Ink(
                  key: ValueKey('photo-${photo.id}'),
                  child: InkWell(
                    onTap: () async {
                      final deleted = await Navigator.of(context).push<bool>(
                        MaterialPageRoute(
                          builder: (_) => PhotoViewPage(api: api, photo: photo),
                        ),
                      );
                      if (deleted == true) onChanged?.call();
                    },
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Hero(
                          tag: 'photo-${photo.id}',
                          child: Opacity(
                            opacity: photo.hidden ? 0.45 : 1,
                            child: NetImage(api.url(photo.previewUrl)),
                          ),
                        ),
                        if (photo.hidden) const _HiddenMark(),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Marks a photo guests can't see.
class _HiddenMark extends StatelessWidget {
  const _HiddenMark();

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Align(
      alignment: Alignment.topLeft,
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: p.paper,
            shape: const StadiumBorder(),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.visibility_off_outlined, size: 14, color: p.ink),
                const SizedBox(width: 4),
                Text('Hidden', style: sans(12, weight: 560, color: p.ink)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A calm, centred message for empty pages and errors, with one action.
class MessageView extends StatelessWidget {
  const MessageView({
    super.key,
    required this.icon,
    required this.title,
    this.text,
    this.actionLabel,
    this.onAction,
    this.secondaryLabel,
    this.onSecondary,
  });

  final IconData icon;
  final String title;
  final String? text;
  final String? actionLabel;
  final VoidCallback? onAction;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final t = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 48),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DecoratedBox(
                decoration: ShapeDecoration(
                  color: p.heatherSoft,
                  shape: RoundedSuperellipseBorder(
                    borderRadius: BorderRadius.circular(30),
                  ),
                ),
                child: SizedBox.square(
                  dimension: 76,
                  child: Icon(icon, size: 32, color: p.ink),
                ),
              ),
              const SizedBox(height: 20),
              Text(title, style: t.headlineSmall, textAlign: TextAlign.center),
              if (text != null) ...[
                const SizedBox(height: 8),
                Text(
                  text!,
                  style: t.bodyMedium?.copyWith(color: p.lichen),
                  textAlign: TextAlign.center,
                ),
              ],
              if (onAction != null) ...[
                const SizedBox(height: 22),
                FilledButton(
                  onPressed: onAction,
                  child: Text(actionLabel ?? 'Try again'),
                ),
              ],
              if (onSecondary != null) ...[
                const SizedBox(height: 6),
                TextButton(
                  onPressed: onSecondary,
                  child: Text(secondaryLabel ?? ''),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
