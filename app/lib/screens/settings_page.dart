import 'admin_page.dart';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../team_session.dart';
import '../theme.dart';
import '../widgets/page_header.dart';

/// This phone's place on the team, and the addresses of the guest screens.
/// Everything else (events, people, hiding photos) is on the host's admin page.
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.session});

  final TeamSession session;

  Future<void> _leave(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Take this phone off the team?'),
        content: const Text(
          'It stops uploading photos. To use it again, ask the host again and they approve it.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Palette.of(context).alert,
              foregroundColor: Palette.of(context).paper,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Take it off'),
          ),
        ],
      ),
    );
    if (ok == true) await session.forget();
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final api = session.api;
    final onOffice = api.baseUrl == api.servers.first && api.servers.length > 1;
    final gallery = session.guestGalleryUrl;
    final live =
        '${gallery.endsWith('/') ? gallery.substring(0, gallery.length - 1) : gallery}/live';
    return Scaffold(
      appBar: AppBar(),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          const ContentColumn(
            child: PageHeader(
              title: 'Settings',
              subtitle: 'This phone, and the screens guests see.',
            ),
          ),
          ContentColumn(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const _Heading('This phone'),
                  _Card(
                    children: [
                      ListTile(
                        leading: Icon(
                          Icons.verified_user_outlined,
                          color: p.eucalyptus,
                        ),
                        title: Text(session.name ?? 'On the team'),
                        subtitle: const Text(
                          'Approved by the host: photos you take go to the gallery.',
                        ),
                      ),
                      ListTile(
                        leading: const Icon(Icons.wifi_outlined),
                        title: Text(
                          onOffice
                              ? 'Connected over the office network'
                              : 'Connected over the internet',
                        ),
                        subtitle: Text(api.baseUrl),
                      ),
                      ListTile(
                        leading: Icon(Icons.logout, color: p.alert),
                        title: Text(
                          'Take this phone off the team',
                          style: TextStyle(color: p.alert),
                        ),
                        subtitle: const Text(
                          'To hand the phone to someone else, or ask again.',
                        ),
                        onTap: () => _leave(context),
                      ),
                    ],
                  ),
                  const _Heading('Screens for guests'),
                  _Card(
                    children: [
                      _LinkTile(
                        icon: Icons.photo_library_outlined,
                        title: 'Gallery',
                        text: 'Guests open it on their phones. The booth shows its QR code.',
                        url: gallery,
                      ),
                      _LinkTile(
                        icon: Icons.tv_outlined,
                        title: 'Live screen',
                        text: 'Open on a TV or laptop by the booth: new photos appear as they are taken.',
                        url: live,
                      ),
                    ],
                  ),
                  const _Heading('For the host'),
                  _Card(
                    children: [
                      ListTile(
                        leading: const Icon(
                          Icons.admin_panel_settings_outlined,
                        ),
                        title: const Text('Admin'),
                        subtitle: const Text(
                          'Photos, the live screen, gallery access, people and '
                          'the team. Asks for the admin PIN every time.',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => AdminPage(baseUrl: api.baseUrl),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  Text(
                    'Face Gallery $appVersion',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: p.lichen),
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
