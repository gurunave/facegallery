/// Address of the facegallery server.
///
/// Set at build time: flutter run --dart-define=API_BASE_URL=http://192.168.1.10:8000
/// The Android emulator reaches the host computer at http://10.0.2.2:8000.
const String apiBaseUrl = String.fromEnvironment(
  'API_BASE_URL',
  defaultValue: 'http://localhost:8000',
);
