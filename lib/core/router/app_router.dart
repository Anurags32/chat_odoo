import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../entitlements/premium_entitlement.dart';
import '../../features/splash/presentation/pages/splash_screen.dart';
import '../../features/onboarding/presentation/pages/onboarding_screen.dart';
import '../../features/auth/presentation/pages/login_screen.dart';
import '../../features/auth/domain/models/api_user_model.dart';
import '../../features/home/presentation/pages/home_shell_screen.dart';
import '../../features/chat/presentation/pages/real_chat_screen.dart';
import '../../features/groups/presentation/pages/group_chat_screen.dart';
import '../../features/groups/domain/models/group_model.dart';
import '../../features/call/presentation/pages/audio_call_screen.dart';
import '../../features/call/presentation/pages/video_call_screen.dart';
import '../../features/call/presentation/pages/group_call_screen.dart';
import '../../features/call/presentation/pages/call_history_screen.dart';
import '../../features/call/data/models/call_model.dart';
import '../../features/call/presentation/pages/rtc_connection_screen.dart';
import '../../features/call/presentation/pages/rtc_debug_log_screen.dart';

class AppNavigation {
  AppNavigation._();

  /// Safely navigate back without crashing (`GoError: nothing to pop`) or
  /// unexpectedly exiting the app when launched into a deep route (e.g. from a notification).
  static void safePop(
    BuildContext context, {
    String fallbackRoute = AppRouter.home,
  }) {
    final goRouter = GoRouter.maybeOf(context);
    if (goRouter != null) {
      if (goRouter.canPop()) {
        goRouter.pop();
        return;
      }
      goRouter.go(fallbackRoute);
      return;
    }
    final nav = Navigator.maybeOf(context);
    if (nav != null && nav.canPop()) {
      nav.pop();
    }
  }
}

class AppRouter {
  static const String splash = '/';
  static const String onboarding = '/onboarding';
  static const String login = '/login';
  static const String home = '/home';
  static const String apiUsers = '/api-users'; // alias to home
  static const String chat = '/chat';
  static const String groupChat = '/group-chat';
  static const String audioCall = '/audio-call';
  static const String videoCall = '/video-call';
  static const String groupCall = '/group-call';
  static const String callHistory = '/call-history';
  static const String rtcConnect = '/rtc-connect';
  static const String rtcLogs = '/rtc-logs';

  static final GoRouter router = GoRouter(
    initialLocation: splash,
    routes: [
      GoRoute(
        path: splash,
        pageBuilder: (context, state) => CustomTransitionPage(
          key: state.pageKey,
          child: const SplashScreen(),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            return FadeTransition(opacity: animation, child: child);
          },
        ),
      ),
      GoRoute(
        path: onboarding,
        pageBuilder: (context, state) => CustomTransitionPage(
          key: state.pageKey,
          child: const OnboardingScreen(),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            return FadeTransition(opacity: animation, child: child);
          },
        ),
      ),
      GoRoute(
        path: login,
        pageBuilder: (context, state) => CustomTransitionPage(
          key: state.pageKey,
          child: const LoginScreen(),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            return FadeTransition(opacity: animation, child: child);
          },
        ),
      ),
      GoRoute(
        path: home,
        pageBuilder: (context, state) => CustomTransitionPage(
          key: state.pageKey,
          child: const HomeShellScreen(),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            return FadeTransition(opacity: animation, child: child);
          },
        ),
      ),
      // Backward compatibility alias for apiUsers
      GoRoute(
        path: apiUsers,
        pageBuilder: (context, state) => CustomTransitionPage(
          key: state.pageKey,
          child: const HomeShellScreen(),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            return FadeTransition(opacity: animation, child: child);
          },
        ),
      ),
      GoRoute(
        path: chat,
        pageBuilder: (context, state) {
          ApiUserModel user;
          if (state.extra is ApiUserModel) {
            user = state.extra as ApiUserModel;
          } else if (state.extra is Map<String, dynamic>) {
            final map = state.extra as Map<String, dynamic>;
            final rawPartner =
                map['partner_id'] ?? map['partnerId'] ?? map['sender_id'];
            final rawChannel =
                map['channel_id'] ?? map['channelId'] ?? map['res_id'];
            user = ApiUserModel(
              id: (map['id'] is int)
                  ? map['id'] as int
                  : int.tryParse(map['id']?.toString() ?? '0') ?? 0,
              name:
                  map['name'] as String? ??
                  map['sender_name'] as String? ??
                  'Chat',
              email: map['email'] as String?,
              partnerId: (rawPartner is int)
                  ? rawPartner
                  : int.tryParse(rawPartner?.toString() ?? '0') ?? 0,
              channelId: (rawChannel is int)
                  ? rawChannel
                  : int.tryParse(rawChannel?.toString() ?? ''),
              avatar: map['avatar'] as String?,
              imStatus: map['im_status'] as String? ?? 'offline',
            );
          } else {
            final q = state.uri.queryParameters;
            user = ApiUserModel(
              id: int.tryParse(q['id'] ?? '0') ?? 0,
              name: q['name'] ?? q['sender_name'] ?? 'Chat',
              email: q['email'],
              partnerId:
                  int.tryParse(q['partner_id'] ?? q['sender_id'] ?? '0') ?? 0,
              channelId: int.tryParse(q['channel_id'] ?? ''),
              avatar: q['avatar'],
              imStatus: q['im_status'] ?? 'offline',
            );
          }

          return CustomTransitionPage(
            key: state.pageKey,
            child: RealChatScreen(user: user),
            transitionsBuilder:
                (context, animation, secondaryAnimation, child) {
                  const begin = Offset(1.0, 0.0);
                  const end = Offset.zero;
                  const curve = Curves.easeInOut;
                  var tween = Tween(
                    begin: begin,
                    end: end,
                  ).chain(CurveTween(curve: curve));
                  return SlideTransition(
                    position: animation.drive(tween),
                    child: child,
                  );
                },
          );
        },
      ),
      GoRoute(
        path: groupChat,
        pageBuilder: (context, state) {
          GroupModel group;
          if (state.extra is GroupModel) {
            group = state.extra as GroupModel;
          } else if (state.extra is Map<String, dynamic>) {
            final map = state.extra as Map<String, dynamic>;
            group = GroupModel(
              channelId: (map['channel_id'] is int)
                  ? map['channel_id'] as int
                  : int.tryParse(map['channel_id']?.toString() ?? '0') ?? 0,
              name:
                  map['group_name'] as String? ??
                  map['name'] as String? ??
                  'Group Chat',
              memberCount: (map['member_count'] is int)
                  ? map['member_count'] as int
                  : int.tryParse(map['member_count']?.toString() ?? '0') ?? 0,
              avatar: map['avatar'] as String?,
              description: map['description'] as String?,
            );
          } else {
            final q = state.uri.queryParameters;
            group = GroupModel(
              channelId: int.tryParse(q['channel_id'] ?? '0') ?? 0,
              name: q['name'] ?? q['group_name'] ?? 'Group Chat',
              memberCount: int.tryParse(q['member_count'] ?? '0') ?? 0,
              avatar: q['avatar'],
              description: q['description'],
            );
          }

          return CustomTransitionPage(
            key: state.pageKey,
            child: GroupChatScreen(group: group),
            transitionsBuilder:
                (context, animation, secondaryAnimation, child) {
                  const begin = Offset(1.0, 0.0);
                  const end = Offset.zero;
                  const curve = Curves.easeInOut;
                  var tween = Tween(
                    begin: begin,
                    end: end,
                  ).chain(CurveTween(curve: curve));
                  return SlideTransition(
                    position: animation.drive(tween),
                    child: child,
                  );
                },
          );
        },
      ),
      GoRoute(
        path: audioCall,
        redirect: (_, __) =>
            PremiumEntitlementService.instance.canMakeVoiceCall ? null : home,
        pageBuilder: (context, state) => MaterialPage(
          child: AudioCallScreen(extra: state.extra as Map<String, dynamic>?),
        ),
      ),
      GoRoute(
        path: videoCall,
        redirect: (_, __) =>
            PremiumEntitlementService.instance.canMakeVideoCall ? null : home,
        pageBuilder: (context, state) => MaterialPage(
          child: VideoCallScreen(extra: state.extra as Map<String, dynamic>?),
        ),
      ),
      GoRoute(
        path: groupCall,
        redirect: (_, __) =>
            PremiumEntitlementService.instance.canUseGroupCalls ? null : home,
        pageBuilder: (context, state) {
          final extra = state.extra as Map<String, dynamic>? ?? {};
          final channelName =
              extra['channel_name'] as String? ?? 'Group Conference';
          final callType = extra['call_type'] as CallType? ?? CallType.video;
          final members =
              (extra['members'] as List?)?.cast<String>() ?? <String>[];

          return MaterialPage(
            child: GroupCallScreen(
              channelName: channelName,
              callType: callType,
              initialMembers: members,
            ),
          );
        },
      ),
      GoRoute(
        path: callHistory,
        pageBuilder: (context, state) =>
            const MaterialPage(child: CallHistoryScreen()),
      ),
      GoRoute(
        path: rtcConnect,
        redirect: (_, __) =>
            PremiumEntitlementService.instance.isPremiumUser ? null : home,
        pageBuilder: (context, state) =>
            const MaterialPage(child: RtcConnectionScreen()),
      ),
      GoRoute(
        path: rtcLogs,
        pageBuilder: (context, state) =>
            const MaterialPage(child: RtcDebugLogScreen()),
      ),
    ],
  );
}
