import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../theme/app_colors.dart';
import '../theme/app_dimensions.dart';
import 'app_lock_provider.dart';

/// Root security gate rendered above the entire router tree in `MaterialApp.router`'s
/// `builder`. Prevents any back-navigation, swipe-back, route-push, or OS snapshot
/// from exposing chat messages, attachments, or voice notes before authentication.
class AppLockGate extends ConsumerWidget {
  final Widget child;
  final VoidCallback? onSignOut;

  const AppLockGate({super.key, required this.child, this.onSignOut});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lockState = ref.watch(appLockProvider);

    return PopScope(
      canPop: !lockState.isLocked,
      child: Stack(
        children: [
          AbsorbPointer(
            absorbing: lockState.shouldHideProtectedContent,
            child: child,
          ),
          if (lockState.isLocked)
            Positioned.fill(
              child: AppLockScreen(onSignOut: onSignOut),
            )
          else if (lockState.showPrivacyShield)
            const Positioned.fill(child: _PrivacyShieldOverlay()),
        ],
      ),
    );
  }
}

/// Opaque privacy shield displayed immediately during `inactive` / `paused` /
/// `hidden` transitions so OS Recent Apps thumbnails and lock-screen wakes
/// never expose private chat content.
class _PrivacyShieldOverlay extends StatelessWidget {
  const _PrivacyShieldOverlay();

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: isDark ? AppColors.darkBg : AppColors.lightBg,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                gradient: AppColors.buttonGradient,
                borderRadius: BorderRadius.circular(22),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.primary.withValues(alpha: 0.35),
                    blurRadius: 24,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: const Icon(
                Icons.lock_rounded,
                color: Colors.white,
                size: 34,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Virupaksh IT Solution',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: isDark
                    ? AppColors.darkTextPrimary
                    : AppColors.lightTextPrimary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Chats Protected',
              style: TextStyle(
                fontSize: 13,
                color: isDark
                    ? AppColors.darkTextSecondary
                    : AppColors.lightTextSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Interactive App Lock screen supporting:
/// 1. Native Biometrics (Fingerprint / Face ID) + OS Device PIN/Pattern via `local_auth`
/// 2. Optional salted SHA-256 App PIN keypad fallback
/// 3. One-time inline App PIN creation if a device has no OS screen lock enrolled
class AppLockScreen extends ConsumerStatefulWidget {
  final VoidCallback? onSignOut;

  const AppLockScreen({super.key, this.onSignOut});

  @override
  ConsumerState<AppLockScreen> createState() => _AppLockScreenState();
}

class _AppLockScreenState extends ConsumerState<AppLockScreen> {
  bool _showPinEntry = false;
  String _pinBuffer = '';
  String? _firstSetupPin; // Non-null during confirm step of first-time PIN setup

  void _appendDigit(String digit, AppLockState lockState) async {
    if (_pinBuffer.length >= 4) return;
    HapticFeedback.lightImpact();
    ref.read(appLockProvider.notifier).clearError();

    setState(() => _pinBuffer += digit);

    if (_pinBuffer.length == 4) {
      final entered = _pinBuffer;
      final isSetupMode =
          !lockState.isDeviceAuthSupported && !lockState.hasCustomPin;

      if (isSetupMode) {
        if (_firstSetupPin == null) {
          setState(() {
            _firstSetupPin = entered;
            _pinBuffer = '';
          });
          return;
        }
        if (_firstSetupPin == entered) {
          await ref.read(appLockProvider.notifier).setupPinAndUnlock(entered);
          if (mounted) {
            setState(() {
              _firstSetupPin = null;
              _pinBuffer = '';
            });
          }
        } else {
          HapticFeedback.heavyImpact();
          setState(() {
            _firstSetupPin = null;
            _pinBuffer = '';
          });
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('PINs did not match. Please try again.'),
                backgroundColor: AppColors.error,
              ),
            );
          }
        }
        return;
      }

      final ok = await ref.read(appLockProvider.notifier).unlockWithPin(entered);
      if (!ok && mounted) {
        HapticFeedback.heavyImpact();
        setState(() => _pinBuffer = '');
      }
    }
  }

  void _backspace() {
    if (_pinBuffer.isEmpty) return;
    HapticFeedback.selectionClick();
    setState(() {
      _pinBuffer = _pinBuffer.substring(0, _pinBuffer.length - 1);
    });
  }

  @override
  Widget build(BuildContext context) {
    final lockState = ref.watch(appLockProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final needsPinSetup =
        !lockState.isDeviceAuthSupported && !lockState.hasCustomPin;
    final showingKeypad =
        needsPinSetup || _showPinEntry || !lockState.isDeviceAuthSupported;

    return Material(
      color: isDark ? AppColors.darkBg : AppColors.lightBg,
      child: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              padding: const EdgeInsets.symmetric(
                horizontal: AppDimensions.space24,
                vertical: AppDimensions.space20,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: constraints.maxHeight - 40,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 380),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        // Branded Lock Badge
                        Container(
                          width: 76,
                          height: 76,
                          decoration: BoxDecoration(
                            gradient: AppColors.buttonGradient,
                            borderRadius: BorderRadius.circular(24),
                            boxShadow: [
                              BoxShadow(
                                color: AppColors.primary.withValues(
                                  alpha: 0.35,
                                ),
                                blurRadius: 28,
                                offset: const Offset(0, 10),
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.shield_outlined,
                            color: Colors.white,
                            size: 38,
                          ),
                        ),
                        const SizedBox(height: 20),
                        Text(
                          needsPinSetup
                              ? (_firstSetupPin == null
                                    ? 'Create App Lock PIN'
                                    : 'Confirm Your PIN')
                              : 'Virupaksh Chat Locked',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            color: isDark
                                ? AppColors.darkTextPrimary
                                : AppColors.lightTextPrimary,
                          ),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          needsPinSetup
                              ? (_firstSetupPin == null
                                    ? 'Set a 4-digit PIN to protect your chats whenever the screen locks.'
                                    : 'Re-enter your 4-digit PIN to finish securing your chats.')
                              : 'Authenticate to continue to your conversations. Your Odoo session remains active.',
                          style: TextStyle(
                            fontSize: 13.5,
                            height: 1.4,
                            color: isDark
                                ? AppColors.darkTextSecondary
                                : AppColors.lightTextSecondary,
                          ),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 24),

                        if (lockState.errorMessage != null) ...[
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.error.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: AppColors.error.withValues(alpha: 0.35),
                              ),
                            ),
                            child: Text(
                              lockState.errorMessage!,
                              style: const TextStyle(
                                color: AppColors.error,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                              textAlign: TextAlign.center,
                            ),
                          ),
                          const SizedBox(height: 20),
                        ],

                        if (!showingKeypad) ...[
                          SizedBox(
                            width: double.infinity,
                            height: 52,
                            child: ElevatedButton.icon(
                              key: const ValueKey('app_lock_biometric_btn'),
                              onPressed: lockState.isAuthenticating
                                  ? null
                                  : () => ref
                                        .read(appLockProvider.notifier)
                                        .authenticateWithDevice(),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.primary,
                                foregroundColor: Colors.white,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                              ),
                              icon: lockState.isAuthenticating
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Icon(Icons.fingerprint_rounded),
                              label: Text(
                                lockState.isAuthenticating
                                    ? 'Verifying...'
                                    : 'Unlock with Biometrics / Device Lock',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 15,
                                ),
                              ),
                            ),
                          ),
                          if (lockState.hasCustomPin) ...[
                            const SizedBox(height: 12),
                            TextButton.icon(
                              onPressed: () =>
                                  setState(() => _showPinEntry = true),
                              icon: const Icon(Icons.dialpad_rounded, size: 18),
                              label: const Text('Use App PIN Instead'),
                            ),
                          ],
                        ] else ...[
                          // PIN Dots
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: List.generate(4, (i) {
                              final filled = i < _pinBuffer.length;
                              return AnimatedContainer(
                                duration: const Duration(milliseconds: 140),
                                margin: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                                width: filled ? 18 : 15,
                                height: filled ? 18 : 15,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: filled
                                      ? AppColors.primary
                                      : Colors.transparent,
                                  border: Border.all(
                                    color: filled
                                        ? AppColors.primary
                                        : (isDark
                                              ? AppColors.darkBorder
                                              : AppColors.lightBorder),
                                    width: 2,
                                  ),
                                ),
                              );
                            }),
                          ),
                          const SizedBox(height: 24),
                          _buildKeypad(isDark, lockState),
                          if (lockState.isDeviceAuthSupported) ...[
                            const SizedBox(height: 12),
                            TextButton.icon(
                              onPressed: () {
                                setState(() {
                                  _showPinEntry = false;
                                  _pinBuffer = '';
                                });
                                ref
                                    .read(appLockProvider.notifier)
                                    .authenticateWithDevice();
                              },
                              icon: const Icon(
                                Icons.fingerprint_rounded,
                                size: 20,
                              ),
                              label: const Text('Use Biometrics / Device Lock'),
                            ),
                          ],
                        ],

                        if (widget.onSignOut != null) ...[
                          const SizedBox(height: 24),
                          TextButton(
                            onPressed: widget.onSignOut,
                            child: Text(
                              'Sign Out',
                              style: TextStyle(
                                color: AppColors.error.withValues(alpha: 0.85),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildKeypad(bool isDark, AppLockState lockState) {
    final rows = const [
      ['1', '2', '3'],
      ['4', '5', '6'],
      ['7', '8', '9'],
      ['', '0', 'back'],
    ];

    return Column(
      children: rows.map((row) {
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: row.map((key) {
              if (key.isEmpty) {
                return const SizedBox(width: 68, height: 60);
              }
              if (key == 'back') {
                return SizedBox(
                  width: 68,
                  height: 60,
                  child: IconButton(
                    key: const ValueKey('pin_backspace_btn'),
                    onPressed: _backspace,
                    icon: Icon(
                      Icons.backspace_outlined,
                      color: isDark
                          ? AppColors.darkTextPrimary
                          : AppColors.lightTextPrimary,
                    ),
                  ),
                );
              }
              return SizedBox(
                width: 68,
                height: 60,
                child: Material(
                  color: isDark
                      ? AppColors.darkSurface
                      : AppColors.lightSurface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                    side: BorderSide(
                      color: isDark
                          ? AppColors.darkBorder
                          : AppColors.lightBorder,
                    ),
                  ),
                  child: InkWell(
                    key: ValueKey('pin_digit_$key'),
                    borderRadius: BorderRadius.circular(18),
                    onTap: () => _appendDigit(key, lockState),
                    child: Center(
                      child: Text(
                        key,
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          color: isDark
                              ? AppColors.darkTextPrimary
                              : AppColors.lightTextPrimary,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        );
      }).toList(),
    );
  }
}
