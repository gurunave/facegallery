import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'screens/capture_page.dart';
import 'screens/people_page.dart';
import 'screens/photos_page.dart';

void main() {
  runApp(FaceGalleryApp(api: GalleryApi()));
}

class FaceGalleryApp extends StatelessWidget {
  const FaceGalleryApp({super.key, required this.api});

  final GalleryApi api;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Face Gallery',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: Colors.indigo, useMaterial3: true),
      darkTheme: ThemeData(
        colorSchemeSeed: Colors.indigo,
        brightness: Brightness.dark,
        useMaterial3: true,
      ),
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
    (icon: Icons.photo_camera_outlined, selected: Icons.photo_camera, label: 'Capture'),
    (icon: Icons.people_outline, selected: Icons.people, label: 'People'),
    (icon: Icons.photo_library_outlined, selected: Icons.photo_library, label: 'Photos'),
  ];

  @override
  Widget build(BuildContext context) {
    // Pages are rebuilt when their tab is opened, so People and Photos
    // always show what was uploaded last.
    final page = switch (_tab) {
      0 => CapturePage(api: widget.api, onShowPerson: _showPeople),
      1 => PeoplePage(api: widget.api),
      _ => PhotosPage(api: widget.api),
    };
    final wide = MediaQuery.sizeOf(context).width >= 800;
    if (wide) {
      return Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: _tab,
              onDestinationSelected: (i) => setState(() => _tab = i),
              labelType: NavigationRailLabelType.all,
              destinations: [
                for (final d in _destinations)
                  NavigationRailDestination(
                    icon: Icon(d.icon),
                    selectedIcon: Icon(d.selected),
                    label: Text(d.label),
                  ),
              ],
            ),
            const VerticalDivider(width: 1),
            Expanded(child: page),
          ],
        ),
      );
    }
    return Scaffold(
      body: page,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: [
          for (final d in _destinations)
            NavigationDestination(
              icon: Icon(d.icon),
              selectedIcon: Icon(d.selected),
              label: d.label,
            ),
        ],
      ),
    );
  }

  void _showPeople() => setState(() => _tab = 1);
}
