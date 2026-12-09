import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../server_settings.dart';
import '../theme.dart';

/// Lets people set the server address and check it before saving.
/// Returns true when the address was changed.
Future<bool> showServerSheet(BuildContext context, GalleryApi api) async {
  final changed = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: Palette.of(context).paper,
    shape: const RoundedSuperellipseBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (_) => _ServerSheet(api: api),
  );
  return changed ?? false;
}

enum _Check { idle, checking, ok, failed }

class _ServerSheet extends StatefulWidget {
  const _ServerSheet({required this.api});

  final GalleryApi api;

  @override
  State<_ServerSheet> createState() => _ServerSheetState();
}

class _ServerSheetState extends State<_ServerSheet> {
  late final _controller = TextEditingController(text: widget.api.baseUrl);
  _Check _check = _Check.idle;

  Future<void> _test() async {
    setState(() => _check = _Check.checking);
    final ok = await widget.api.checkServer(_controller.text);
    if (mounted) setState(() => _check = ok ? _Check.ok : _Check.failed);
  }

  Future<void> _save() async {
    final url = normaliseServerUrl(_controller.text);
    if (url.isEmpty) return;
    widget.api.baseUrl = url;
    await ServerSettings.save(url);
    if (mounted) Navigator.pop(context, true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final t = Theme.of(context).textTheme;
    final (icon, color, message) = switch (_check) {
      _Check.idle => (null, p.lichen, ''),
      _Check.checking => (null, p.lichen, 'Checking…'),
      _Check.ok => (
        Icons.check_circle_outline,
        p.eucalyptus,
        'Connected to the server.',
      ),
      _Check.failed => (
        Icons.error_outline,
        p.alert,
        'No answer from that address. Check it, and that the phone is on the same network as the server.',
      ),
    };
    return Padding(
      padding: EdgeInsets.fromLTRB(
        24,
        0,
        24,
        24 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Server address', style: t.headlineSmall),
          const SizedBox(height: 6),
          Text(
            'Where the facegallery server runs, for example http://192.168.1.10:8000',
            style: t.bodyMedium?.copyWith(color: p.lichen),
          ),
          const SizedBox(height: 18),
          TextField(
            controller: _controller,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(
              hintText: 'http://192.168.1.10:8000',
            ),
            onChanged: (_) => setState(() => _check = _Check.idle),
            onSubmitted: (_) => _test(),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 44,
            child: Row(
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 18, color: color),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Text(
                    message,
                    style: t.bodySmall?.copyWith(color: color),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _check == _Check.checking ? null : _test,
                  child: const Text('Check connection'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: _save,
                  child: const Text('Save address'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
