import 'core/config/app_environment.dart';

/// Odoo Discuss & Chat Configuration.
///
/// Delegates default URL and DB to [AppEnvironmentConfig] so environment
/// switching (`development`, `staging`, `production`) happens in one place.
///
/// Configure overrides via `--dart-define`:
///   flutter run --dart-define=APP_ENV=production \
///               --dart-define=ODOO_BASE_URL=https://odoo.yourcompany.com \
///               --dart-define=ODOO_DB=production
///
/// Never commit real production credentials in source control.
class CallConfig {
  /// Active environment-resolved Base HTTPS URL for Odoo.
  static String get defaultBaseUrl => AppEnvironmentConfig.current.baseUrl;

  /// Active environment-resolved Odoo Database Name.
  static String get defaultDb => AppEnvironmentConfig.current.database;

  /// Optional dev-only login prefill (empty in production builds).
  static const String defaultLogin = String.fromEnvironment(
    'ODOO_DEV_LOGIN',
    defaultValue: '',
  );

  /// Optional dev-only password prefill (empty in production builds).
  static const String defaultPassword = String.fromEnvironment(
    'ODOO_DEV_PASSWORD',
    defaultValue: '',
  );

  /// Optional fallback Discuss Channel ID (0 means none hardcoded).
  static const int defaultChannelId = int.fromEnvironment(
    'ODOO_DEFAULT_CHANNEL_ID',
    defaultValue: 0,
  );

  /// Fallback STUN servers when Odoo mail.ice.server returns empty.
  static const List<Map<String, dynamic>> stunFallback = [
    {
      'urls': [
        'stun:stun.l.google.com:19302',
        'stun:stun1.l.google.com:19302',
        'stun:stun2.l.google.com:19302',
        'stun:stun.cloudflare.com:3478',
      ],
    },
  ];

  /// Fallback TURN servers used when Odoo mail.ice.server does not provide active TURN credentials.
  static const List<Map<String, dynamic>> turnFallback = [];

  /// Timeout in seconds before issuing an automatic ICE diagnosis.
  static const int iceTimeoutSeconds = 20;
}
