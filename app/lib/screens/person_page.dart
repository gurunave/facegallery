import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/loader.dart';
import '../widgets/net_image.dart';
import '../widgets/pebble.dart';
import '../widgets/photo_grid.dart';

/// All photos of one person. Read-only: names, merging and deleting are done
/// by the host on the admin page.
class PersonPage extends StatefulWidget {
  const PersonPage({super.key, required this.api, required this.personId});

  final GalleryApi api;
  final int personId;

  @override
  State<PersonPage> createState() => _PersonPageState();
}

class _PersonPageState extends State<PersonPage> {
  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(),
      body: Loader<PersonDetail>(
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
