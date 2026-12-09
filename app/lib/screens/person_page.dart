import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../models.dart';
import '../widgets/loader.dart';
import '../widgets/net_image.dart';
import '../widgets/photo_grid.dart';

/// All photos of one person; the name can be changed from here.
class PersonPage extends StatefulWidget {
  const PersonPage({super.key, required this.api, required this.personId});

  final GalleryApi api;
  final int personId;

  @override
  State<PersonPage> createState() => _PersonPageState();
}

class _PersonPageState extends State<PersonPage> {
  Key _loaderKey = UniqueKey();

  Future<void> _rename(Person person) async {
    final controller = TextEditingController(text: person.name ?? '');
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Name this person'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Name'),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, controller.text), child: const Text('Save')),
        ],
      ),
    );
    if (name == null) return;
    try {
      await widget.api.renamePerson(person.id, name.trim().isEmpty ? null : name.trim());
      setState(() => _loaderKey = UniqueKey());
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not rename: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Loader<PersonDetail>(
      key: _loaderKey,
      load: () => widget.api.person(widget.personId),
      builder: (context, detail, reload) {
        final person = detail.person;
        return Scaffold(
          appBar: AppBar(
            title: Row(
              children: [
                ClipOval(child: SizedBox.square(dimension: 36, child: NetImage(widget.api.url(person.coverUrl)))),
                const SizedBox(width: 12),
                Expanded(child: Text(person.displayName, overflow: TextOverflow.ellipsis)),
              ],
            ),
            actions: [
              IconButton(
                tooltip: 'Rename',
                icon: const Icon(Icons.edit_outlined),
                onPressed: () => _rename(person),
              ),
            ],
          ),
          body: detail.photos.isEmpty
              ? const MessageView(icon: Icons.photo_outlined, text: 'No photos of this person any more.')
              : PhotoGrid(api: widget.api, photos: detail.photos, onChanged: reload),
        );
      },
    );
  }
}
