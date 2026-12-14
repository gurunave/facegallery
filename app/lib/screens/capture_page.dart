import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../booth/booth_page.dart';
import '../dslr/dslr_page.dart';
import '../models.dart';
import '../team_session.dart';
import '../theme.dart';
import '../widgets/face_photo.dart';
import '../widgets/net_image.dart';
import '../widgets/page_header.dart';
import '../widgets/pebble.dart';
import 'person_page.dart';
import 'settings_page.dart';

/// Take or choose a photo and upload it; shows who was found in it.
class CapturePage extends StatefulWidget {
  const CapturePage({super.key, required this.session, this.picker});

  final TeamSession session;
  final ImagePicker? picker;

  @override
  State<CapturePage> createState() => _CapturePageState();
}

class _CapturePageState extends State<CapturePage> {
  late final ImagePicker _picker = widget.picker ?? ImagePicker();
  GalleryApi get _api => widget.session.api;
  Uint8List? _bytes; // the picked photo, shown straight away
  bool _uploading = false;
  Photo? _result;
  Map<int, Person> _people = const {};
  String? _error;

  Future<void> _pick(ImageSource source) async {
    final XFile? file;
    try {
      // Phone photos are large; 2048 px is plenty for face recognition.
      file = await _picker.pickImage(
        source: source,
        maxWidth: 2048,
        maxHeight: 2048,
        imageQuality: 90,
      );
    } catch (e) {
      setState(() {
        _error = source == ImageSource.camera
            ? "The camera didn't open. Check that the app is allowed to use it."
            : "Your photos didn't open. Check that the app is allowed to see them.";
      });
      return;
    }
    if (file == null) return;
    await upload(await file.readAsBytes(), file.name);
  }

  /// Uploads image bytes and shows the result.
  Future<void> upload(Uint8List bytes, String name) async {
    setState(() {
      _bytes = bytes;
      _uploading = true;
      _error = null;
      _result = null;
    });
    try {
      final photo = await _api.uploadPhoto(bytes, name);
      final people = photo.faces.isEmpty ? <Person>[] : await _api.persons();
      if (!mounted) return;
      setState(() {
        _result = photo;
        _people = {for (final p in people) p.id: p};
      });
    } on ApiException catch (e) {
      if (e.notOnTeam || e.waitingForApproval) {
        // The host removed this phone: the app goes back to asking for access.
        await widget.session.refresh();
      }
      if (mounted) setState(() => _error = "The photo wasn't uploaded. $e");
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = "The photo wasn't uploaded: the server didn't answer. Check the phone's internet connection, then try again.",
        );
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final t = Theme.of(context).textTheme;
    final busy = _uploading;
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 32),
          child: ContentColumn(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PageHeader(
                  title: 'Add a photo',
                  subtitle: 'The faces in it are found, and the photo is filed under each person.',
                  trailing: IconButton(
                    tooltip: 'Settings',
                    icon: const Icon(Icons.settings_outlined),
                    color: p.lichen,
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => SettingsPage(session: widget.session),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: _Viewfinder(
                    api: _api,
                    bytes: _bytes,
                    uploading: busy,
                    result: _result,
                  ),
                ),
                const SizedBox(height: 16),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: busy
                              ? null
                              : () => _pick(ImageSource.camera),
                          icon: const Icon(
                            Icons.photo_camera_outlined,
                            size: 20,
                          ),
                          label: const Text('Take photo'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: busy
                              ? null
                              : () => _pick(ImageSource.gallery),
                          icon: const Icon(
                            Icons.photo_library_outlined,
                            size: 20,
                          ),
                          label: const Text('Choose photo'),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                  child: _ModeEntry(
                    icon: Icons.settings_remote_outlined,
                    title: 'Photo booth',
                    body:
                        'Put the phone on a tripod and take photos with a '
                        'Bluetooth remote. Each photo uploads by itself.',
                    onOpen: busy
                        ? null
                        : () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) =>
                                  BoothPage(session: widget.session),
                            ),
                          ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                  child: _ModeEntry(
                    icon: Icons.camera_outlined,
                    title: 'DSLR mode',
                    body:
                        'Shoot with a camera that sends its photos to this '
                        'phone (Wi-Fi app or USB cable). Each new photo '
                        'uploads by itself.',
                    onOpen: busy
                        ? null
                        : () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => DslrPage(session: widget.session),
                            ),
                          ),
                  ),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                    child: DecoratedBox(
                      decoration: ShapeDecoration(
                        color: p.alertSoft,
                        shape: RoundedSuperellipseBorder(
                          borderRadius: BorderRadius.circular(18),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(Icons.error_outline, color: p.alert, size: 20),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _error!,
                                    style: t.bodyMedium?.copyWith(
                                      color: p.alert,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (_result != null)
                  _Found(api: _api, photo: _result!, people: _people),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The photo frame: an invitation when empty, the photo breathing softly
/// while it uploads, then the photo with its faces outlined.
class _Viewfinder extends StatefulWidget {
  const _Viewfinder({
    required this.api,
    required this.bytes,
    required this.uploading,
    required this.result,
  });

  final GalleryApi api;
  final Uint8List? bytes;
  final bool uploading;
  final Photo? result;

  @override
  State<_Viewfinder> createState() => _ViewfinderState();
}

class _ViewfinderState extends State<_Viewfinder>
    with SingleTickerProviderStateMixin {
  late final AnimationController _breath = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncBreath();
  }

  @override
  void didUpdateWidget(_Viewfinder old) {
    super.didUpdateWidget(old);
    _syncBreath();
  }

  void _syncBreath() {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (widget.uploading && !reduceMotion) {
      if (!_breath.isAnimating) _breath.repeat(reverse: true);
    } else {
      _breath.stop();
      _breath.value = widget.uploading ? 1 : 0;
    }
  }

  @override
  void dispose() {
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final t = Theme.of(context).textTheme;
    final radius = BorderRadius.circular(30);
    Widget content;
    final result = widget.result;
    if (result != null) {
      content = Padding(
        padding: const EdgeInsets.all(12),
        child: FacePhoto(
          image: widget.bytes != null
              ? Image.memory(
                  widget.bytes!,
                  fit: BoxFit.fill,
                  gaplessPlayback: true,
                )
              : NetImage(widget.api.url(result.url), fit: BoxFit.fill),
          width: result.width,
          height: result.height,
          faces: result.faces,
        ),
      );
    } else if (widget.bytes != null) {
      content = Stack(
        fit: StackFit.expand,
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Opacity(
              opacity: 0.55,
              child: Image.memory(
                widget.bytes!,
                fit: BoxFit.contain,
                gaplessPlayback: true,
              ),
            ),
          ),
          Center(
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: p.paper,
                shape: const StadiumBorder(),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 10,
                ),
                child: Text(
                  'Looking for faces…',
                  style: t.labelLarge?.copyWith(color: p.ink),
                ),
              ),
            ),
          ),
        ],
      );
    } else {
      content = Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.center_focus_weak_outlined, size: 40, color: p.lichen),
              const SizedBox(height: 14),
              Text(
                'Your photo appears here',
                style: t.titleMedium?.copyWith(color: p.ink),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 4),
              Text(
                'Group photos work well. Faces turned towards the camera are easiest to recognise.',
                style: t.bodySmall,
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    return Semantics(
      liveRegion: true,
      label: widget.uploading ? 'Uploading photo and looking for faces' : null,
      child: AnimatedBuilder(
        animation: _breath,
        builder: (context, child) {
          final b = Curves.easeInOut.transform(_breath.value);
          return DecoratedBox(
            decoration: ShapeDecoration(
              color: p.paper,
              shape: RoundedSuperellipseBorder(
                borderRadius: radius,
                side: BorderSide(
                  color: Color.lerp(
                    p.line,
                    p.heather,
                    widget.uploading ? 0.35 + 0.65 * b : 0,
                  )!,
                  width: widget.uploading ? 1.5 + 1.5 * b : 1.2,
                ),
              ),
            ),
            child: child,
          );
        },
        child: ClipRSuperellipse(
          borderRadius: radius,
          child: AspectRatio(
            aspectRatio: 4 / 3,
            child: AnimatedSwitcher(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 260),
              child: KeyedSubtree(
                key: ValueKey(
                  result?.id ?? (widget.bytes == null ? 'empty' : 'busy'),
                ),
                child: content,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Who was found in the photo just uploaded.
class _Found extends StatelessWidget {
  const _Found({required this.api, required this.photo, required this.people});

  final GalleryApi api;
  final Photo photo;
  final Map<int, Person> people;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final t = Theme.of(context).textTheme;
    final count = photo.faces.length;
    if (count == 0) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('No faces found', style: t.headlineSmall),
            const SizedBox(height: 6),
            Text(
              "The photo is saved under Photos. To file it under people, try one where faces are clear and turned towards the camera.",
              style: t.bodyMedium?.copyWith(color: p.lichen),
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            count == 1 ? 'Filed under 1 person' : 'Filed under $count people',
            style: t.headlineSmall,
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 18,
            runSpacing: 18,
            children: [
              for (final f in photo.faces)
                _FoundFace(api: api, face: f, person: people[f.personId]),
            ],
          ),
        ],
      ),
    );
  }
}

class _FoundFace extends StatelessWidget {
  const _FoundFace({
    required this.api,
    required this.face,
    required this.person,
  });

  final GalleryApi api;
  final Face face;
  final Person? person;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final t = Theme.of(context).textTheme;
    final isNew = person != null && person!.photoCount == 1;
    final name = person?.displayName ?? 'Person ${face.personId}';
    return SizedBox(
      width: 84,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => PersonPage(api: api, personId: face.personId),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              Pebble(
                size: 72,
                child: NetImage(api.url(face.thumbUrl), semanticLabel: name),
              ),
              const SizedBox(height: 8),
              Text(
                name,
                style: t.titleSmall,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 2),
              if (isNew)
                DecoratedBox(
                  decoration: ShapeDecoration(
                    color: p.heatherSoft,
                    shape: const StadiumBorder(),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 1,
                    ),
                    child: Text(
                      'New',
                      style: t.labelSmall?.copyWith(color: p.ink),
                    ),
                  ),
                )
              else if (person != null)
                Text(
                  '${person!.photoCount} photos',
                  style: t.bodySmall,
                  maxLines: 1,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Opens the photo booth: tripod, Bluetooth remote, automatic uploads.
class _ModeEntry extends StatelessWidget {
  const _ModeEntry({
    required this.icon,
    required this.title,
    required this.body,
    required this.onOpen,
  });

  final IconData icon;
  final String title;
  final String body;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final t = Theme.of(context).textTheme;
    return Material(
      color: p.paper,
      shape: RoundedSuperellipseBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: p.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
          child: Row(
            children: [
              Icon(icon, color: p.eucalyptus),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: t.titleMedium),
                    const SizedBox(height: 2),
                    Text(body, style: t.bodySmall),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, color: p.lichen),
            ],
          ),
        ),
      ),
    );
  }
}
