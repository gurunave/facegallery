import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../models.dart';
import '../widgets/loader.dart';
import '../widgets/net_image.dart';
import '../widgets/photo_grid.dart';
import 'person_page.dart';

/// Everyone found so far, most photographed first.
class PeoplePage extends StatelessWidget {
  const PeoplePage({super.key, required this.api});

  final GalleryApi api;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('People')),
      body: Loader<List<Person>>(
        load: api.persons,
        builder: (context, people, reload) {
          if (people.isEmpty) {
            return ListView(children: const [
              SizedBox(height: 120),
              MessageView(icon: Icons.face_outlined, text: 'No people yet. Add a photo with faces in it.'),
            ]);
          }
          return GridView.builder(
            padding: const EdgeInsets.all(12),
            physics: const AlwaysScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 160,
              mainAxisExtent: 196,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
            ),
            itemCount: people.length,
            itemBuilder: (context, i) => _PersonTile(
              api: api,
              person: people[i],
              onTap: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => PersonPage(api: api, personId: people[i].id)),
                );
                reload(); // the person may have been renamed or lost photos
              },
            ),
          );
        },
      ),
    );
  }
}

class _PersonTile extends StatelessWidget {
  const _PersonTile({required this.api, required this.person, required this.onTap});

  final GalleryApi api;
  final Person person;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return InkWell(
      key: ValueKey('person-${person.id}'),
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Column(
          children: [
            Expanded(
              child: AspectRatio(aspectRatio: 1, child: ClipOval(child: NetImage(api.url(person.coverUrl)))),
            ),
            const SizedBox(height: 8),
            Text(person.displayName, style: text.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
            Text('${person.photoCount} ${person.photoCount == 1 ? 'photo' : 'photos'}', style: text.bodySmall),
          ],
        ),
      ),
    );
  }
}
