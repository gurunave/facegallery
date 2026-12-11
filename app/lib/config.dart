/// Where the facegallery server is. Built into the app, so team members
/// don't type any addresses.
///
/// The office network address is tried first (fast, and it skips the internet);
/// when it doesn't answer, the public address is used, which works anywhere.
const String lanUrl = String.fromEnvironment(
  'LAN_URL',
  defaultValue: 'http://192.168.41.226',
);

/// The gallery's public https address. Not kept in the code (the repository is
/// public); pass it when building: --dart-define=PUBLIC_URL=https://...
const String publicUrl = String.fromEnvironment('PUBLIC_URL');

/// For development only: one address for everything, e.g. the Android emulator
/// reaching the computer: --dart-define=API_BASE_URL=http://10.0.2.2:8000
const String apiBaseUrl = String.fromEnvironment('API_BASE_URL');

/// The addresses to try, best first.
List<String> get serverAddresses => apiBaseUrl.isNotEmpty
    ? [apiBaseUrl]
    : [lanUrl, if (publicUrl.isNotEmpty) publicUrl];

/// Shown in Settings. Keep in step with `version:` in pubspec.yaml.
const String appVersion = '1.3.0';
