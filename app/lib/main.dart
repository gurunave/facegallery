import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'screens/access_page.dart';
import 'screens/capture_page.dart';
import 'screens/people_page.dart';
import 'screens/photos_page.dart';
import 'team_session.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final session = TeamSession(GalleryApi());
  await session.load();
  runApp(FaceGalleryApp(session: session));
  // Find the server (office network first), then see whether the host
  // approved, declined or removed this phone since last time.
  await session.api.pickServer();
  await session.refresh();
}

class FaceGalleryApp extends StatefulWidget {
  const FaceGalleryApp({
    super.key,
    required this.session,
    this.themeMode = ThemeMode.system,
  });

  final TeamSession session;
  final ThemeMode themeMode;

  @override
  State<FaceGalleryApp> createState() => _FaceGalleryAppState();
}

class _FaceGalleryAppState extends State<FaceGalleryApp> {
  final _navigator = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_accessChanged);
  }

  @override
  void dispose() {
    widget.session.removeListener(_accessChanged);
    super.dispose();
  }

  /// When the host removes this phone, close the booth or any open page so
  /// the access screen shows.
  void _accessChanged() {
    if (widget.session.state != AccessState.approved) {
      _navigator.currentState?.popUntil((route) => route.isFirst);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    return MaterialApp(
      navigatorKey: _navigator,
      title: 'Face Gallery',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      themeMode: widget.themeMode,
      // Team members see the camera only once the host has approved this phone.
      home: ListenableBuilder(
        listenable: session,
        builder: (context, _) => session.state == AccessState.approved
            ? HomePage(session: session)
            : AccessPage(session: session),
      ),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.session});

  final TeamSession session;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _tab = 0;

  static const _destinations = [
    (
      icon: Icons.add_a_photo_outlined,
      selected: Icons.add_a_photo,
      label: 'Add photo',
    ),
    (icon: Icons.people_outline, selected: Icons.people, label: 'People'),
    (
      icon: Icons.photo_library_outlined,
      selected: Icons.photo_library,
      label: 'Photos',
    ),
  ];

  void _go(int i) => setState(() => _tab = i);

  GalleryApi get _api => widget.session.api;

  @override
  Widget build(BuildContext context) {
    // People and Photos are rebuilt when opened, so they show the latest uploads.
    // The Add photo page keeps its state, so the last result stays visible.
    final page = switch (_tab) {
      1 => PeoplePage(api: _api, onAddPhoto: () => _go(0)),
      2 => PhotosPage(api: _api, onAddPhoto: () => _go(0)),
      _ => null,
    };
    final body = Stack(
      children: [
        Offstage(
          offstage: _tab != 0,
          child: CapturePage(session: widget.session),
        ),
        ?page,
      ],
    );
    final p = Palette.of(context);
    if (MediaQuery.sizeOf(context).width >= 800) {
      return Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: _tab,
              onDestinationSelected: _go,
              labelType: NavigationRailLabelType.all,
              minWidth: 92,
              groupAlignment: -0.85,
              destinations: [
                for (final d in _destinations)
                  NavigationRailDestination(
                    icon: Icon(d.icon),
                    selectedIcon: Icon(d.selected),
                    label: Text(d.label),
                    padding: const EdgeInsets.symmetric(vertical: 6),
                  ),
              ],
            ),
            VerticalDivider(width: 1, color: p.line),
            Expanded(child: body),
          ],
        ),
      );
    }
    return Scaffold(
      body: body,
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: p.line)),
        ),
        child: NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: _go,
          destinations: [
            for (final d in _destinations)
              NavigationDestination(
                icon: Icon(d.icon),
                selectedIcon: Icon(d.selected),
                label: d.label,
              ),
          ],
        ),
      ),
    );
  }
}
