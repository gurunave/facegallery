import 'package:material_ui/material_ui.dart';

import 'photo_grid.dart';

/// Loads data, then builds it; a quiet spinner while loading, and a clear
/// message with a retry button if loading fails. Pull down to reload.
class Loader<T> extends StatefulWidget {
  const Loader({
    super.key,
    required this.load,
    required this.builder,
    this.serverUrl,
  });

  final Future<T> Function() load;
  final Widget Function(
    BuildContext context,
    T data,
    Future<void> Function() reload,
  )
  builder;

  /// Shown in the error message so people know which server was tried.
  final String? serverUrl;

  @override
  State<Loader<T>> createState() => _LoaderState<T>();
}

class _LoaderState<T> extends State<Loader<T>> {
  late Future<T> _future = widget.load();

  Future<void> _reload() {
    final future = widget.load();
    setState(() => _future = future);
    return future.then((_) {}, onError: (_) {});
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<T>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done &&
            !snapshot.hasData) {
          return const Center(
            child: SizedBox.square(
              dimension: 28,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
          );
        }
        if (snapshot.hasError) {
          return MessageView(
            icon: Icons.cloud_off_outlined,
            title: "Can't reach the server",
            text: widget.serverUrl == null
                ? 'Check that the server is running, then try again.'
                : 'Check that the server is running at ${widget.serverUrl}, then try again.',
            actionLabel: 'Try again',
            onAction: _reload,
          );
        }
        return RefreshIndicator(
          onRefresh: _reload,
          child: widget.builder(context, snapshot.requireData, _reload),
        );
      },
    );
  }
}
