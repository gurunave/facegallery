import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/loader.dart';
import '../widgets/net_image.dart';
import '../widgets/pebble.dart';
import '../widgets/person_picker.dart';
import '../widgets/photo_grid.dart';

/// All photos of one person; the name can be changed from here, and the
/// person deleted. Pops `true` when the person was deleted.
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

  Future<void> _delete(PersonDetail detail) async {
    final person = detail.person;
    final count = person.photoCount;
    final shared = detail.photos
        .where((ph) => ph.faces.any((f) => f.personId != person.id))
        .length;
    String photos(int n) => n == 1 ? '1 photo' : '$n photos';
    final who = person.name ?? 'this person';
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) {
        final p = Palette.of(context);
        return AlertDialog(
          title: Text(
            person.name == null
                ? 'Delete this person?'
                : 'Delete ${person.name}?',
          ),
          content: Text(
            [
              'All ${photos(count)} with $who will be deleted from the server '
                  'and the gallery.',
              if (shared > 0)
                '${shared == 1 ? '1 of them is a group photo' : '$shared of them are group photos'}, '
                    'so other people lose ${shared == 1 ? 'it' : 'them'} too.',
              "This can't be undone.",
            ].join(' '),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: p.alert,
                foregroundColor: p.paper,
              ),
              onPressed: () => Navigator.pop(context, true),
              child: Text('Delete ${photos(count)}'),
            ),
          ],
        );
      },
    );
    if (ok != true || !mounted) return;
    try {
      await widget.api.deletePerson(person.id);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text("The photos weren't deleted. $e")),
        );
      }
    }
  }

  Future<void> _merge(Person person) async {
    List<Person> others;
    try {
      others = (await widget.api.persons())
          .where((x) => x.id != person.id)
          .toList();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text("People didn't load. $e")));
      }
      return;
    }
    if (!mounted) return;
    final pick = await showPersonPicker(
      context,
      api: widget.api,
      title: 'Same person as…',
      subtitle: 'When the same person was found twice. Their photos are put together.',
      faceUrl: person.coverUrl,
      people: others,
    );
    final into = pick?.personId;
    if (into == null || !mounted) return;
    final target = others.firstWhere((x) => x.id == into);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          'Put ${person.displayName} together with ${target.displayName}?',
        ),
        content: Text(
          'All ${person.photoCount == 1 ? 'the photo' : '${person.photoCount} photos'} of '
          '${person.displayName} move to ${target.displayName}'
          '${target.name == null && person.name != null ? ', who takes the name ${person.name}' : ''}.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Merge'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final merged = await widget.api.mergePerson(person.id, into: into);
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<bool>(
          builder: (_) => PersonPage(api: widget.api, personId: merged.id),
        ),
        result: true,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text("They weren't merged. $e")));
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
        api: widget.api,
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
                            Wrap(
                              spacing: 8,
                              children: [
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
                                  icon: const Icon(
                                    Icons.edit_outlined,
                                    size: 18,
                                  ),
                                  label: Text(
                                    person.name == null
                                        ? 'Add a name'
                                        : 'Change name',
                                  ),
                                ),
                                TextButton.icon(
                                  style: TextButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                    ),
                                    minimumSize: const Size(0, 36),
                                    visualDensity: VisualDensity.compact,
                                    foregroundColor: p.alert,
                                  ),
                                  onPressed: () => _delete(detail),
                                  icon: const Icon(
                                    Icons.delete_outline,
                                    size: 18,
                                  ),
                                  label: const Text('Delete person'),
                                ),
                                TextButton.icon(
                                  style: TextButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                    ),
                                    minimumSize: const Size(0, 36),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  onPressed: () => _merge(person),
                                  icon: const Icon(
                                    Icons.merge_outlined,
                                    size: 18,
                                  ),
                                  label: const Text('Same person as…'),
                                ),
                              ],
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
