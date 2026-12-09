import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../models.dart';
import '../widgets/net_image.dart';

/// Take or choose a photo and upload it; shows the faces that were found.
class CapturePage extends StatefulWidget {
  const CapturePage({super.key, required this.api, this.onShowPerson, this.picker});

  final GalleryApi api;
  final VoidCallback? onShowPerson;
  final ImagePicker? picker;

  @override
  State<CapturePage> createState() => _CapturePageState();
}

class _CapturePageState extends State<CapturePage> {
  late final ImagePicker _picker = widget.picker ?? ImagePicker();
  bool _uploading = false;
  Photo? _result;
  String? _error;

  Future<void> _pick(ImageSource source) async {
    final XFile? file;
    try {
      // Phone photos are large; 2048 px is plenty for face recognition.
      file = await _picker.pickImage(source: source, maxWidth: 2048, maxHeight: 2048, imageQuality: 90);
    } catch (e) {
      setState(() => _error = 'Could not open the ${source == ImageSource.camera ? 'camera' : 'gallery'}: $e');
      return;
    }
    if (file == null) return;
    await upload(await file.readAsBytes(), file.name);
  }

  /// Uploads image bytes and shows the result.
  Future<void> upload(List<int> bytes, String name) async {
    setState(() {
      _uploading = true;
      _error = null;
      _result = null;
    });
    try {
      final photo = await widget.api.uploadPhoto(bytes, name);
      if (mounted) setState(() => _result = photo);
    } catch (e) {
      if (mounted) setState(() => _error = 'Upload failed: $e');
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Face Gallery')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Add a photo', style: text.titleLarge),
          const SizedBox(height: 4),
          const Text('Faces are found on the server and each photo is filed under the people in it.'),
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              FilledButton.icon(
                onPressed: _uploading ? null : () => _pick(ImageSource.camera),
                icon: const Icon(Icons.photo_camera),
                label: const Text('Take photo'),
              ),
              OutlinedButton.icon(
                onPressed: _uploading ? null : () => _pick(ImageSource.gallery),
                icon: const Icon(Icons.photo_library_outlined),
                label: const Text('Choose photo'),
              ),
            ],
          ),
          const SizedBox(height: 24),
          if (_uploading)
            const Column(
              children: [
                LinearProgressIndicator(),
                SizedBox(height: 8),
                Text('Uploading and looking for faces…'),
              ],
            ),
          if (_error != null)
            Card(
              color: Theme.of(context).colorScheme.errorContainer,
              child: ListTile(leading: const Icon(Icons.error_outline), title: Text(_error!)),
            ),
          if (_result != null)
            Align(
              alignment: Alignment.topLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: _ResultCard(api: widget.api, photo: _result!, onShowPeople: widget.onShowPerson),
              ),
            ),
        ],
      ),
    );
  }
}

class _ResultCard extends StatelessWidget {
  const _ResultCard({required this.api, required this.photo, this.onShowPeople});

  final GalleryApi api;
  final Photo photo;
  final VoidCallback? onShowPeople;

  @override
  Widget build(BuildContext context) {
    final count = photo.faces.length;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 320,
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            child: NetImage(api.url(photo.url), fit: BoxFit.contain),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              count == 0 ? 'No faces found in this photo.' : '$count ${count == 1 ? 'face' : 'faces'} found',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          if (count > 0)
            SizedBox(
              height: 72,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  for (final f in photo.faces)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ClipOval(child: SizedBox.square(dimension: 64, child: NetImage(api.url(f.thumbUrl)))),
                    ),
                ],
              ),
            ),
          if (count > 0)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(onPressed: onShowPeople, child: const Text('See people')),
            ),
        ],
      ),
    );
  }
}
