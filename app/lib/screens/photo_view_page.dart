import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../models.dart';
import '../widgets/net_image.dart';
import 'person_page.dart';

/// One photo full size, with the people in it. Pops `true` if it was deleted.
class PhotoViewPage extends StatelessWidget {
  const PhotoViewPage({super.key, required this.api, required this.photo});

  final GalleryApi api;
  final Photo photo;

  Future<void> _delete(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete photo?'),
        content: const Text('The photo is removed from the server and from every person it was filed under.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    try {
      await api.deletePhoto(photo.id);
      if (context.mounted) Navigator.pop(context, true);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not delete: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        actions: [
          IconButton(tooltip: 'Delete', icon: const Icon(Icons.delete_outline), onPressed: () => _delete(context)),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: InteractiveViewer(
              maxScale: 5,
              child: Center(
                child: Hero(tag: 'photo-${photo.id}', child: NetImage(api.url(photo.url), fit: BoxFit.contain)),
              ),
            ),
          ),
          if (photo.faces.isNotEmpty)
            SafeArea(
              top: false,
              child: SizedBox(
                height: 88,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.all(8),
                  children: [
                    for (final f in photo.faces)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(builder: (_) => PersonPage(api: api, personId: f.personId)),
                          ),
                          child: ClipOval(
                            child: SizedBox.square(dimension: 72, child: NetImage(api.url(f.thumbUrl))),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
