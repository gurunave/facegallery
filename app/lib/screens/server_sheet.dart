import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../server_settings.dart';
import '../theme.dart';

/// Lets people set the server address and admin PIN, and check them before
/// saving. Returns true when something was changed.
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

enum _Check { idle, checking, ok, okNoPin, wrongPin, needsPin, failed }

class _ServerSheet extends StatefulWidget {
  const _ServerSheet({required this.api});

  final GalleryApi api;

  @override
  State<_ServerSheet> createState() => _ServerSheetState();
}

class _ServerSheetState extends State<_ServerSheet> {
  late final _controller = TextEditingController(text: widget.api.baseUrl);
  late final _pin = TextEditingController(text: widget.api.pin ?? '');
  _Check _check = _Check.idle;
  bool _showPin = false;

  Future<void> _test() async {
    setState(() => _check = _Check.checking);
    final status = await widget.api.serverStatus(_controller.text);
    var result = _Check.failed;
    if (status != null) {
      if (!status.pinRequired) {
        result = _Check.okNoPin;
      } else if (_pin.text.trim().isEmpty) {
        result = _Check.needsPin;
      } else {
        try {
          result = await widget.api.checkPin(_pin.text, _controller.text)
              ? _Check.ok
              : _Check.wrongPin;
        } catch (_) {
          result = _Check.wrongPin;
        }
      }
    }
    if (mounted) setState(() => _check = result);
  }

  Future<void> _save() async {
    final url = normaliseServerUrl(_controller.text);
    if (url.isEmpty) return;
    widget.api.baseUrl = url;
    widget.api.pin = _pin.text;
    await ServerSettings.save(url);
    await ServerSettings.savePin(widget.api.pin);
    if (mounted) Navigator.pop(context, true);
  }

  @override
  void dispose() {
    _controller.dispose();
    _pin.dispose();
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
        'Connected, and the PIN is right.',
      ),
      _Check.okNoPin => (
        Icons.check_circle_outline,
        p.eucalyptus,
        "Connected. This server doesn't use a PIN.",
      ),
      _Check.needsPin => (
        Icons.lock_outline,
        p.alert,
        'Connected. This server needs its admin PIN to upload and make changes.',
      ),
      _Check.wrongPin => (
        Icons.lock_outline,
        p.alert,
        "Connected, but that PIN isn't right.",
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
      child: SingleChildScrollView(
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
            const SizedBox(height: 14),
            TextField(
              controller: _pin,
              obscureText: !_showPin,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: 'Admin PIN',
                helperText: 'Only if the server was started with ADMIN_PIN. Needed to upload and make changes.',
                helperMaxLines: 3,
                suffixIcon: IconButton(
                  tooltip: _showPin ? 'Hide PIN' : 'Show PIN',
                  icon: Icon(
                    _showPin
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                  ),
                  onPressed: () => setState(() => _showPin = !_showPin),
                ),
              ),
              onChanged: (_) => setState(() => _check = _Check.idle),
              onSubmitted: (_) => _test(),
            ),
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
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
                    child: const Text('Save'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
