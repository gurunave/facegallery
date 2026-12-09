import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/loader.dart';
import '../widgets/net_image.dart';
import '../widgets/pebble.dart';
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
        title: Text(person.name == null ? 'Add a name' : 'Change name'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(hintText: 'Name'),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Save name'),
          ),
        ],
      ),
    );
    if (name == null) return;
    try {
      await widget.api.renamePerson(
        person.id,
        name.trim().isEmpty ? null : name.trim(),
      );
      setState(() => _loaderKey = UniqueKey());
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text("The name wasn't saved. $e")));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(),
      body: Loader<PersonDetail>(
        key: _loaderKey,
        load: () => widget.api.person(widget.personId),
        serverUrl: widget.api.baseUrl,
        builder: (context, detail, reload) {
          final person = detail.person;
          return CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 4, 24, 24),
                  child: Row(
                    children: [
                      Pebble(
                        size: 88,
                        child: NetImage(widget.api.url(person.coverUrl)),
                      ),
                      const SizedBox(width: 18),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Semantics(
                              header: true,
                              child: Text(
                                person.displayName,
                                style: t.headlineMedium?.copyWith(
                                  color: person.name == null ? p.lichen : p.ink,
                                ),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${person.photoCount} ${person.photoCount == 1 ? 'photo' : 'photos'}',
                              style: t.bodyMedium?.copyWith(color: p.lichen),
                            ),
                            const SizedBox(height: 6),
                            TextButton.icon(
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.only(
                                  left: 0,
                                  right: 10,
                                ),
                                minimumSize: const Size(0, 36),
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: () => _rename(person),
                              icon: const Icon(Icons.edit_outlined, size: 18),
                              label: Text(
                                person.name == null
                                    ? 'Add a name'
                                    : 'Change name',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (detail.photos.isEmpty)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: MessageView(
                    icon: Icons.photo_outlined,
                    title: 'No photos of this person any more',
                  ),
                )
              else
                PhotoGridSliver(
                  api: widget.api,
                  photos: detail.photos,
                  onChanged: reload,
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 32)),
            ],
          );
        },
      ),
    );
  }
}
