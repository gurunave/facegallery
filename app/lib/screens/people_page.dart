import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/loader.dart';
import '../widgets/net_image.dart';
import '../widgets/page_header.dart';
import '../widgets/pebble.dart';
import '../widgets/photo_grid.dart';
import 'person_page.dart';

/// Everyone found so far, most photographed first.
class PeoplePage extends StatelessWidget {
  const PeoplePage({super.key, required this.api, this.onAddPhoto});

  final GalleryApi api;
  final VoidCallback? onAddPhoto;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Loader<List<Person>>(
          load: api.persons,
          api: api,
          builder: (context, people, reload) {
            if (people.isEmpty) {
              return ListView(
                children: [
                  const PageHeader(title: 'People'),
                  MessageView(
                    icon: Icons.face_outlined,
                    title: 'No one here yet',
                    text: 'Add a photo with people in it, and each person appears here with all their photos.',
                    actionLabel: 'Add a photo',
                    onAction: onAddPhoto,
                  ),
                ],
              );
            }
            final named = people.where((p) => p.name != null).length;
            return CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverToBoxAdapter(
                  child: PageHeader(
                    title: 'People',
                    subtitle: named == people.length
                        ? _count(people.length, 'person', 'people')
                        : '${_count(people.length, 'person', 'people')}. Open someone to give them a name.',
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
                  sliver: SliverGrid.builder(
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 150,
                          childAspectRatio:
                              0.74, // pebble plus two lines of text
                          crossAxisSpacing: 8,
                          mainAxisSpacing: 12,
                        ),
                    itemCount: people.length,
                    itemBuilder: (context, i) => _PersonTile(
                      api: api,
                      person: people[i],
                      onTap: () async {
                        await Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) =>
                                PersonPage(api: api, personId: people[i].id),
                          ),
                        );
                        reload(); // the person may have been renamed or lost photos
                      },
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

String _count(int n, String one, String many) => '$n ${n == 1 ? one : many}';

class _PersonTile extends StatelessWidget {
  const _PersonTile({
    required this.api,
    required this.person,
    required this.onTap,
  });

  final GalleryApi api;
  final Person person;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final t = Theme.of(context).textTheme;
    final named = person.name != null;
    return InkWell(
      key: ValueKey('person-${person.id}'),
      borderRadius: BorderRadius.circular(24),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          children: [
            Expanded(child: Pebble(child: NetImage(api.url(person.coverUrl)))),
            const SizedBox(height: 10),
            Text(
              person.displayName,
              style: t.titleMedium?.copyWith(color: named ? p.ink : p.lichen),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              _count(person.photoCount, 'photo', 'photos'),
              style: t.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}
