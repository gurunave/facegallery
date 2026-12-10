import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';

import '../api.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/face_photo.dart';
import '../widgets/net_image.dart';
import '../widgets/pebble.dart';
import '../widgets/person_picker.dart';
import 'person_page.dart';

/// One photo, large, on a dark backdrop, with the people in it below.
/// Pops `true` if the photo was deleted, hidden, shown or its faces changed.
class PhotoViewPage extends StatefulWidget {
  const PhotoViewPage({super.key, required this.api, required this.photo});

  final GalleryApi api;
  final Photo photo;

  @override
  State<PhotoViewPage> createState() => _PhotoViewPageState();
}

class _PhotoViewPageState extends State<PhotoViewPage> {
  static const _backdrop = Color(0xFF111714);
  static const _onBackdrop = Color(0xFFE4ECE8);
  static const _onBackdropSoft = Color(0xFFA3B2AB);

  Map<int, Person> _people = const {};
  int? _highlight;
  late Photo _photo = widget.photo;
  bool _changed = false;

  @override
  void initState() {
    super.initState();
    if (widget.photo.faces.isNotEmpty) _loadPeople();
  }

  void _loadPeople() {
    widget.api.persons().then((people) {
      if (mounted) {
        setState(() => _people = {for (final p in people) p.id: p});
      }
    }, onError: (_) {});
  }

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _toggleHidden() async {
    final hide = !_photo.hidden;
    try {
      final updated = await widget.api.setHidden(_photo.id, hide);
      if (!mounted) return;
      setState(() {
        _photo = updated;
        _changed = true;
      });
      _say(
        hide
            ? 'Hidden from guests. Only this app shows it.'
            : 'Guests can see this photo again.',
      );
    } catch (e) {
      if (mounted) _say("That didn't work. $e");
    }
  }

  /// Fix who a face is: someone already found, or someone new.
  Future<void> _fixFace(Face face) async {
    final choice = await showPersonPicker(
      context,
      api: widget.api,
      title: 'Who is this?',
      subtitle: 'The face moves to the person you choose.',
      faceUrl: face.thumbUrl,
      people: _people.values.where((p) => p.id != face.personId).toList(),
      allowNew: true,
    );
    if (choice == null || !mounted) return;
    try {
      final updated = await widget.api.moveFace(face.id, choice.personId);
      if (!mounted) return;
      setState(() {
        _photo = updated;
        _changed = true;
      });
      _loadPeople();
    } catch (e) {
      if (mounted) _say("That didn't work. $e");
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this photo?'),
        content: const Text(
          'It is removed from Photos and from everyone it was filed under.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep photo'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Palette.of(context).alert,
              foregroundColor: Palette.of(context).paper,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete photo'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await widget.api.deletePhoto(widget.photo.id);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text("The photo wasn't deleted. $e")));
      }
    }
  }

  Future<void> _openPerson(int personId) async {
    final deleted = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PersonPage(api: widget.api, personId: personId),
      ),
    );
    // Deleting the person deleted this photo too.
    if (deleted == true && mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final photo = _photo;
    final t = Theme.of(context).textTheme;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.pop(context, _changed);
      },
      child: Scaffold(
        backgroundColor: _backdrop,
        appBar: AppBar(
          backgroundColor: _backdrop,
          foregroundColor: _onBackdrop,
          iconTheme: const IconThemeData(color: _onBackdrop),
          title: photo.hidden
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.visibility_off_outlined,
                      size: 18,
                      color: _onBackdropSoft,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Hidden from guests',
                      style: t.labelLarge?.copyWith(color: _onBackdropSoft),
                    ),
                  ],
                )
              : null,
          actions: [
            IconButton(
              tooltip: photo.hidden ? 'Show to guests' : 'Hide from guests',
              icon: Icon(
                photo.hidden
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
              ),
              color: _onBackdrop,
              onPressed: _toggleHidden,
            ),
            IconButton(
              tooltip: 'Delete photo',
              icon: const Icon(Icons.delete_outline),
              color: _onBackdrop,
              onPressed: _delete,
            ),
            const SizedBox(width: 4),
          ],
        ),
        body: Column(
          children: [
            Expanded(
              child: InteractiveViewer(
                maxScale: 5,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Hero(
                    tag: 'photo-${photo.id}',
                    child: FacePhoto(
                      image: NetImage(
                        widget.api.url(photo.url),
                        fit: BoxFit.fill,
                      ),
                      width: photo.width,
                      height: photo.height,
                      faces: _highlight == null
                          ? const []
                          : photo.faces
                                .where((f) => f.id == _highlight)
                                .toList(),
                      highlightFaceId: _highlight,
                    ),
                  ),
                ),
              ),
            ),
            if (photo.faces.isNotEmpty)
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'In this photo',
                        style: t.titleMedium?.copyWith(color: _onBackdrop),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Wrong person? Hold their face to fix it.',
                        style: t.bodySmall?.copyWith(color: _onBackdropSoft),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 108,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: photo.faces.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 14),
                          itemBuilder: (context, i) {
                            final f = photo.faces[i];
                            final person = _people[f.personId];
                            final name =
                                person?.displayName ?? 'Person ${f.personId}';
                            return MouseRegion(
                              onEnter: (_) => setState(() => _highlight = f.id),
                              onExit: (_) => setState(() => _highlight = null),
                              child: GestureDetector(
                                onTapDown: (_) =>
                                    setState(() => _highlight = f.id),
                                onTapCancel: () =>
                                    setState(() => _highlight = null),
                                onTap: () => _openPerson(f.personId),
                                onLongPress: () {
                                  setState(() => _highlight = null);
                                  _fixFace(f);
                                },
                                child: Semantics(
                                  button: true,
                                  label: 'Open $name',
                                  customSemanticsActions: {
                                    CustomSemanticsAction(
                                      label: 'Change who this is',
                                    ): () =>
                                        _fixFace(f),
                                  },
                                  child: SizedBox(
                                    width: 72,
                                    child: Column(
                                      children: [
                                        Pebble(
                                          size: 64,
                                          selected: _highlight == f.id,
                                          child: NetImage(
                                            widget.api.url(f.thumbUrl),
                                          ),
                                        ),
                                        const SizedBox(height: 8),
                                        Text(
                                          name,
                                          style: t.labelMedium?.copyWith(
                                            color: person?.name == null
                                                ? _onBackdropSoft
                                                : _onBackdrop,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
