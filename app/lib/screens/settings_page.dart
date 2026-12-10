import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/page_header.dart';
import 'server_sheet.dart';

/// Server, events, the guest screens, and deleting everything.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.api});

  final GalleryApi api;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late Future<List<Event>> _events = widget.api.events();

  void _reload() {
    final events = widget.api.events();
    setState(() {
      _events = events;
    });
  }

  void _say(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  Future<void> _run(Future<void> Function() action, String failed) async {
    try {
      await action();
    } catch (e) {
      if (mounted) _say('$failed $e');
    }
    if (mounted) _reload();
  }

  Future<String?> _askName({required String title, String? initial}) {
    final controller = TextEditingController(text: initial ?? '');
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            hintText: 'For example: Asha & Ravi\'s wedding',
          ),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  Future<bool> _confirm({
    required String title,
    required String text,
    required String action,
    bool danger = false,
  }) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) {
        final p = Palette.of(context);
        return AlertDialog(
          title: Text(title),
          content: Text(text),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: danger
                  ? FilledButton.styleFrom(
                      backgroundColor: p.alert,
                      foregroundColor: p.paper,
                    )
                  : null,
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        );
      },
    );
    return ok == true;
  }

  Future<void> _newEvent() async {
    final name = (await _askName(title: 'Start a new event'))?.trim();
    if (name == null || name.isEmpty) return;
    await _run(() => widget.api.createEvent(name), "The event wasn't created.");
    if (mounted) _say('New photos now go to $name.');
  }

  Future<void> _switch(Event e) async {
    if (!await _confirm(
      title: 'Switch to ${e.name}?',
      text: 'New photos from the booth go to this event, and the gallery and live screen show it.',
      action: 'Switch',
    )) {
      return;
    }
    await _run(
      () => widget.api.updateEvent(e.id, active: true),
      "The event wasn't switched.",
    );
  }

  Future<void> _rename(Event e) async {
    final name = (await _askName(
      title: 'Rename event',
      initial: e.name,
    ))?.trim();
    if (name == null || name.isEmpty || name == e.name) return;
    await _run(
      () => widget.api.updateEvent(e.id, name: name),
      "The name wasn't saved.",
    );
  }

  Future<void> _deleteEvent(Event e) async {
    if (!await _confirm(
      title: 'Delete ${e.name}?',
      text:
          'Its ${_count(e.photoCount, 'photo')} and ${_count(e.personCount, 'person', 'people')} '
          "are deleted from the server. This can't be undone.",
      action: 'Delete event',
      danger: true,
    )) {
      return;
    }
    await _run(() => widget.api.deleteEvent(e.id), "The event wasn't deleted.");
  }

  Future<void> _deleteEverything() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => const _DeleteEverythingDialog(),
    );
    if (ok != true) return;
    await _run(widget.api.deleteEverything, "Nothing was deleted.");
    if (mounted) _say('Everything was deleted.');
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final t = Theme.of(context).textTheme;
    final base = widget.api.baseUrl;
    return Scaffold(
      appBar: AppBar(),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          const ContentColumn(
            child: PageHeader(
              title: 'Settings',
              subtitle: 'The server, your events, and the screens guests see.',
            ),
          ),
          ContentColumn(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const _Heading('Server'),
                  _Card(
                    children: [
                      ListTile(
                        leading: const Icon(Icons.dns_outlined),
                        title: const Text('Server address and PIN'),
                        subtitle: Text(
                          '$base · ${widget.api.pin == null ? 'no PIN saved' : 'PIN saved'}',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () async {
                          if (await showServerSheet(context, widget.api)) {
                            _reload();
                          }
                        },
                      ),
                    ],
                  ),
                  const _Heading('Events'),
                  Text(
                    'Each event keeps its own photos and people. New photos go to the current event.',
                    style: t.bodySmall,
                  ),
                  const SizedBox(height: 10),
                  FutureBuilder<List<Event>>(
                    future: _events,
                    builder: (context, snap) {
                      if (snap.connectionState != ConnectionState.done) {
                        return const Padding(
                          padding: EdgeInsets.all(24),
                          child: Center(child: CircularProgressIndicator()),
                        );
                      }
                      if (snap.hasError) {
                        final e = snap.error;
                        final pin = e is ApiException && e.needsPin;
                        return _Card(
                          children: [
                            ListTile(
                              leading: Icon(
                                pin ? Icons.lock_outline : Icons.error_outline,
                                color: p.alert,
                              ),
                              title: Text(
                                pin
                                    ? 'Add the admin PIN to manage events'
                                    : "Events didn't load",
                              ),
                              subtitle: Text('$e'),
                              trailing: TextButton(
                                onPressed: pin
                                    ? () async {
                                        if (await showServerSheet(
                                          context,
                                          widget.api,
                                        )) {
                                          _reload();
                                        }
                                      }
                                    : _reload,
                                child: Text(pin ? 'Add PIN' : 'Try again'),
                              ),
                            ),
                          ],
                        );
                      }
                      final events = snap.requireData;
                      return _Card(
                        children: [
                          for (final e in events)
                            _EventTile(
                              event: e,
                              onSwitch: () => _switch(e),
                              onRename: () => _rename(e),
                              onDelete: () => _deleteEvent(e),
                            ),
                          ListTile(
                            leading: Icon(Icons.add, color: p.eucalyptus),
                            title: Text(
                              'Start a new event',
                              style: TextStyle(color: p.eucalyptus),
                            ),
                            onTap: _newEvent,
                          ),
                        ],
                      );
                    },
                  ),
                  const _Heading('Screens for guests'),
                  _Card(
                    children: [
                      _LinkTile(
                        icon: Icons.photo_library_outlined,
                        title: 'Gallery',
                        text: 'Guests open it on their phones. The booth shows its QR code.',
                        url: '$base/',
                      ),
                      _LinkTile(
                        icon: Icons.tv_outlined,
                        title: 'Live screen',
                        text: 'Open on a TV or laptop by the booth: new photos appear as they are taken.',
                        url: '$base/live',
                      ),
                    ],
                  ),
                  const _Heading('Delete everything'),
                  _Card(
                    children: [
                      ListTile(
                        leading: Icon(
                          Icons.delete_forever_outlined,
                          color: p.alert,
                        ),
                        title: Text(
                          'Delete all events, photos and people',
                          style: TextStyle(color: p.alert),
                        ),
                        subtitle: const Text(
                          'Clears the server for a fresh start.',
                        ),
                        onTap: _deleteEverything,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _count(int n, String one, [String? many]) =>
    n == 1 ? '1 $one' : '$n ${many ?? '${one}s'}';

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 28, 4, 8),
    child: Semantics(
      header: true,
      child: Text(text, style: Theme.of(context).textTheme.titleMedium),
    ),
  );
}

class _Card extends StatelessWidget {
  const _Card({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Material(
      color: p.paper,
      shape: RoundedSuperellipseBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: p.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (final (i, c) in children.indexed) ...[
            if (i > 0)
              Divider(height: 1, indent: 16, endIndent: 16, color: p.line),
            c,
          ],
        ],
      ),
    );
  }
}

class _EventTile extends StatelessWidget {
  const _EventTile({
    required this.event,
    required this.onSwitch,
    required this.onRename,
    required this.onDelete,
  });

  final Event event;
  final VoidCallback onSwitch;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final e = event;
    return ListTile(
      leading: Icon(
        e.active ? Icons.radio_button_checked : Icons.radio_button_off,
        color: e.active ? p.eucalyptus : p.lichen,
      ),
      title: Text(e.name),
      subtitle: Text(
        '${e.active ? 'Current · ' : ''}${_count(e.photoCount, 'photo')} · ${_count(e.personCount, 'person', 'people')}',
      ),
      onTap: e.active ? null : onSwitch,
      trailing: PopupMenuButton<String>(
        tooltip: 'More for ${e.name}',
        onSelected: (v) => switch (v) {
          'switch' => onSwitch(),
          'rename' => onRename(),
          _ => onDelete(),
        },
        itemBuilder: (_) => [
          if (!e.active)
            const PopupMenuItem(value: 'switch', child: Text('Make current')),
          const PopupMenuItem(value: 'rename', child: Text('Rename')),
          PopupMenuItem(
            value: 'delete',
            child: Text('Delete event', style: TextStyle(color: p.alert)),
          ),
        ],
      ),
    );
  }
}

class _LinkTile extends StatelessWidget {
  const _LinkTile({
    required this.icon,
    required this.title,
    required this.text,
    required this.url,
  });

  final IconData icon;
  final String title;
  final String text;
  final String url;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text('$text\n$url'),
      isThreeLine: true,
      trailing: IconButton(
        tooltip: 'Copy address',
        icon: Icon(Icons.copy_outlined, color: p.lichen),
        onPressed: () async {
          await Clipboard.setData(ClipboardData(text: url));
          if (context.mounted) {
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text('Copied $url')));
          }
        },
      ),
    );
  }
}

/// Asks to type DELETE, since this can't be undone.
class _DeleteEverythingDialog extends StatefulWidget {
  const _DeleteEverythingDialog();

  @override
  State<_DeleteEverythingDialog> createState() =>
      _DeleteEverythingDialogState();
}

class _DeleteEverythingDialogState extends State<_DeleteEverythingDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final ready = _controller.text.trim().toUpperCase() == 'DELETE';
    return AlertDialog(
      title: const Text('Delete everything?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            "Every event, photo and person on the server is deleted, and guests' "
            "galleries empty. This can't be undone.",
          ),
          const SizedBox(height: 16),
          const Text('Type DELETE to confirm.'),
          const SizedBox(height: 8),
          TextField(
            controller: _controller,
            autofocus: true,
            autocorrect: false,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(hintText: 'DELETE'),
            onChanged: (_) => setState(() {}),
          ),
        ],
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
          onPressed: ready ? () => Navigator.pop(context, true) : null,
          child: const Text('Delete everything'),
        ),
      ],
    );
  }
}
