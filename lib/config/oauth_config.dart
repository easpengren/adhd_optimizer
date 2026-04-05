/// Optional compile-time Web client ID (`--dart-define=GOOGLE_SERVER_CLIENT_ID=...`).
///
/// On Android, if this is omitted, `google_sign_in` uses
/// `android/app/src/main/res/values/strings.xml` → `default_web_client_id`
/// (same value as the Web OAuth client in Cloud Console).
///
/// Also register an **Android** OAuth client (package + SHA-1) in the same project.
class OAuthConfig {
  OAuthConfig._();

  /// Web client ID (ends with `.apps.googleusercontent.com`).
  static const String serverClientId = String.fromEnvironment(
    'GOOGLE_SERVER_CLIENT_ID',
    defaultValue: '',
  );

  static bool get hasServerClientId => serverClientId.isNotEmpty;
}
