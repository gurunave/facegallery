import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../models.dart';
import '../theme.dart';
import 'net_image.dart';
import 'pebble.dart';

/// The person picked; [personId] is null for "someone new".
class PersonPick {
  const PersonPick(this.personId);
  final int? personId;
}

/// A sheet listing [people] to choose from, optionally with "Someone new".
Future<PersonPick?> showPersonPicker(
  BuildContext context, {
  required GalleryApi api,
  required String title,
  required String subtitle,
  required String faceUrl,
  required List<Person> people,
  bool allowNew = false,
}) => showModalBottomSheet<PersonPick>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  backgroundColor: Palette.of(context).paper,
  builder: (context) {
    final p = Palette.of(context);
    final t = Theme.of(context).textTheme;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.8,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
              child: Row(
                children: [
                  Pebble(size: 56, child: NetImage(api.url(faceUrl))),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: t.headlineSmall),
                        Text(subtitle, style: t.bodySmall),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (allowNew) ...[
              ListTile(
                leading: CircleAvatar(
                  backgroundColor: p.heatherSoft,
                  child: Icon(Icons.person_add_alt_outlined, color: p.heather),
                ),
                title: const Text('Someone new'),
                subtitle: const Text('Not anyone found so far'),
                onTap: () => Navigator.pop(context, const PersonPick(null)),
              ),
              Divider(height: 1, color: p.line),
            ],
            if (people.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Nobody else has been found yet.',
                  style: t.bodyMedium?.copyWith(color: p.lichen),
                ),
              )
            else
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final person in people)
                      ListTile(
                        leading: SizedBox.square(
                          dimension: 44,
                          child: Pebble(
                            size: 44,
                            child: NetImage(api.url(person.coverUrl)),
                          ),
                        ),
                        title: Text(
                          person.displayName,
                          style: person.name == null
                              ? TextStyle(color: p.lichen)
                              : null,
                        ),
                        subtitle: Text(
                          person.photoCount == 1
                              ? '1 photo'
                              : '${person.photoCount} photos',
                        ),
                        onTap: () =>
                            Navigator.pop(context, PersonPick(person.id)),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  },
);
