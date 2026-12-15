/// Centralized environment-based backend configuration.
///
/// Switch environments at build/run time without editing source files:
///   flutter run --dart-define=APP_ENV=development
///   flutter run --dart-define=APP_ENV=staging --dart-define=ODOO_BASE_URL=https://staging.example.com --dart-define=ODOO_DB=staging_db
///   flutter run --dart-define=APP_ENV=production --dart-define=ODOO_BASE_URL=https://prod.example.com --dart-define=ODOO_DB=prod_db
library;

enum AppEnvironment { development, staging, production }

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
      'https://sanitizer-marsupial-delegator.ngrok-free.dev';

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
