import 'package:material_ui/material_ui.dart';

import 'photo_grid.dart';

/// Loads data, then builds it; shows a spinner while loading and an error with
/// a retry button if loading fails. Pull down to reload.
class Loader<T> extends StatefulWidget {
  const Loader({super.key, required this.load, required this.builder});

  final Future<T> Function() load;
  final Widget Function(BuildContext context, T data, VoidCallback reload) builder;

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
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return MessageView(
            icon: Icons.cloud_off_outlined,
            text: 'Could not reach the server.\n${snapshot.error}',
            onRetry: _reload,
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
