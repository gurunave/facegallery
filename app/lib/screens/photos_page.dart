import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../models.dart';
import '../widgets/loader.dart';
import '../widgets/photo_grid.dart';

/// Every uploaded photo, newest first.
class PhotosPage extends StatelessWidget {
  const PhotosPage({super.key, required this.api});

  final GalleryApi api;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Photos')),
      body: Loader<List<Photo>>(
        load: () => api.photos(limit: 200),
        builder: (context, photos, reload) => photos.isEmpty
            ? ListView(children: const [
                SizedBox(height: 120),
                MessageView(icon: Icons.photo_library_outlined, text: 'No photos yet.'),
              ])
            : PhotoGrid(api: api, photos: photos, onChanged: reload),
      ),
    );
  }
}
