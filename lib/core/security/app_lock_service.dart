import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Persists App Lock configuration, verifies salted SHA-256 App PINs in
/// Keychain/Keystore, and bridges native Biometric / Device Credential auth.
class AppLockService {
  AppLockService({
    LocalAuthentication? localAuth,
    FlutterSecureStorage? secureStorage,
  }) : _localAuth = localAuth ?? LocalAuthentication(),
       _secureStorage =
           secureStorage ??
           const FlutterSecureStorage(
             aOptions: AndroidOptions(resetOnError: true),
             iOptions: IOSOptions(
               accessibility: KeychainAccessibility.first_unlock,
             ),
           );

  static final AppLockService instance = AppLockService();

  static const String _enabledKey = 'app_lock_enabled';
  static const String _timeoutSecondsKey = 'app_lock_timeout_seconds';
  static const String _pinHashKey = 'app_lock_pin_hash';
  static const String _pinSaltKey = 'app_lock_pin_salt';

  /// Supported configurable inactivity / background lock timeouts (seconds).
  /// `0` means lock immediately whenever the phone screen locks or app backgrounds.
  static const List<int> supportedTimeouts = <int>[0, 30, 60, 300];

  final LocalAuthentication _localAuth;
  final FlutterSecureStorage _secureStorage;

  Future<SharedPreferences?> _prefs() async {
    try {
      return await SharedPreferences.getInstance();
    } catch (_) {
      return null;
    }
  }

  /// App Lock defaults to ENABLED so logged-in chat content is protected
  /// immediately whenever the mobile screen locks or app goes to background.
  Future<bool> isAppLockEnabled() async {
    final prefs = await _prefs();
    return prefs?.getBool(_enabledKey) ?? true;
  }

  Future<void> setAppLockEnabled(bool enabled) async {
    final prefs = await _prefs();
    await prefs?.setBool(_enabledKey, enabled);
  }

  /// Lock timeout in seconds after app backgrounds / screen locks.
  /// Defaults to `0` (immediately on screen lock / background).
  Future<int> getLockTimeoutSeconds() async {
    final prefs = await _prefs();
    final raw = prefs?.getInt(_timeoutSecondsKey);
    if (raw == null || raw < 0) return 0;
    return raw;
  }

  Future<void> setLockTimeoutSeconds(int seconds) async {
    final prefs = await _prefs();
    await prefs?.setInt(_timeoutSecondsKey, seconds < 0 ? 0 : seconds);
  }

  /// Check whether the device supports biometrics or OS screen-lock credentials.
  Future<bool> canUseDeviceAuth() async {
    try {
      final supported = await _localAuth.isDeviceSupported();
      final canCheck = await _localAuth.canCheckBiometrics;
      return supported || canCheck;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Trigger native OS Biometric / Face ID / Fingerprint / Device PIN prompt.
  Future<bool> authenticateWithDevice({
    String reason = 'Authenticate to unlock your private chats',
  }) async {
    try {
      return await _localAuth.authenticate(
        localizedReason: reason,
        biometricOnly: false,
        sensitiveTransaction: true,
        persistAcrossBackgrounding: true,
      );
    } on PlatformException catch (e) {
      if (kDebugMode) {
        debugPrint('[AppLock] Native auth PlatformException: ${e.code}');
      }
      return false;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[AppLock] Native auth error: $e');
      }
      return false;
    }
  }

  Future<bool> hasCustomPin() async {
    try {
      final hash = await _secureStorage.read(key: _pinHashKey);
      return hash != null && hash.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Store a salted SHA-256 hash of a 4-to-6 digit App PIN in encrypted storage.
  Future<bool> setCustomPin(String pin) async {
    final clean = pin.trim();
    if (clean.length < 4 || clean.length > 6 || !RegExp(r'^\d+$').hasMatch(clean)) {
      return false;
    }
    final salt = _generateSalt();
    final hash = _hashPin(clean, salt);
    try {
      await _secureStorage.write(key: _pinSaltKey, value: salt);
      await _secureStorage.write(key: _pinHashKey, value: hash);
      return true;
    } catch (e) {
      if (kDebugMode) debugPrint('[AppLock] Failed saving PIN: $e');
      return false;
    }
  }

  Future<bool> verifyCustomPin(String pin) async {
    try {
      final salt = await _secureStorage.read(key: _pinSaltKey);
      final storedHash = await _secureStorage.read(key: _pinHashKey);
      if (salt == null || storedHash == null || storedHash.isEmpty) {
        return false;
      }
      return _constantTimeEquals(_hashPin(pin.trim(), salt), storedHash);
    } catch (_) {
      return false;
    }
  }

  Future<void> clearCustomPin() async {
    try {
      await _secureStorage.delete(key: _pinHashKey);
      await _secureStorage.delete(key: _pinSaltKey);
    } catch (_) {}
  }

  String _generateSalt() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    return base64UrlEncode(bytes);
  }

  String _hashPin(String pin, String salt) {
    final digest = sha256.convert(utf8.encode('$salt::$pin'));
    return digest.toString();
  }

  bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  static String formatTimeoutLabel(int seconds) {
    if (seconds <= 0) return 'Immediately';
    if (seconds < 60) return 'After $seconds seconds';
    final mins = seconds ~/ 60;
    return mins == 1 ? 'After 1 minute' : 'After $mins minutes';
  }
}
