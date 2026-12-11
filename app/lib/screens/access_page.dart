import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api.dart';
import '../team_session.dart';
import '../theme.dart';
import '../widgets/page_header.dart';

/// Shown until the host approves this phone: ask for access, then wait.
class AccessPage extends StatelessWidget {
  const AccessPage({super.key, required this.session});

  final TeamSession session;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 32),
        child: ContentColumn(
          child: session.state == AccessState.waiting
              ? _Waiting(session: session)
              : _Ask(session: session),
        ),
      ),
    ),
  );
}

class _Ask extends StatefulWidget {
  const _Ask({required this.session});
  final TeamSession session;

  @override
  State<_Ask> createState() => _AskState();
}

class _AskState extends State<_Ask> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.session.request(_name.text.trim(), _phone.text.trim());
      // The session now says "waiting": the page switches to the next step.
      final url = widget.session.whatsappUrl;
      if (url != null) unawaited(openWhatsApp(url));
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              "Can't reach the photo server. Check the phone's internet connection, then try again.",
        );
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final t = Theme.of(context).textTheme;
    return Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const PageHeader(
            title: 'Join the photo team',
            subtitle:
                'Tell the host who you are. Once they say yes, this phone can take photos for the gallery.',
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: _name,
                  textCapitalization: TextCapitalization.words,
                  textInputAction: TextInputAction.next,
                  maxLength: 60,
                  autofillHints: const [AutofillHints.name],
                  decoration: const InputDecoration(
                    labelText: 'Your name',
                    counterText: '',
                  ),
                  validator: (v) => (v ?? '').trim().isEmpty
                      ? 'Please type your name'
                      : null,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  textInputAction: TextInputAction.send,
                  maxLength: 24,
                  autofillHints: const [AutofillHints.telephoneNumber],
                  decoration: const InputDecoration(
                    labelText: 'Your WhatsApp number',
                    hintText: '+91 98450 12345',
                    helperText: 'With the country code. The host checks it.',
                    counterText: '',
                  ),
                  validator: (v) {
                    final digits = (v ?? '').replaceAll(RegExp(r'\D'), '');
                    return digits.length < 7 || digits.length > 15
                        ? 'Please type the whole number, with the country code'
                        : null;
                  },
                  onFieldSubmitted: (_) => _send(),
                ),
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: _busy ? null : _send,
                  icon: _busy
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.send_outlined),
                  label: const Text('Ask the host'),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 16),
                  Text(_error!, style: t.bodyMedium?.copyWith(color: p.alert)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Waiting extends StatefulWidget {
  const _Waiting({required this.session});
  final TeamSession session;

  @override
  State<_Waiting> createState() => _WaitingState();
}

class _WaitingState extends State<_Waiting> with WidgetsBindingObserver {
  Timer? _timer;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Look every few seconds: the host may approve while the phone waits here.
    _timer = Timer.periodic(const Duration(seconds: 8), (_) => _check());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from WhatsApp: check straight away.
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check({bool tapped = false}) async {
    if (_checking) return;
    setState(() => _checking = true);
    await widget.session.refresh();
    if (!mounted) return;
    setState(() => _checking = false);
    if (tapped && widget.session.state == AccessState.waiting) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Not yet. The host hasn\'t said yes.')),
      );
    }
  }

  Future<void> _startOver() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Start again?'),
        content: const Text(
          'This request is dropped here, and you can send a new one.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep waiting'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Start again'),
          ),
        ],
      ),
    );
    if (ok == true) await widget.session.forget();
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final t = Theme.of(context).textTheme;
    final s = widget.session;
    final whatsapp = s.whatsappUrl;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeader(
          title: 'Waiting for the host',
          subtitle: whatsapp == null
              ? 'Tell the host your name and this code. This page moves on by itself once they say yes.'
              : 'Send your request on WhatsApp, so the host can check it is you. This page moves on by itself once they say yes.',
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: p.paper,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: p.line),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Column(
                    children: [
                      Text(
                        s.name ?? '',
                        style: t.titleMedium,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Your code',
                        style: t.labelMedium?.copyWith(color: p.lichen),
                      ),
                      Semantics(
                        label: 'Your code: ${(s.code ?? '').split('').join(' ')}',
                        excludeSemantics: true,
                        child: Text(
                          s.code ?? '',
                          style: t.displayMedium?.copyWith(letterSpacing: 8),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 24),
              if (whatsapp != null) ...[
                FilledButton.icon(
                  onPressed: () => openWhatsApp(whatsapp),
                  icon: const Icon(Icons.chat_outlined),
                  label: const Text('Send on WhatsApp'),
                ),
                const SizedBox(height: 12),
              ],
              OutlinedButton.icon(
                onPressed: _checking ? null : () => _check(tapped: true),
                icon: _checking
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh),
                label: const Text('Check now'),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: _startOver,
                child: const Text('Made a mistake? Start again'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Opens WhatsApp (or the browser, when WhatsApp isn't installed).
Future<bool> openWhatsApp(String url) async {
  try {
    return await launchUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
    );
  } catch (_) {
    return false;
  }
}
