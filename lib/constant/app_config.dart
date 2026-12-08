/// Build-time configuration, injected with `--dart-define-from-file=env.json`
/// (see README "Configuration & build" and scripts/build_release.*).
///
/// SECURITY: the API key is compiled into the APK and can be extracted by
/// anyone who has the APK. It only keeps casual traffic away from the API; it
/// does not identify an employee. See SECURITY.md.
class AppConfig {
  AppConfig._();

  static const String apiKey = String.fromEnvironment('API_KEY');

  /// Optional override of the API base URL (e.g. a staging server).
  static const String _baseUrlOverride = String.fromEnvironment('API_BASE_URL');
  static const String _defaultBaseUrl = 'https://inventaire.zakawatt.com/api';

  static const String apiBaseUrl = _baseUrlOverride == '' ? _defaultBaseUrl : _baseUrlOverride;

  /// False when the app was built without API_KEY (plain `flutter build apk`):
  /// every request would be refused with HTTP 401, so none is sent.
  static bool get isApiKeyConfigured => apiKey.trim().isNotEmpty && apiKey != 'your-api-key-here';
}
