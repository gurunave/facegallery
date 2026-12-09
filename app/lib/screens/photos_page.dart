import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../models.dart';
import '../widgets/loader.dart';
import '../widgets/page_header.dart';
import '../widgets/photo_grid.dart';

/// Every uploaded photo, newest first, grouped by the day it was added.
class PhotosPage extends StatelessWidget {
  const PhotosPage({super.key, required this.api, this.onAddPhoto, this.now});

  final GalleryApi api;
  final VoidCallback? onAddPhoto;

  /// For tests; defaults to the current time.
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Loader<List<Photo>>(
          load: () => api.photos(limit: 200),
          serverUrl: api.baseUrl,
          builder: (context, photos, reload) {
            if (photos.isEmpty) {
              return ListView(
                children: [
                  const PageHeader(title: 'Photos'),
                  MessageView(
                    icon: Icons.photo_library_outlined,
                    title: 'No photos yet',
                    text: 'Photos you add appear here, newest first.',
                    actionLabel: 'Add a photo',
                    onAction: onAddPhoto,
                  ),
                ],
              );
            }
            final days = <DateTime, List<Photo>>{};
            for (final photo in photos) {
              final local = photo.createdAt.toLocal();
              days
                  .putIfAbsent(
                    DateTime(local.year, local.month, local.day),
                    () => [],
                  )
                  .add(photo);
            }
            final t = Theme.of(context).textTheme;
            return CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverToBoxAdapter(
                  child: PageHeader(
                    title: 'Photos',
                    subtitle:
                        '${photos.length} ${photos.length == 1 ? 'photo' : 'photos'}',
                  ),
                ),
                for (final entry in days.entries) ...[
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(24, 12, 24, 12),
                      child: Semantics(
                        header: true,
                        child: Text(
                          dayLabel(entry.key, now ?? DateTime.now()),
                          style: t.titleLarge,
                        ),
                      ),
                    ),
                  ),
                  PhotoGridSliver(
                    api: api,
                    photos: entry.value,
                    onChanged: reload,
                  ),
                  const SliverToBoxAdapter(child: SizedBox(height: 16)),
                ],
                const SliverToBoxAdapter(child: SizedBox(height: 16)),
              ],
            );
          },
        ),
      ),
    );
  }
}

const _weekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];
const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

/// "Today", "Yesterday", "Monday 7 December", or with the year if it isn't this year.
String dayLabel(DateTime day, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  final base =
      '${_weekdays[day.weekday - 1]} ${day.day} ${_months[day.month - 1]}';
  return day.year == now.year ? base : '$base ${day.year}';
}
