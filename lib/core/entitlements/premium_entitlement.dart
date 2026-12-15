import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Immutable snapshot of the current user's subscription & calling entitlements.
///
/// Business policy: Voice Calling, Video Calling, and Group Calling are
/// **Premium-only** features. All standard/free users default to `isPremiumUser: false`
/// until verified backend subscription entitlement is granted.
class PremiumEntitlementState {
  final bool isPremiumUser;
  final String planName;
  final String? planSubtitle;

  const PremiumEntitlementState({
    this.isPremiumUser = false,
    this.planName = 'Free Plan',
    this.planSubtitle = 'Chat, Media, Voice Notes & Reactions',
  });

  /// Centralized feature gates — kept granular so calling tiers can evolve cleanly.
  bool get canMakeVoiceCall => isPremiumUser;
  bool get canMakeVideoCall => isPremiumUser;
  bool get canUseGroupCalls => isPremiumUser;
  bool get canReceiveCalls => isPremiumUser;

  bool canMakeCall({required bool isVideo}) =>
      isVideo ? canMakeVideoCall : canMakeVoiceCall;

  PremiumEntitlementState copyWith({
    bool? isPremiumUser,
    String? planName,
    String? planSubtitle,
  }) {
    return PremiumEntitlementState(
      isPremiumUser: isPremiumUser ?? this.isPremiumUser,
      planName: planName ?? this.planName,
      planSubtitle: planSubtitle ?? this.planSubtitle,
    );
  }
}

/// Process-wide entitlement service usable from both Riverpod UI/providers AND
/// headless/static contexts (FCM background isolate, CallKit, GoRouter guards,
/// Notification tap routing) so calling can never be bypassed.
class PremiumEntitlementService {
  PremiumEntitlementService._();
  static final PremiumEntitlementService instance =
      PremiumEntitlementService._();

  /// Master release gate. Keeping this `false` ensures calling remains strictly
  /// disabled for free users across the entire app while preserving all calling
  /// services, WebRTC signaling, and UI ready for future Premium activation.
  static const bool _callingEnabledByBuild = bool.fromEnvironment(
    'ENABLE_PREMIUM_CALLING',
    defaultValue: false,
  );

  PremiumEntitlementState _current = const PremiumEntitlementState(
    isPremiumUser: false,
    planName: 'Free Plan',
  );

  PremiumEntitlementState get current => _current;

  bool get isPremiumUser => _current.isPremiumUser;
  bool get canMakeVoiceCall => _current.canMakeVoiceCall;
  bool get canMakeVideoCall => _current.canMakeVideoCall;
  bool get canUseGroupCalls => _current.canUseGroupCalls;
  bool get canReceiveCalls => _current.canReceiveCalls;

  /// Future-ready backend sync hook: parses subscription flags when the Odoo
  /// backend introduces premium subscription fields (e.g. `is_premium`,
  /// `subscription_plan`, `can_call`), while staying disabled for free users.
  PremiumEntitlementState syncFromBackendPayload(Map<String, dynamic>? payload) {
    if (!_callingEnabledByBuild || payload == null) {
      _current = const PremiumEntitlementState(isPremiumUser: false);
      return _current;
    }
    final rawPremium =
        payload['is_premium'] ?? payload['isPremium'] ?? payload['has_premium'];
    final tier =
        (payload['subscription_tier'] ?? payload['plan'] ?? '')
            .toString()
            .toLowerCase();
    final entitled =
        rawPremium == true ||
        rawPremium?.toString().toLowerCase() == 'true' ||
        tier == 'premium' ||
        tier == 'pro' ||
        tier == 'enterprise';

    _current = entitled
        ? const PremiumEntitlementState(
            isPremiumUser: true,
            planName: 'Premium Plan',
            planSubtitle: 'All Chat Features + HD Voice & Video Calling',
          )
        : const PremiumEntitlementState(isPremiumUser: false);
    return _current;
  }

  /// Reset entitlement to Free on logout.
  void reset() {
    _current = const PremiumEntitlementState(isPremiumUser: false);
  }

  /// Explicit test override so automated tests can verify BOTH free-user blocks
  /// and future Premium-user activation paths without altering production defaults.
  @visibleForTesting
  void setForTesting({required bool isPremiumUser}) {
    _current = isPremiumUser
        ? const PremiumEntitlementState(
            isPremiumUser: true,
            planName: 'Premium Plan',
            planSubtitle: 'All Chat Features + HD Voice & Video Calling',
          )
        : const PremiumEntitlementState(isPremiumUser: false);
  }
}

class PremiumEntitlementNotifier
    extends StateNotifier<PremiumEntitlementState> {
  final PremiumEntitlementService _service;

  PremiumEntitlementNotifier([PremiumEntitlementService? service])
    : _service = service ?? PremiumEntitlementService.instance,
      super((service ?? PremiumEntitlementService.instance).current);

  void syncFromBackend(Map<String, dynamic>? payload) {
    state = _service.syncFromBackendPayload(payload);
  }

  void reset() {
    _service.reset();
    state = _service.current;
  }

  @visibleForTesting
  void setForTesting({required bool isPremiumUser}) {
    _service.setForTesting(isPremiumUser: isPremiumUser);
    state = _service.current;
  }
}

final premiumEntitlementProvider =
    StateNotifierProvider<PremiumEntitlementNotifier, PremiumEntitlementState>((
      ref,
    ) {
      return PremiumEntitlementNotifier();
    });
