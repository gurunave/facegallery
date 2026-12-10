import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../screens/server_sheet.dart';
import 'photo_grid.dart';

/// Loads data, then builds it; a quiet spinner while loading, and a clear
/// message with a retry button if loading fails. Pull down to reload.
class Loader<T> extends StatefulWidget {
  const Loader({
    super.key,
    required this.load,
    required this.builder,
    this.api,
  });

  final Future<T> Function() load;
  final Widget Function(
    BuildContext context,
    T data,
    Future<void> Function() reload,
  )
  builder;

  /// When given, the error names its server and offers to change it.
  final GalleryApi? api;

  @override
  State<Loader<T>> createState() => _LoaderState<T>();
}

class _LoaderState<T> extends State<Loader<T>> {
  late Future<T> _future = widget.load();

  Future<void> _reload() {
    final future = widget.load();
    setState(() {
      _future = future;
    });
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
            text: widget.api == null
                ? 'Check that the server is running, then try again.'
                : 'Check that the server is running at ${widget.api!.baseUrl}, then try again.',
            actionLabel: 'Try again',
            onAction: _reload,
            secondaryLabel: 'Change server address',
            onSecondary: widget.api == null
                ? null
                : () async {
                    if (await showServerSheet(context, widget.api!)) _reload();
                  },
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
