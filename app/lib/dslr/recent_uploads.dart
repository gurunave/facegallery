import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../theme.dart';

/// A photo this phone uploaded a moment ago.
class RecentUpload {
  RecentUpload(this.id, this.name, this.bytes);

  /// The photo's number on the server.
  final int id;
  final String name;

  /// The copy that was uploaded, for the small picture.
  final Uint8List bytes;

  /// A highlight: starred photos can be the only ones on the live screen.
  bool starred = false;

  /// Taken off the gallery and the live screen (the host can put it back).
  bool removed = false;
}

/// The last photos this phone uploaded, newest first.
class RecentUploads extends ChangeNotifier {
  RecentUploads({this.keep = 12});

  /// How many to remember; older ones drop off.
  final int keep;
  final List<RecentUpload> _items = [];

  List<RecentUpload> get items => List.unmodifiable(_items);

  void add(int id, String name, List<int> bytes) {
    // The server answers with the photo it already has when one is sent twice.
    _items.removeWhere((r) => r.id == id);
    _items.insert(
      0,
      RecentUpload(
        id,
        name,
        bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
      ),
    );
    if (_items.length > keep) _items.removeRange(keep, _items.length);
    notifyListeners();
  }

  void changed() => notifyListeners();
}

/// A row of the last uploads. Tap one to star it or take it off the gallery.
class RecentStrip extends StatelessWidget {
  const RecentStrip({super.key, required this.recent, required this.api});

  final RecentUploads recent;
  final GalleryApi api;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final t = Theme.of(context).textTheme;
    return ListenableBuilder(
      listenable: recent,
      builder: (context, _) {
        final items = recent.items;
        if (items.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text('Last photos', style: t.titleSmall),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 96,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                itemCount: items.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, i) => _Thumb(
                  key: ValueKey('recent-${items[i].id}'),
                  item: items[i],
                  onTap: () => _open(context, items[i]),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
              child: Text(
                'Tap a photo to star it or to take it off the gallery.',
                style: sans(13, color: p.lichen),
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _open(BuildContext context, RecentUpload item) =>
      showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (_) => _PhotoSheet(item: item, recent: recent, api: api),
      );
}

class _Thumb extends StatelessWidget {
  const _Thumb({super.key, required this.item, required this.onTap});

  final RecentUpload item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Semantics(
      button: true,
      label:
          '${item.name}${item.starred ? ", starred" : ""}${item.removed ? ", taken off the gallery" : ""}',
      child: GestureDetector(
        onTap: onTap,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: SizedBox(
            width: 96,
            height: 96,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Opacity(
                  opacity: item.removed ? 0.35 : 1,
                  child: Image.memory(
                    item.bytes,
                    fit: BoxFit.cover,
                    cacheWidth: 240,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => ColoredBox(
                      color: p.line,
                      child: Icon(Icons.photo_outlined, color: p.lichen),
                    ),
                  ),
                ),
                if (item.removed)
                  Center(
                    child: Icon(Icons.visibility_off_outlined, color: p.ink),
                  ),
                if (item.starred)
                  const Positioned(
                    top: 4,
                    right: 4,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Color(0xCC000000),
                        shape: BoxShape.circle,
                      ),
                      child: Padding(
                        padding: EdgeInsets.all(3),
                        child: Icon(
                          Icons.star_rounded,
                          size: 16,
                          color: Color(0xFFFFD45C),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PhotoSheet extends StatefulWidget {
  const _PhotoSheet({
    required this.item,
    required this.recent,
    required this.api,
  });

  final RecentUpload item;
  final RecentUploads recent;
  final GalleryApi api;

  @override
  State<_PhotoSheet> createState() => _PhotoSheetState();
}

class _PhotoSheetState extends State<_PhotoSheet> {
  bool _busy = false;
  String? _error;

  Future<void> _change({bool? starred, bool? removed}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.updatePhoto(
        widget.item.id,
        starred: starred,
        hidden: removed,
      );
      if (starred != null) widget.item.starred = starred;
      if (removed != null) widget.item.removed = removed;
      widget.recent.changed();
    } on ApiException catch (e) {
      _error = e.notOnTeam
          ? "The server didn't allow it. It may need an update, or this "
                'phone is no longer on the team.'
          : e.toString();
    } catch (_) {
      _error = "The server didn't answer. Check the phone's Wi-Fi.";
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final item = widget.item;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 300),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: Image.memory(
                  item.bytes,
                  fit: BoxFit.contain,
                  cacheWidth: 900,
                  errorBuilder: (_, _, _) => const SizedBox(height: 80),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(item.name, style: sans(13, color: p.lichen)),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_error!, style: sans(14, color: p.alert)),
              ),
            const SizedBox(height: 4),
            ListTile(
              contentPadding: EdgeInsets.zero,
              enabled: !_busy,
              leading: Icon(
                item.starred ? Icons.star_rounded : Icons.star_outline_rounded,
              ),
              title: Text(item.starred ? 'Remove the star' : 'Star this photo'),
              subtitle: const Text(
                'Starred photos are the highlights, on the gallery and the live screen.',
              ),
              onTap: () => _change(starred: !item.starred),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              enabled: !_busy,
              leading: Icon(
                item.removed
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
              ),
              title: Text(
                item.removed
                    ? 'Put it back on the gallery'
                    : 'Take it off the gallery',
              ),
              subtitle: Text(
                item.removed
                    ? 'Guests and the live screen see it again.'
                    : 'For blinks and bad shots. Guests and the live screen '
                          "don't see it any more; it isn't deleted.",
              ),
              onTap: () => _change(removed: !item.removed),
            ),
          ],
        ),
      ),
    );
  }
}
