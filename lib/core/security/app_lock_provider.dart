import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'app_lock_service.dart';

class AppLockState {
  final bool isInitialized;
  final bool isEnabled;
  final bool isLocked;
  final bool showPrivacyShield;
  final bool isAuthenticating;
  final bool isDeviceAuthSupported;
  final bool hasCustomPin;
  final int lockTimeoutSeconds;
  final int failedPinAttempts;
  final DateTime? pinCooldownUntil;
  final String? errorMessage;

  const AppLockState({
    this.isInitialized = false,
    this.isEnabled = true,
    this.isLocked = false,
    this.showPrivacyShield = false,
    this.isAuthenticating = false,
    this.isDeviceAuthSupported = false,
    this.hasCustomPin = false,
    this.lockTimeoutSeconds = 0,
    this.failedPinAttempts = 0,
    this.pinCooldownUntil,
    this.errorMessage,
  });

  bool get shouldHideProtectedContent => isLocked || showPrivacyShield;

  AppLockState copyWith({
    bool? isInitialized,
    bool? isEnabled,
    bool? isLocked,
    bool? showPrivacyShield,
    bool? isAuthenticating,
    bool? isDeviceAuthSupported,
    bool? hasCustomPin,
    int? lockTimeoutSeconds,
    int? failedPinAttempts,
    DateTime? pinCooldownUntil,
    bool clearCooldown = false,
    String? errorMessage,
    bool clearError = false,
  }) {
    return AppLockState(
      isInitialized: isInitialized ?? this.isInitialized,
      isEnabled: isEnabled ?? this.isEnabled,
      isLocked: isLocked ?? this.isLocked,
      showPrivacyShield: showPrivacyShield ?? this.showPrivacyShield,
      isAuthenticating: isAuthenticating ?? this.isAuthenticating,
      isDeviceAuthSupported:
          isDeviceAuthSupported ?? this.isDeviceAuthSupported,
      hasCustomPin: hasCustomPin ?? this.hasCustomPin,
      lockTimeoutSeconds: lockTimeoutSeconds ?? this.lockTimeoutSeconds,
      failedPinAttempts: failedPinAttempts ?? this.failedPinAttempts,
      pinCooldownUntil: clearCooldown
          ? null
          : (pinCooldownUntil ?? this.pinCooldownUntil),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

/// Manages lifecycle-driven App Lock state across screen lock/unlock,
/// app switching, cold launches, and notification deep links without
/// invalidating the user's active Odoo session.
class AppLockNotifier extends StateNotifier<AppLockState> {
  final AppLockService _service;
  final DateTime Function() _now;

  DateTime? _backgroundedAt;
  DateTime? _lastAuthCompletedAt;
  bool _promptedThisLockCycle = false;
  bool _suppressBackgroundOnce = false;
  bool _isLoggedIn = false;

  static VoidCallback? _activePickerSuppressor;

  /// Suppress a single background transition when opening an intentional in-app
  /// system picker (camera, gallery, file picker) so users are not locked out
  /// mid-attachment selection. Screen lock & app switching remain fully enforced.
  static void suppressNextExternalPicker() {
    _activePickerSuppressor?.call();
  }

  AppLockNotifier({
    AppLockService? service,
    DateTime Function()? now,
  }) : _service = service ?? AppLockService.instance,
       _now = now ?? DateTime.now,
       super(const AppLockState()) {
    _activePickerSuppressor = suppressNextBackgroundLock;
  }

  @override
  void dispose() {
    if (_activePickerSuppressor == suppressNextBackgroundLock) {
      _activePickerSuppressor = null;
    }
    super.dispose();
  }

  /// Hydrate saved lock preferences & device capabilities at app startup.
  /// If the user already has an active login session and App Lock is enabled,
  /// locks immediately before any protected chat route becomes accessible.
  Future<void> initialize({required bool isLoggedIn}) async {
    _isLoggedIn = isLoggedIn;
    final enabled = await _service.isAppLockEnabled();
    final timeout = await _service.getLockTimeoutSeconds();
    final deviceSupported = await _service.canUseDeviceAuth();
    final hasPin = await _service.hasCustomPin();

    final shouldLockOnBoot = isLoggedIn && enabled;

    state = state.copyWith(
      isInitialized: true,
      isEnabled: enabled,
      lockTimeoutSeconds: timeout,
      isDeviceAuthSupported: deviceSupported,
      hasCustomPin: hasPin,
      isLocked: shouldLockOnBoot,
      showPrivacyShield: shouldLockOnBoot,
      clearError: true,
    );

    if (shouldLockOnBoot && deviceSupported) {
      unawaited(triggerAutoUnlockPrompt());
    }
  }

  /// Sync active session status (e.g. after explicit Login).
  /// Login itself authenticates the user, so the session starts unlocked while
  /// arming lifecycle locking for the very next screen lock or background event.
  Future<void> onUserLoggedIn() async {
    _isLoggedIn = true;
    _backgroundedAt = null;
    _promptedThisLockCycle = false;
    final enabled = await _service.isAppLockEnabled();
    final timeout = await _service.getLockTimeoutSeconds();
    final deviceSupported = await _service.canUseDeviceAuth();
    final hasPin = await _service.hasCustomPin();
    state = state.copyWith(
      isInitialized: true,
      isEnabled: enabled,
      lockTimeoutSeconds: timeout,
      isDeviceAuthSupported: deviceSupported,
      hasCustomPin: hasPin,
      isLocked: false,
      showPrivacyShield: false,
      clearError: true,
    );
  }

  /// Clear lock overlay when user signs out so Login screen is immediately usable.
  void onUserLoggedOut() {
    _isLoggedIn = false;
    _backgroundedAt = null;
    _promptedThisLockCycle = false;
    _suppressBackgroundOnce = false;
    state = state.copyWith(
      isLocked: false,
      showPrivacyShield: false,
      isAuthenticating: false,
      failedPinAttempts: 0,
      clearCooldown: true,
      clearError: true,
    );
  }

  /// Temporarily suppress a single background lock when intentionally launching
  /// an external OS picker (camera, gallery, file picker, share sheet).
  void suppressNextBackgroundLock() {
    _suppressBackgroundOnce = true;
  }

  /// Handle Flutter [AppLifecycleState] transitions accurately across Android & iOS.
  void onLifecycleChanged(
    AppLifecycleState lifecycleState, {
    bool? isLoggedInOverride,
  }) {
    if (isLoggedInOverride != null) {
      _isLoggedIn = isLoggedInOverride;
    }

    if (!_isLoggedIn || !state.isEnabled) {
      if (state.isLocked || state.showPrivacyShield) {
        state = state.copyWith(isLocked: false, showPrivacyShield: false);
      }
      return;
    }

    // Ignore lifecycle fluctuations caused directly by our own OS BiometricPrompt
    // dialog appearing/dismissing so we never enter an infinite re-lock loop.
    if (state.isAuthenticating) {
      return;
    }

    switch (lifecycleState) {
      case AppLifecycleState.inactive:
        // Immediately obscure chat content during transitions (screen lock,
        // app switcher snapshot, notification center) without hard-locking on
        // momentary in-app overlays unless `hidden`/`paused` follows.
        if (!state.showPrivacyShield) {
          state = state.copyWith(showPrivacyShield: true);
        }
        break;

      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        if (_suppressBackgroundOnce) {
          return;
        }
        _backgroundedAt ??= _now();
        _promptedThisLockCycle = false;
        final lockImmediately = state.lockTimeoutSeconds <= 0;
        state = state.copyWith(
          showPrivacyShield: true,
          isLocked: state.isLocked || lockImmediately,
          clearError: true,
        );
        break;

      case AppLifecycleState.resumed:
        if (_suppressBackgroundOnce) {
          _suppressBackgroundOnce = false;
          _backgroundedAt = null;
          if (!state.isLocked && state.showPrivacyShield) {
            state = state.copyWith(showPrivacyShield: false);
          }
          return;
        }

        // Brief 1.5s guard immediately after a successful biometric prompt so
        // trailing Android OEM `resumed` callbacks don't re-prompt.
        if (_lastAuthCompletedAt != null &&
            _now().difference(_lastAuthCompletedAt!).inMilliseconds < 1500 &&
            !state.isLocked) {
          _backgroundedAt = null;
          if (state.showPrivacyShield) {
            state = state.copyWith(showPrivacyShield: false);
          }
          return;
        }

        if (_backgroundedAt != null) {
          final elapsed = _now().difference(_backgroundedAt!).inSeconds;
          final shouldLock =
              state.isLocked || elapsed >= state.lockTimeoutSeconds;

          if (shouldLock) {
            state = state.copyWith(
              isLocked: true,
              showPrivacyShield: true,
              clearError: true,
            );
            if (state.isDeviceAuthSupported && !_promptedThisLockCycle) {
              unawaited(triggerAutoUnlockPrompt());
            }
          } else {
            _backgroundedAt = null;
            state = state.copyWith(showPrivacyShield: false);
          }
        } else if (!state.isLocked && state.showPrivacyShield) {
          // Transient `inactive` -> `resumed` without actual backgrounding
          // (e.g. permission dialog, volume HUD, notification shade peek).
          state = state.copyWith(showPrivacyShield: false);
        }
        break;
    }
  }

  /// Explicitly lock the app right now (e.g. from Profile > Security).
  void lockNow() {
    if (!_isLoggedIn) return;
    _backgroundedAt = _now();
    _promptedThisLockCycle = false;
    state = state.copyWith(
      isLocked: true,
      showPrivacyShield: true,
      clearError: true,
    );
  }

  /// Automatically launch OS Biometric / Device Lock prompt once per lock cycle.
  Future<void> triggerAutoUnlockPrompt() async {
    if (!state.isLocked ||
        state.isAuthenticating ||
        _promptedThisLockCycle ||
        !state.isDeviceAuthSupported) {
      return;
    }
    _promptedThisLockCycle = true;
    // Brief delay lets Android/iOS finish transitioning the window to resumed
    // so BiometricPrompt attaches cleanly to the active FragmentActivity.
    await Future<void>.delayed(const Duration(milliseconds: 220));
    if (!mounted || !state.isLocked || state.isAuthenticating) return;
    await authenticateWithDevice();
  }

  /// Authenticate using native OS Biometrics (Face ID / Fingerprint) or device PIN/Pattern.
  Future<bool> authenticateWithDevice() async {
    if (state.isAuthenticating) return false;
    state = state.copyWith(isAuthenticating: true, clearError: true);

    bool authenticated = false;
    try {
      authenticated = await _service.authenticateWithDevice(
        reason: 'Verify your identity to access Virupaksh IT Solution chats',
      );
    } catch (e) {
      if (kDebugMode) debugPrint('[AppLock] authenticateWithDevice error: $e');
      authenticated = false;
    }

    if (!mounted) return authenticated;

    if (authenticated) {
      _backgroundedAt = null;
      _lastAuthCompletedAt = _now();
      _promptedThisLockCycle = false;
      state = state.copyWith(
        isAuthenticating: false,
        isLocked: false,
        showPrivacyShield: false,
        failedPinAttempts: 0,
        clearCooldown: true,
        clearError: true,
      );
      return true;
    }

    state = state.copyWith(
      isAuthenticating: false,
      isLocked: true,
      showPrivacyShield: true,
      errorMessage: 'Authentication cancelled or failed. Try again to unlock.',
    );
    return false;
  }

  /// Verify custom 4-6 digit App PIN fallback stored as salted SHA-256 hash.
  Future<bool> unlockWithPin(String pin) async {
    final cooldown = state.pinCooldownUntil;
    if (cooldown != null && _now().isBefore(cooldown)) {
      final remaining = cooldown.difference(_now()).inSeconds + 1;
      state = state.copyWith(
        errorMessage: 'Too many attempts. Try again in ${remaining}s.',
      );
      return false;
    }

    final ok = await _service.verifyCustomPin(pin);
    if (!mounted) return ok;

    if (ok) {
      _backgroundedAt = null;
      _lastAuthCompletedAt = _now();
      _promptedThisLockCycle = false;
      state = state.copyWith(
        isLocked: false,
        showPrivacyShield: false,
        failedPinAttempts: 0,
        clearCooldown: true,
        clearError: true,
      );
      return true;
    }

    final nextAttempts = state.failedPinAttempts + 1;
    final applyCooldown = nextAttempts >= 5;
    state = state.copyWith(
      failedPinAttempts: nextAttempts,
      pinCooldownUntil: applyCooldown
          ? _now().add(const Duration(seconds: 30))
          : null,
      errorMessage: applyCooldown
          ? 'Too many incorrect PIN attempts. Wait 30 seconds.'
          : 'Incorrect PIN. Please try again.',
    );
    return false;
  }

  /// Create a new 4-6 digit App PIN (also used on devices without OS screen lock).
  Future<bool> setupPinAndUnlock(String pin) async {
    final saved = await _service.setCustomPin(pin);
    if (!mounted) return saved;
    if (!saved) {
      state = state.copyWith(errorMessage: 'Enter a valid 4 to 6 digit PIN.');
      return false;
    }
    _backgroundedAt = null;
    _lastAuthCompletedAt = _now();
    _promptedThisLockCycle = false;
    state = state.copyWith(
      hasCustomPin: true,
      isLocked: false,
      showPrivacyShield: false,
      failedPinAttempts: 0,
      clearCooldown: true,
      clearError: true,
    );
    return true;
  }

  Future<bool> updateCustomPin(String pin) async {
    final saved = await _service.setCustomPin(pin);
    if (saved && mounted) {
      state = state.copyWith(hasCustomPin: true, clearError: true);
    }
    return saved;
  }

  Future<void> removeCustomPin() async {
    await _service.clearCustomPin();
    if (mounted) {
      state = state.copyWith(hasCustomPin: false);
    }
  }

  Future<void> setEnabled(bool enabled) async {
    await _service.setAppLockEnabled(enabled);
    if (!mounted) return;
    if (!enabled) {
      _backgroundedAt = null;
      _promptedThisLockCycle = false;
    }
    state = state.copyWith(
      isEnabled: enabled,
      isLocked: enabled ? state.isLocked : false,
      showPrivacyShield: enabled ? state.showPrivacyShield : false,
      clearError: true,
    );
  }

  Future<void> setLockTimeoutSeconds(int seconds) async {
    await _service.setLockTimeoutSeconds(seconds);
    if (mounted) {
      state = state.copyWith(lockTimeoutSeconds: seconds < 0 ? 0 : seconds);
    }
  }

  void clearError() {
    if (state.errorMessage != null) {
      state = state.copyWith(clearError: true);
    }
  }
}

final appLockProvider = StateNotifierProvider<AppLockNotifier, AppLockState>((
  ref,
) {
  return AppLockNotifier();
});
