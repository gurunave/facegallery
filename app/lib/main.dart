import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'config.dart';
import 'server_settings.dart';
import 'screens/capture_page.dart';
import 'screens/people_page.dart';
import 'screens/photos_page.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final saved = await ServerSettings.load();
  final pin = await ServerSettings.loadPin();
  runApp(
    FaceGalleryApp(
      api: GalleryApi(baseUrl: saved ?? apiBaseUrl, pin: pin),
    ),
  );
}

class FaceGalleryApp extends StatelessWidget {
  const FaceGalleryApp({
    super.key,
    required this.api,
    this.themeMode = ThemeMode.system,
  });

  final GalleryApi api;
  final ThemeMode themeMode;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Face Gallery',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      themeMode: themeMode,
      home: HomePage(api: api),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.api});

  final GalleryApi api;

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

  @override
  Widget build(BuildContext context) {
    // People and Photos are rebuilt when opened, so they show the latest uploads.
    // The Add photo page keeps its state, so the last result stays visible.
    final page = switch (_tab) {
      1 => PeoplePage(api: widget.api, onAddPhoto: () => _go(0)),
      2 => PhotosPage(api: widget.api, onAddPhoto: () => _go(0)),
      _ => null,
    };
    final body = Stack(
      children: [
        Offstage(
          offstage: _tab != 0,
          child: CapturePage(api: widget.api),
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
