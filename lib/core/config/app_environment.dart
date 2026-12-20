/// Centralized environment-based backend configuration.
///
/// Switch environments at build/run time without editing source files:
///   flutter run --dart-define=APP_ENV=development
///   flutter run --dart-define=APP_ENV=staging --dart-define=ODOO_BASE_URL=https://staging.example.com --dart-define=ODOO_DB=staging_db
///   flutter run --dart-define=APP_ENV=production --dart-define=ODOO_BASE_URL=https://prod.example.com --dart-define=ODOO_DB=prod_db
library;

enum AppEnvironment { development, staging, production }

/// Controls which FCM registration API is compiled and active for this build.
///
/// MUST match the native build flags (`firebase_messaging_installation_id_enabled`
/// on Android and `FirebaseMessagingInstallationIdEnabled` on iOS).
/// Both default to legacy token mode until the Odoo backend confirms FID support.
enum PushRegistrationMode {
  /// Legacy FCM registration token flow (`getToken()` / `onTokenRefresh`).
  legacyToken,

  /// Firebase Installation ID (FID) flow (`register()` / `onRegistered` / `unregister()` / `onUnregistered`).
  fid,
}

class AppEnvironmentConfig {
  final AppEnvironment environment;
  final String baseUrl;
  final String database;
  final bool enableDebugLogs;

  const AppEnvironmentConfig({
    required this.environment,
    required this.baseUrl,
    required this.database,
    required this.enableDebugLogs,
  });

  /// Build-time switch controlling both Dart and native Android/iOS FCM FID mode.
  ///
  /// Keep `false` in production until the Odoo backend confirms FID support.
  /// Test FID builds with: `--dart-define=USE_FCM_FID=true`.
  static const bool fcmFidEnabled = bool.fromEnvironment(
    'USE_FCM_FID',
    defaultValue: false,
  );

  /// Active FCM registration mode derived from [fcmFidEnabled].
  static PushRegistrationMode get pushRegistrationMode => fcmFidEnabled
      ? PushRegistrationMode.fid
      : PushRegistrationMode.legacyToken;

  /// Payload field name sent to `POST /api/save_fcm_token`.
  ///
  /// Defaults to `fcm_token` for backward compatibility (Firebase accepts FIDs
  /// in the legacy `token` field during transition). Override once backend
  /// confirms a dedicated field, e.g. `--dart-define=PUSH_TOKEN_FIELD=fid`.
  static const String pushTokenField = String.fromEnvironment(
    'PUSH_TOKEN_FIELD',
    defaultValue: 'fcm_token',
  );

  /// Whether to include `"identifier_type": "fid" | "fcm_token"` in the
  /// registration sync payload. Disabled by default until backend accepts it.
  static const bool pushIncludeIdentifierType = bool.fromEnvironment(
    'PUSH_INCLUDE_IDENTIFIER_TYPE',
    defaultValue: false,
  );

  /// Whether logout should invoke `FirebaseMessaging.instance.unregister()`
  /// in FID mode. Disabled by default to preserve current logout behavior
  /// until backend-side cleanup and auto-init policy are confirmed.
  static const bool pushUnregisterOnLogout = bool.fromEnvironment(
    'PUSH_UNREGISTER_ON_LOGOUT',
    defaultValue: false,
  );

  static const String _envRaw = String.fromEnvironment(
    'APP_ENV',
    defaultValue: 'development',
  );

  static const String _overrideBaseUrl = String.fromEnvironment(
    'ODOO_BASE_URL',
    defaultValue: '',
  );

  static const String _overrideDb = String.fromEnvironment(
    'ODOO_DB',
    defaultValue: '',
  );

  /// Single centralized default backend URL (configurable dev/staging/prod).
  static const String defaultBackendBaseUrl =
      'https://9374-117-222-140-113.ngrok-free.app';

  /// Single centralized default database name on the active Odoo 18.0 backend.
  static const String defaultBackendDb = 'test18';

  static const String _stagingBaseUrl = String.fromEnvironment(
    'ODOO_STAGING_URL',
    defaultValue: defaultBackendBaseUrl,
  );
  static const String _stagingDb = String.fromEnvironment(
    'ODOO_STAGING_DB',
    defaultValue: defaultBackendDb,
  );

  static const String _prodBaseUrl = String.fromEnvironment(
    'ODOO_PROD_URL',
    defaultValue: defaultBackendBaseUrl,
  );
  static const String _prodDb = String.fromEnvironment(
    'ODOO_PROD_DB',
    defaultValue: defaultBackendDb,
  );

  static AppEnvironment parseEnvironment(String raw) {
    switch (raw.trim().toLowerCase()) {
      case 'prod':
      case 'production':
        return AppEnvironment.production;
      case 'stage':
      case 'staging':
        return AppEnvironment.staging;
      default:
        return AppEnvironment.development;
    }
  }

  static AppEnvironmentConfig forEnvironment(
    AppEnvironment env, {
    String? baseUrlOverride,
    String? dbOverride,
  }) {
    final overrideUrl = (baseUrlOverride ?? _overrideBaseUrl).trim();
    final overrideDb = (dbOverride ?? _overrideDb).trim();

    switch (env) {
      case AppEnvironment.production:
        return AppEnvironmentConfig(
          environment: AppEnvironment.production,
          baseUrl: overrideUrl.isNotEmpty ? overrideUrl : _prodBaseUrl,
          database: overrideDb.isNotEmpty ? overrideDb : _prodDb,
          enableDebugLogs: false,
        );
      case AppEnvironment.staging:
        return AppEnvironmentConfig(
          environment: AppEnvironment.staging,
          baseUrl: overrideUrl.isNotEmpty ? overrideUrl : _stagingBaseUrl,
          database: overrideDb.isNotEmpty ? overrideDb : _stagingDb,
          enableDebugLogs: true,
        );
      case AppEnvironment.development:
        return AppEnvironmentConfig(
          environment: AppEnvironment.development,
          baseUrl: overrideUrl.isNotEmpty ? overrideUrl : defaultBackendBaseUrl,
          database: overrideDb.isNotEmpty ? overrideDb : defaultBackendDb,
          enableDebugLogs: true,
        );
    }
  }

  /// Active configuration for the current build.
  static final AppEnvironmentConfig current = forEnvironment(
    parseEnvironment(_envRaw),
  );

  String get environmentLabel {
    switch (environment) {
      case AppEnvironment.development:
        return 'Development';
      case AppEnvironment.staging:
        return 'Staging';
      case AppEnvironment.production:
        return 'Production';
    }
  }
}
