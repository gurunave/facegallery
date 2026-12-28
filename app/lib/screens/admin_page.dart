import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// The host's admin page, inside the app.
///
/// It is the server's own /admin page, so everything the host can do in a
/// browser works here. The PIN is asked for every time: the sign-in is thrown
/// away when the page opens, when it closes, and when the app has been out of
/// sight for [lockAfter]. The PIN is typed into the server's page and is never
/// kept on the phone.
class AdminPage extends StatefulWidget {
  const AdminPage({
    super.key,
    required this.baseUrl,
    this.lockAfter = const Duration(minutes: 2),
  });

  /// The server's address, such as http://192.168.1.20.
  final String baseUrl;
  final Duration lockAfter;

  @override
  State<AdminPage> createState() => _AdminPageState();
}

class _AdminPageState extends State<AdminPage> with WidgetsBindingObserver {
  WebViewController? _controller;
  bool _loading = true;
  String? _error;
  DateTime? _hiddenAt;

  Uri get _admin => Uri.parse('${widget.baseUrl}/admin');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _open();
  }

  /// Forgets any earlier sign-in, then shows the admin page: it asks for the PIN.
  Future<void> _open() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    await _forget();
    if (!mounted) return;
    final host = _admin.host;
    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (_) {
            if (mounted) setState(() => _loading = false);
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame ?? true) {
              if (mounted) {
                setState(() {
                  _loading = false;
                  _error =
                      "The admin page didn't open. Check the phone's "
                      'internet connection.';
                });
              }
            }
          },
          // Stay on the server; WhatsApp and other links open outside.
          onNavigationRequest: (request) {
            final to = Uri.tryParse(request.url);
            if (to == null || to.host == host) {
              return NavigationDecision.navigate;
            }
            launchUrl(to, mode: LaunchMode.externalApplication).ignore();
            return NavigationDecision.prevent;
          },
        ),
      );
    setState(() => _controller = controller);
    await controller.loadRequest(_admin);
  }

  /// Signs out: the next visit asks for the PIN again.
  Future<void> _forget() async {
    try {
      await WebViewCookieManager().clearCookies();
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _hiddenAt ??= DateTime.now();
    } else if (state == AppLifecycleState.resumed) {
      final since = _hiddenAt;
      _hiddenAt = null;
      // Left alone for a while (phone in a pocket, or handed over): lock.
      if (since != null &&
          DateTime.now().difference(since) >= widget.lockAfter &&
          mounted) {
        _open();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _forget();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        // Back goes back inside the admin page first.
        if (controller != null && await controller.canGoBack()) {
          await controller.goBack();
        } else if (context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Admin'),
          leading: IconButton(
            tooltip: 'Close and lock',
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.of(context).pop(),
          ),
          actions: [
            IconButton(
              tooltip: 'Lock now',
              icon: const Icon(Icons.lock_outline),
              onPressed: _open,
            ),
          ],
          bottom: _loading
              ? const PreferredSize(
                  preferredSize: Size.fromHeight(3),
                  child: LinearProgressIndicator(minHeight: 3),
                )
              : null,
        ),
        body: _error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_error!, textAlign: TextAlign.center),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: _open,
                        child: const Text('Try again'),
                      ),
                    ],
                  ),
                ),
              )
            : controller == null
            ? const SizedBox.shrink()
            : WebViewWidget(controller: controller),
      ),
    );
  }
}
