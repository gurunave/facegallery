import 'dart:async';
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../api.dart';
import '../booth/upload_queue.dart';
import '../team_session.dart';
import '../theme.dart';
import '../widgets/page_header.dart';
import 'camera_link.dart';
import 'gallery_watcher.dart';
import 'phone_gallery.dart';
import 'recent_uploads.dart';

/// DSLR mode: photos that arrive in the phone's gallery from a camera
/// (by its Wi-Fi app or a USB cable) are uploaded one by one, as they come.
class DslrPage extends StatefulWidget {
  const DslrPage({
    super.key,
    required this.session,
    this.gallery,
    this.keepAwake = true,
    this.every = const Duration(seconds: 2),
    this.pickPhotos,
  });

  /// Lets the photographer choose photos from the phone; the phone's own
  /// photo picker when null.
  final Future<List<PickedPhoto>> Function()? pickPhotos;

  final TeamSession session;

  /// The phone's gallery; the real one when null.
  final PhoneGallery? gallery;

  /// Keeps the screen on while the page is open.
  final bool keepAwake;

  /// How often to look for new photos.
  final Duration every;

  @override
  State<DslrPage> createState() => DslrPageState();
}

class DslrPageState extends State<DslrPage> {
  late final PhoneGallery _gallery = widget.gallery ?? DevicePhoneGallery();
  late final GalleryWatcher watcher = GalleryWatcher(
    gallery: _gallery,
    every: widget.every,
    upload: (item, bytes) async {
      final photo = await widget.session.api.uploadPhoto(
        bytes,
        _jpegName(item.name),
      );
      recent.add(photo.id, item.name, bytes);
    },
    // The copy made from the camera has done its job: free the phone's space,
    // unless the photographer wants to keep the photos on the phone too.
    onUploaded: (item) {
      if (!_keepCopies) camera?.deleteCopy(item.id);
    },
  );

  /// The last photos uploaded from this page, for the strip.
  final RecentUploads recent = RecentUploads();

  /// Battery and free space, looked at every half minute.
  PhoneHealth? _health;
  int _ticks = 0;
  String _notice = '';

  /// The camera on the USB port; not used in tests, which bring their own gallery.
  late final CameraLink? camera = widget.gallery == null ? CameraLink() : null;

  /// Keep the photos copied from the camera on the phone after they upload.
  bool _keepCopies = false;
  static const _keepKey = 'dslr_keep_copies';

  GalleryAccess? _access;
  List<GalleryAlbum> _albums = const [];

  // The alarm: a beep and a buzz while the cable is out or uploads are stuck.
  Timer? _watchdog;
  bool _wasLive = false;
  DateTime? _cableOutSince;
  DateTime? _stuckSince;
  int _uploadedBefore = 0;
  String? _alarm;
  bool _silenced = false;
  DateTime? _lastBeep;
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    watcher.addListener(_changed);
    camera?.addListener(_changed);
    if (camera != null) {
      _watchdog = Timer.periodic(const Duration(seconds: 1), (_) => _watch());
    }
    if (widget.keepAwake) WakelockPlus.enable().ignore();
    _loadKeep();
    _begin();
  }

  Future<void> _loadKeep() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final keep = prefs.getBool(_keepKey) ?? false;
      if (mounted && keep != _keepCopies) setState(() => _keepCopies = keep);
    } catch (_) {}
  }

  Future<void> _setKeep(bool keep) async {
    setState(() => _keepCopies = keep);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_keepKey, keep);
    } catch (_) {}
  }

  void _changed() {
    if (mounted) setState(() {});
    // Photos from the camera land in "Face Gallery" on the phone: with another
    // folder chosen they would be missed, so watch every folder.
    if ((camera?.connected ?? false) && watcher.albumId != null) {
      _chooseAlbum(null);
    }
    final lost = watcher.queue.shots.any(
      (s) =>
          s.lastError is ApiException &&
          ((s.lastError as ApiException).notOnTeam ||
              (s.lastError as ApiException).waitingForApproval),
    );
    if (lost) widget.session.refresh().ignore();
  }

  Future<void> _begin() async {
    GalleryAccess access;
    try {
      access = await _gallery.askAccess();
    } catch (_) {
      access = GalleryAccess.none;
    }
    if (!mounted) return;
    setState(() => _access = access);
    if (access == GalleryAccess.none) return;
    try {
      final albums = await _gallery.albums();
      if (mounted) setState(() => _albums = albums);
    } catch (_) {}
    await watcher.start();
    // After the watcher: a photo copied from the camera is then seen as new.
    await camera?.start();
    _notice = _noticeText();
    await camera?.background(true, _notice);
  }

  /// The line in the phone's notification while uploading carries on.
  String _noticeText() {
    final q = watcher.queue;
    if (_paused) return 'Paused';
    final waiting = q.pending > 0 ? ', ${q.pending} waiting' : '';
    return q.uploaded == 0 && q.pending == 0
        ? 'Waiting for photos from the camera'
        : '${_photos(q.uploaded)} uploaded$waiting';
  }

  /// Older photos, or ones from another app: choose them and they upload too.
  Future<void> _sendFromPhone() async {
    final List<PickedPhoto> picked;
    try {
      picked = await (widget.pickPhotos ?? _pickWithPhone)();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("The phone's photos didn't open.")),
      );
      return;
    }
    if (!mounted || picked.isEmpty) return;
    for (final photo in picked) {
      watcher.addPicked(photo.name, photo.read);
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '${_photos(picked.length)} added${_paused ? "; ${picked.length == 1 ? "it goes" : "they go"} when you resume" : ""}.',
        ),
      ),
    );
  }

  static Future<List<PickedPhoto>> _pickWithPhone() async {
    // Phone photos are large; 2048 px is plenty for the gallery.
    final files = await ImagePicker().pickMultiImage(
      maxWidth: 2048,
      maxHeight: 2048,
      imageQuality: 90,
    );
    return [for (final f in files) PickedPhoto(f.name, f.readAsBytes)];
  }

  bool get _paused => watcher.paused;

  /// Paused: nothing uploads, and photos taken meanwhile are never sent.
  Future<void> _setPaused(bool paused) async {
    watcher.paused = paused;
    await camera?.setPaused(paused);
    if (mounted) setState(() {});
  }

  /// Once a second: is the cable out, or are uploads stuck? Then beep until it's fixed.
  void _watch() {
    final c = camera;
    if (c == null || !mounted) return;
    final now = DateTime.now();
    final q = watcher.queue;
    if (_ticks++ % 30 == 0) {
      c.health().then((h) {
        if (mounted && h != null) setState(() => _health = h);
      });
    }
    final notice = _noticeText();
    if (notice != _notice) {
      _notice = notice;
      c.background(true, notice);
    }
    if (c.state == 'live') {
      _wasLive = true;
      _cableOutSince = null;
    } else if (_wasLive) {
      _cableOutSince ??= now;
    }
    if (q.uploaded != _uploadedBefore || q.pending == 0 || _paused) {
      _uploadedBefore = q.uploaded;
      _stuckSince = null;
    } else {
      _stuckSince ??= now;
    }
    String? alarm;
    if (!_paused &&
        _cableOutSince != null &&
        now.difference(_cableOutSince!) > const Duration(seconds: 10)) {
      alarm = 'The camera cable is out. Photos are not being copied.';
    } else if (_stuckSince != null &&
        now.difference(_stuckSince!) > const Duration(seconds: 60)) {
      alarm = "Photos aren't uploading. Check the phone's Wi-Fi.";
    } else if (_health?.almostFull ?? false) {
      alarm =
          'This phone is almost full (${_health!.freeText}). Free some space'
          '${_keepCopies ? ', or turn off "Keep photos on this phone"' : ''}.';
    } else if (_health?.batteryLow ?? false) {
      alarm = 'The phone battery is low (${_health!.battery}%). Plug it in.';
    }
    if (alarm == null) _silenced = false;
    if (alarm != _alarm) setState(() => _alarm = alarm);
    if (alarm != null &&
        !_silenced &&
        (_lastBeep == null ||
            now.difference(_lastBeep!) > const Duration(seconds: 5))) {
      _lastBeep = now;
      c.alarm();
    }
  }

  /// A safety net: copy photos that are on the card again, and upload them.
  Future<void> _sendMissed() async {
    final count = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Send photos from the card again'),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(
              "For photos that didn't arrive. Photos the gallery already has "
              'are not added twice.',
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, 20),
            child: const Text('The last 20 photos'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, 100),
            child: const Text('The last 100 photos'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, 0),
            child: const Text('Every photo on the card'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (count == null || !mounted) return;
    final started = await camera?.sendAgain(count) ?? false;
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          started
              ? 'Copying from the card. Keep the camera plugged in.'
              : 'Plug the camera in first.',
        ),
      ),
    );
  }

  Future<void> _chooseAlbum(String? id) async {
    await watcher.switchAlbum(id);
  }

  Future<void> _leave() async {
    final pending = watcher.queue.pending;
    if (pending > 0) {
      final leave = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Leave DSLR mode?'),
          content: Text(
            '${_photos(pending)} still ${pending == 1 ? "has" : "have"} to upload. '
            "${pending == 1 ? "It stays" : "They stay"} on the phone, but won't be sent if you leave now.",
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Stay'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Leave'),
            ),
          ],
        ),
      );
      if (leave != true) return;
    }
    if (!mounted) return;
    setState(() => _leaving = true);
    Navigator.of(context).pop();
  }

  @override
  void dispose() {
    watcher.removeListener(_changed);
    watcher.dispose();
    recent.dispose();
    _watchdog?.cancel();
    camera?.removeListener(_changed);
    camera?.stop();
    camera?.dispose();
    if (widget.keepAwake) WakelockPlus.disable().ignore();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final p = Palette.of(context);
    return PopScope(
      canPop: _leaving || watcher.queue.pending == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('DSLR mode')),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 32),
            child: ContentColumn(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                    child: Text(
                      'Photos from your camera upload by themselves. Keep this '
                      'screen open; the screen stays on.',
                      style: t.bodyMedium?.copyWith(color: p.lichen),
                    ),
                  ),
                  if (_alarm != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                      child: Material(
                        color: p.alertSoft,
                        shape: RoundedSuperellipseBorder(
                          borderRadius: BorderRadius.circular(22),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(18, 12, 8, 12),
                          child: Row(
                            children: [
                              Icon(Icons.warning_amber_rounded, color: p.alert),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(_alarm!, style: t.titleSmall),
                              ),
                              if (!_silenced)
                                TextButton(
                                  onPressed: () =>
                                      setState(() => _silenced = true),
                                  child: const Text('Silence'),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: _status(context),
                  ),
                  if (_access != null && _access != GalleryAccess.none)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                      child: _paused
                          ? FilledButton.icon(
                              onPressed: () => _setPaused(false),
                              icon: const Icon(Icons.play_arrow_rounded),
                              label: const Text('Resume uploading'),
                            )
                          : OutlinedButton.icon(
                              onPressed: () => _setPaused(true),
                              icon: const Icon(Icons.pause_rounded),
                              label: const Text('Pause'),
                            ),
                    ),
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: RecentStrip(recent: recent, api: widget.session.api),
                  ),
                  if (_access != null && _access != GalleryAccess.none)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 20, 0),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: _sendFromPhone,
                          icon: const Icon(Icons.add_photo_alternate_outlined),
                          label: const Text('Send photos from this phone'),
                        ),
                      ),
                    ),
                  if (camera != null && camera!.state != 'off')
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                      child: _cameraCard(context),
                    ),
                  if (_access != null &&
                      _access != GalleryAccess.none &&
                      !(camera?.connected ?? false))
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                      child: _albumChoice(context),
                    ),
                  if (watcher.skipped.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                      child: _Note(
                        icon: Icons.info_outline,
                        text:
                            '${_photos(watcher.skipped.length)} skipped because '
                            "${watcher.skipped.length == 1 ? "it isn't" : "they aren't"} JPEG "
                            '(for example RAW files). Set the camera to save '
                            'JPEG, or JPEG + RAW.',
                      ),
                    ),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(20, 24, 20, 0),
                    child: _HowTo(),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The camera on the USB cable: connected or not, and what it did lately.
  Widget _cameraCard(BuildContext context) {
    final p = Palette.of(context);
    final t = Theme.of(context).textTheme;
    final c = camera!;
    final lines = c.log.length > 6 ? c.log.sublist(c.log.length - 6) : c.log;
    return Material(
      color: p.paper,
      shape: RoundedSuperellipseBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: p.line),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  c.connected ? Icons.usb_rounded : Icons.usb_off_rounded,
                  color: c.connected ? p.eucalyptus : p.lichen,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        c.connected
                            ? 'Camera on the cable'
                            : 'Camera on the cable: not connected',
                        style: t.titleMedium,
                      ),
                      if (c.message.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            c.message,
                            style: t.bodyMedium?.copyWith(color: p.lichen),
                          ),
                        ),
                      if (c.saved > 0)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            '${_photos(c.saved)} copied from the camera',
                            style: t.bodyMedium,
                          ),
                        ),
                      if (c.connected)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            'Every folder on the camera is read. Each photo is '
                            'copied to Pictures/Face Gallery on this phone and '
                            'uploaded. It stays on the camera.',
                            style: t.bodySmall?.copyWith(color: p.lichen),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            if (lines.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  lines.join('\n'),
                  style: t.bodySmall?.copyWith(color: p.lichen),
                ),
              ),
            const SizedBox(height: 8),
            Divider(height: 1, color: p.line),
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                '${_health == null ? "" : "Battery ${_health!.battery}%${_health!.charging ? " (charging)" : ""} · ${_health!.freeText}. "}'
                'You can turn the screen off or open another app: photos '
                "keep uploading. Don't swipe this app away.",
                style: t.bodySmall?.copyWith(color: p.lichen),
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _keepCopies,
              onChanged: _setKeep,
              title: const Text('Keep photos on this phone'),
              subtitle: Text(
                _keepCopies
                    ? 'After uploading, each photo stays in Pictures/Face '
                          'Gallery. Watch the free space on a long day.'
                    : 'After uploading, each photo is removed from this phone '
                          'to save space.',
              ),
            ),
            if (c.connected)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _sendMissed,
                  icon: const Icon(Icons.replay_rounded),
                  label: const Text('Send missed photos'),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _status(BuildContext context) {
    final p = Palette.of(context);
    final q = watcher.queue;
    final pending = q.pending;
    final failed = q.failed;
    final uploaded = q.uploaded;
    IconData icon;
    String title;
    String? detail;
    var alert = false;
    var busy = false;
    Widget? action;

    if (_access == null) {
      icon = Icons.photo_library_outlined;
      title = 'Opening the phone\'s photos…';
      busy = true;
    } else if (_access == GalleryAccess.none) {
      icon = Icons.lock_outline;
      title = "The app can't see the phone's photos";
      detail = 'Allow Face Gallery to see all photos, then come back.';
      alert = true;
      action = FilledButton(
        onPressed: () async {
          await _gallery.openSettings();
          await _begin();
        },
        child: const Text('Open settings'),
      );
    } else if (_paused) {
      icon = Icons.pause_circle_outline_rounded;
      title = 'Paused';
      detail =
          "Photos taken now are not uploaded, also not later. "
          '${pending > 0 ? "${_photos(pending)} from before the pause ${pending == 1 ? "goes" : "go"} when you resume. " : ""}'
          '${watcher.passedOver > 0 ? "${_photos(watcher.passedOver)} left out so far." : ""}';
      alert = true;
    } else if (watcher.lastError != null) {
      icon = Icons.error_outline;
      title = "The phone's photos couldn't be read";
      detail = 'Trying again every few seconds.';
      alert = true;
    } else if (pending > 0 && q.offline) {
      icon = Icons.wifi_off_rounded;
      title = "Can't reach the server";
      detail = '${_photos(pending)} waiting; trying again.';
      alert = true;
      action = OutlinedButton(onPressed: q.retry, child: const Text('Try now'));
    } else if (pending > 0) {
      icon = Icons.cloud_upload_outlined;
      title = 'Uploading ${_photos(pending)}…';
      busy = true;
    } else if (failed > 0) {
      final lost = q.shots.any(
        (s) =>
            s.status == ShotStatus.failed &&
            s.lastError is ApiException &&
            ((s.lastError as ApiException).notOnTeam ||
                (s.lastError as ApiException).waitingForApproval),
      );
      icon = lost ? Icons.lock_outline : Icons.error_outline;
      title = "${_photos(failed)} couldn't be uploaded";
      detail = lost
          ? 'The host has removed this phone from the team.'
          : q.shots
                .lastWhere((s) => s.status == ShotStatus.failed)
                .lastError
                ?.toString();
      alert = true;
      if (!lost) {
        action = OutlinedButton(
          onPressed: q.retry,
          child: const Text('Try again'),
        );
      }
    } else {
      icon = Icons.photo_camera_outlined;
      title = 'Waiting for photos from the camera';
      detail = _access == GalleryAccess.some
          ? 'The app can only see some of your photos. Allow all photos, or new ones may be missed.'
          : 'New photos that arrive on this phone upload straight away.';
      if (_access == GalleryAccess.some) {
        action = OutlinedButton(
          onPressed: _gallery.openSettings,
          child: const Text('Allow all photos'),
        );
      }
    }

    return Material(
      color: alert ? p.alertSoft : p.paper,
      shape: RoundedSuperellipseBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: alert ? p.alertSoft : p.line),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Semantics(
          liveRegion: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (busy)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: SizedBox.square(
                        dimension: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.4,
                          color: p.eucalyptus,
                        ),
                      ),
                    )
                  else
                    Icon(icon, color: alert ? p.alert : p.eucalyptus),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: sans(
                            17,
                            weight: 600,
                            color: alert ? p.alert : p.ink,
                          ),
                        ),
                        if (detail != null) ...[
                          const SizedBox(height: 4),
                          Text(
                            detail,
                            style: sans(14, color: alert ? p.alert : p.lichen),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              if (action != null) ...[
                const SizedBox(height: 14),
                Align(alignment: Alignment.centerLeft, child: action),
              ],
              if (uploaded > 0) ...[
                const SizedBox(height: 14),
                Divider(height: 1, color: p.line),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Icon(
                      Icons.cloud_done_outlined,
                      size: 18,
                      color: p.eucalyptus,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      uploaded == 1
                          ? '1 photo uploaded'
                          : '$uploaded photos uploaded',
                      style: sans(15, weight: 520, color: p.ink),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _albumChoice(BuildContext context) {
    final p = Palette.of(context);
    final t = Theme.of(context).textTheme;
    final current = _albums.any((a) => a.id == watcher.albumId)
        ? watcher.albumId
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Photos from', style: t.titleSmall),
        const SizedBox(height: 6),
        DropdownButtonFormField<String?>(
          initialValue: current,
          isExpanded: true,
          decoration: const InputDecoration(border: OutlineInputBorder()),
          items: [
            const DropdownMenuItem(value: null, child: Text('Any folder')),
            for (final a in _albums)
              DropdownMenuItem(value: a.id, child: Text(a.name)),
          ],
          onChanged: _chooseAlbum,
        ),
        const SizedBox(height: 6),
        Text(
          "Pick the camera app's folder so screenshots and other photos "
          'on this phone are not uploaded.',
          style: sans(13, color: p.lichen),
        ),
      ],
    );
  }
}

/// A photo chosen by hand: its file name and a way to read it.
class PickedPhoto {
  const PickedPhoto(this.name, this.read);

  final String name;
  final Future<Uint8List> Function() read;
}

/// "photo" or "N photos".
String _photos(int n) => n == 1 ? '1 photo' : '$n photos';

/// The upload is always a JPEG copy, so name it like one.
String _jpegName(String name) {
  final dot = name.lastIndexOf('.');
  final base = dot > 0 ? name.substring(0, dot) : name;
  return '${base.isEmpty ? 'photo' : base}.jpg';
}

class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: p.lichen),
        const SizedBox(width: 10),
        Expanded(
          child: Text(text, style: sans(14, color: p.lichen)),
        ),
      ],
    );
  }
}

class _HowTo extends StatelessWidget {
  const _HowTo();

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final t = Theme.of(context).textTheme;
    Widget step(String n, String title, String body) => Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 13,
            backgroundColor: p.heatherSoft,
            child: Text(n, style: sans(13, weight: 650, color: p.ink)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: sans(15, weight: 600, color: p.ink)),
                const SizedBox(height: 2),
                Text(body, style: sans(14, color: p.lichen)),
              ],
            ),
          ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Connect the camera', style: t.titleMedium),
        step(
          '1',
          'Save JPEG photos',
          'In the camera menu, set the image quality to JPEG (or JPEG + RAW).',
        ),
        step(
          '2',
          'Send each photo to this phone',
          "Wireless: in the camera maker's app (Canon Camera Connect, Nikon "
              "SnapBridge, Sony Creators' App) turn on automatic transfer "
              '(send to smartphone after each shot).\n'
              'Cable: connect the camera with a USB-C (OTG) cable and use a '
              'tethering app that saves each shot to the phone.',
        ),
        step(
          '3',
          'Keep this screen open',
          'Each new photo uploads within a few seconds and shows on the live '
              'screen. Photos already on the phone are not sent.',
        ),
      ],
    );
  }
}
