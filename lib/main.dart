import 'dart:async';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/network/api_constants.dart';
import 'core/network/auth_interceptor.dart';
import 'core/network/odoo_bus_service.dart';
import 'core/router/app_router.dart';
import 'core/security/app_lock_provider.dart';
import 'core/security/app_lock_screen.dart';
import 'core/services/connectivity_service.dart';
import 'core/services/notification_service.dart';
import 'core/storage/storage_service.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/theme_provider.dart';
import 'features/auth/data/providers/auth_api_provider.dart';
import 'features/call/data/services/callkit_service.dart';
import 'features/call/data/services/push_notification_service.dart';
import 'features/call/data/services/push_registration_manager.dart';
import 'features/call/presentation/pages/incoming_call_dialog.dart';
import 'features/chat/data/providers/conversations_provider.dart';
import 'firebase_options.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
  } catch (e) {
    if (kDebugMode) debugPrint('[Firebase] Initialization error: $e');
  }

  FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);

  await StorageService.init();

  // Hydrate saved Odoo server URL & DB before initializing services
  final savedServer = await StorageService.instance.getServerUrl();
  final savedDb = await StorageService.instance.getDatabase();
  if (savedServer != null || savedDb != null) {
    ApiConstants.updateConfig(serverUrl: savedServer, database: savedDb);
  }

  await NotificationService.instance.initialize();

  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
    ),
  );

  runApp(const ProviderScope(child: MyApp()));
}

class MyApp extends ConsumerStatefulWidget {
  const MyApp({super.key});

  @override
  ConsumerState<MyApp> createState() => _MyAppState();
}

class _MyAppState extends ConsumerState<MyApp> with WidgetsBindingObserver {
  StreamSubscription<String>? _sessionSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _sessionSub = SessionEvents.onSessionExpired.listen((_) async {
      ref.read(appLockProvider.notifier).onUserLoggedOut();
      await PushRegistrationManager.shared.onSessionExpired();
      await StorageService.instance.clearAll();
      await OdooBusService.instance.disconnect();
      AppRouter.router.go(AppRouter.login);
    });

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final isLoggedIn = await StorageService.instance.isLoggedIn();
      if (mounted) {
        await ref
            .read(appLockProvider.notifier)
            .initialize(isLoggedIn: isLoggedIn);
      }

      ref.read(callKitServiceProvider).initialize();
      ref.read(pushNotificationServiceProvider).initialize();
      // Activate global chat-list / presence / offline-queue coordinator
      ref.read(conversationsMetaProvider);
      await NotificationService.instance.checkAppLaunchNotification();

      final cookie = await StorageService.instance.getSessionCookie();
      if (cookie != null && cookie.isNotEmpty) {
        OdooBusService.instance.connect();
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Synchronously apply App Lock & Privacy Shield BEFORE any async gap so
    // protected chat screens are never exposed on screen lock / app switch.
    final hasSessionSync =
        (StorageService.instance.getTokenSync()?.isNotEmpty ?? false) ||
        (StorageService.instance.getSessionCookieSync()?.isNotEmpty ?? false);
    ref
        .read(appLockProvider.notifier)
        .onLifecycleChanged(state, isLoggedInOverride: hasSessionSync);

    if (state == AppLifecycleState.resumed) {
      if (hasSessionSync) {
        unawaited(
          ref
              .read(pushNotificationServiceProvider)
              .retryPendingRegistrationSync(),
        );
      }
      StorageService.instance.getSessionCookie().then((cookie) {
        if (cookie != null && cookie.isNotEmpty) {
          if (OdooBusService.instance.status != BusStatus.connected) {
            OdooBusService.instance.connect();
          } else {
            OdooBusService.instance.sendPresenceUpdate(inactivityPeriodMs: 0);
          }
          ref
              .read(conversationsMetaProvider.notifier)
              .flushPendingOfflineReplies();
        }
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sessionSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeModeProvider);

    ref.listen<NetworkStatus>(connectivityProvider, (previous, next) {
      if (previous == NetworkStatus.offline && next == NetworkStatus.online) {
        unawaited(
          ref
              .read(pushNotificationServiceProvider)
              .retryPendingRegistrationSync(),
        );
      }
    });

    return MaterialApp.router(
      title: 'Virupaksh IT Solution',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: themeMode,
      routerConfig: AppRouter.router,
      builder: (context, child) {
        return AppLockGate(
          onSignOut: () async {
            await ref.read(authProvider.notifier).logout();
            AppRouter.router.go(AppRouter.login);
          },
          child: Stack(
            children: [if (child != null) child, const IncomingCallDialog()],
          ),
        );
      },
    );
  }
}
