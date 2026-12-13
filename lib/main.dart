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
import 'core/services/notification_service.dart';
import 'core/storage/storage_service.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/theme_provider.dart';
import 'features/call/data/services/callkit_service.dart';
import 'features/call/data/services/push_notification_service.dart';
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
      await StorageService.instance.clearAll();
      await OdooBusService.instance.disconnect();
      AppRouter.router.go(AppRouter.login);
    });

    WidgetsBinding.instance.addPostFrameCallback((_) async {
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
    if (state == AppLifecycleState.resumed) {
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

    return MaterialApp.router(
      title: 'Virupaksh IT Solution',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: themeMode,
      routerConfig: AppRouter.router,
      builder: (context, child) {
        return Stack(
          children: [if (child != null) child, const IncomingCallDialog()],
        );
      },
    );
  }
}
