# FCM Registration Token → Firebase Installation ID (FID) Migration Report

**Application:** Virupaksh IT Solution (`nspl_odoo` / `chat_odoo`)  
**Date:** 2026-12-20  
**Flutter / Dart:** Flutter `3.50.0-1.0.pre-76` • Dart `3.13.3`  
**Firebase Project:** `chatodoo-bb62c` (Sender ID: `529326497151`, single project)  
**Default Build Mode:** **Legacy Token Mode (`USE_FCM_FID=false`)** — pending Odoo backend FID confirmation.  
**Opt-In FID Mode:** `--dart-define=USE_FCM_FID=true` (keeps Dart, Android, and iOS flags in exact lockstep).

---

## 1. Previous Implementation Summary

- `firebase_core: ^5.0.0` and `firebase_messaging: ^17.0.0` were already installed, but registration had been reverted to deprecated `getToken()` / `onTokenRefresh` in `PushNotificationService` because the Odoo backend contract expects legacy FCM registration tokens on `POST /api/save_fcm_token` (`{"fcm_token": "..."}`) and HTTP v1 `"token"`.
- Direct `FirebaseMessaging.instance.getToken()` and `POST /api/save_fcm_token` calls were duplicated across `PushNotificationService`, `AuthApiService.login()`, `AuthApiService.saveFcmToken()`, and `CallSignalingService.registerDevice()`.
- Full raw FCM tokens were logged in `debugPrint` in `push_notification_service.dart` and `auth_api_service.dart`.
- `StorageService` persisted only `_fcmTokenKey = 'fcm_device_token'` with no separate FID storage, no explicit `identifier_type`, no `syncedUserId`, no `syncedAtMs`, and no `pending` sync tracking.
- Logout did not bump a sync generation counter or clear user-scoped sync metadata (risk of stale async responses or skipped sync after account switch).
- Neither `android/app/src/main/AndroidManifest.xml` nor `ios/Runner/Info.plist` defined the native FID installation-ID enablement flags.
- No automated tests covered FCM registration, rotation, retries, account switching, APNs bounded wait, or stale async response protection.

---

## 2. New Implementation Summary

- Added a single centralized, DI-friendly coordinator: `PushRegistrationManager` (`lib/features/call/data/services/push_registration_manager.dart`) supporting two strictly isolated modes controlled by `USE_FCM_FID`:
  - **`PushRegistrationMode.fid` (`USE_FCM_FID=true`):** subscribes once to `onRegistered` and `onUnregistered` **before** calling `register()`. **Never** calls `getToken()`, `onTokenRefresh`, or `deleteToken()` as fallback.
  - **`PushRegistrationMode.legacyToken` (`USE_FCM_FID=false`, default):** subscribes once to `onTokenRefresh` and uses `getToken()`. **Never** calls `register()` or `unregister()`.
- Implemented:
  - Idempotent listener attachment and `dispose()` cleanup (including `ref.onDispose` in `pushNotificationServiceProvider`).
  - Stream `onError` handling on all registration/unregistration streams.
  - Non-redundant permission check (`getAuthorizationStatus()` before `requestNotificationPermission()`).
  - Bounded iOS APNs token retry (`[250ms, 500ms, 1s, 2s, 4s]`, no infinite loops).
  - Explicit identifier separation in `StorageService` (`fcm_device_token` vs `fcm_installation_id` + `push_identifier_type`).
  - Timestamp-based duplicate reduction (24 h freshness window; never permanently skips unchanged FID; forced sync on login/account switch/rotation).
  - Single-flight request coalescing for concurrent identical uploads.
  - Bounded exponential backoff retry (`[2s, 5s, 15s, 30s]`) on network/5xx/non-success failures, halted immediately on `401`/`403` until session refresh or re-login.
  - Monotonic generation counter rejecting stale async HTTP responses after logout, session expiry, unregister, or rotation.
  - Automatic retry on app startup (persisted pending sync), `AppLifecycleState.resumed`, and `connectivity_plus` `offline → online` transitions.
  - Masked identifier logging (`maskPushIdentifier()`) — full FIDs and tokens are never printed.
  - Optional `PUSH_TOKEN_FIELD`, `PUSH_INCLUDE_IDENTIFIER_TYPE`, and `PUSH_UNREGISTER_ON_LOGOUT` compile-time switches for seamless backend cutover without modifying Dart code again.

---

## 3. Modified Files

| File | Summary of Change |
|---|---|
| `lib/core/config/app_environment.dart` | Added `PushRegistrationMode`, `fcmFidEnabled` (`USE_FCM_FID`), `pushRegistrationMode`, `pushTokenField`, `pushIncludeIdentifierType`, and `pushUnregisterOnLogout`. |
| `lib/core/storage/storage_service.dart` | Added separate `fcm_installation_id` and push sync metadata keys (`push_identifier_type`, `push_synced_identifier`, `push_synced_identifier_type`, `push_synced_user_id`, `push_synced_at_ms`, `push_sync_pending`); updated `clearAll()` to preserve device identifiers while clearing user-scoped sync metadata and marking pending. |
| `lib/features/call/data/services/push_notification_service.dart` | Delegated registration, APNs wait, rotation, storage, masking, and backend sync to `PushRegistrationManager`; added `retryPendingRegistrationSync()` and `dispose()` (wired to `ref.onDispose`); preserved all foreground/background/terminated, CallKit, active-chat suppression, mute, dedup, and tap-navigation behavior. |
| `lib/features/auth/data/services/auth_api_service.dart` | Removed duplicate direct `FirebaseMessaging.instance.getToken()` and raw token logging in `login()`; wired `onUserLoggedIn()`, `cancelPendingSyncAndClearUserState()`, and `finalizeLogoutUnregister()` in `logout()`; updated `saveFcmToken()` to use `buildPushRegistrationPayload()`. |
| `lib/features/call/data/services/call_signaling_service.dart` | Delegated `registerDevice()` token upload to `PushRegistrationManager.uploadIdentifierWithDio()` preserving exact default payload. |
| `lib/main.dart` | Added `PushRegistrationManager.shared.onSessionExpired()` on `SessionEvents.onSessionExpired`, pending sync retry on `AppLifecycleState.resumed` (when `hasSessionSync` is true), and `connectivityProvider` `offline → online` listener. |
| `android/app/build.gradle.kts` | Parsed `USE_FCM_FID` from Flutter Base64 `dart-defines` (or `-PfcmFidEnabled`) and injected `manifestPlaceholders["firebaseMessagingInstallationIdEnabled"]` (default `"false"`). |
| `android/app/src/main/AndroidManifest.xml` | Added `firebase_messaging_installation_id_enabled` `<meta-data>` bound to `${firebaseMessagingInstallationIdEnabled}` inside `<application>`. |
| `ios/Runner/Info.plist` | Added `<key>FirebaseMessagingInstallationIdEnabled</key><false/>` (not added to `GoogleService-Info.plist`). |
| `ios/Runner.xcodeproj/project.pbxproj` | Added `Sync FCM FID Flag` `PBXShellScriptBuildPhase` invoking `ios/scripts/sync_fcm_fid_flag.sh` (no signing, bundle ID, or capability modified). |

---

## 4. Newly Created Files

- `lib/features/call/data/services/push_registration_manager.dart`
- `ios/scripts/sync_fcm_fid_flag.sh`
- `test/fcm_fid_migration_test.dart`
- `docs/FCM_FID_BACKEND_MIGRATION.md`
- `docs/FCM_FID_MIGRATION_REPORT.md`
- `docs/FCM_FID_TESTING_CHECKLIST.md`

---

## 5. Dependency Version Changes

**None required.** Already-installed compatible versions were verified directly from pub cache and CocoaPods:
- `firebase_core`: `5.0.0` (Android Firebase BoM `35.0.0`, iOS Firebase SDK pinned to `12.19.0` via CocoaPods)
- `firebase_messaging`: `17.0.0` (`firebase_messaging_platform_interface: 4.11.0`, `firebase_messaging_web: 4.3.0`)
- `flutter_local_notifications`: `22.3.2`
- `connectivity_plus`: `7.3.2`, `dio`: `5.4.0`, `shared_preferences`: `2.2.2`, `flutter_secure_storage`: `11.2.0`
- Native API verification confirmed `register()`, `unregister()`, `onRegistered`, `onUnregistered`, `firebase_messaging_installation_id_enabled`, and `FirebaseMessagingInstallationIdEnabled` exist in both Android (`FlutterFirebaseMessagingPlugin.java` / `FlutterFirebaseMessagingService.java`) and iOS (`FLTFirebaseMessagingPlugin.m` / `FIRMessaging.m` `12.19.0`).
- *Advisory note:* `firebase_messaging 17.1.0` is available on pub.dev with Android/iOS delivery fixes (`#18831`, `#18830`, `#18937`, `#18942`, `#18867`); kept locked at `17.0.0` here to avoid unrelated lockfile churn and recommended as a separate patch follow-up.

---

## 6. Android Configuration Changes

- Added `manifestPlaceholders["firebaseMessagingInstallationIdEnabled"]` in `android/app/build.gradle.kts` driven by `--dart-define=USE_FCM_FID=true|false` (or `-PfcmFidEnabled=true|false`), defaulting to `false`.
- Added `<meta-data android:name="firebase_messaging_installation_id_enabled" android:value="${firebaseMessagingInstallationIdEnabled}" />` in `android/app/src/main/AndroidManifest.xml`.
- Preserved `POST_NOTIFICATIONS`, `default_notification_channel_id` (`chat_messages`), `default_notification_icon` (`@mipmap/ic_launcher`), `ActionBroadcastReceiver`, WebRTC/CallKit permissions, `MainActivity.kt`, and `proguard-rules.pro`.
- Verified merged manifest resolves `"false"` by default and `"true"` with base64 `USE_FCM_FID=true` passed in `-Pdart-defines`.

---

## 7. iOS Configuration Changes

- Added `<key>FirebaseMessagingInstallationIdEnabled</key><false/>` to `ios/Runner/Info.plist` (verified absent from `ios/Runner/GoogleService-Info.plist`).
- Added `ios/scripts/sync_fcm_fid_flag.sh` and wired it via `Sync FCM FID Flag` build phase in `ios/Runner.xcodeproj/project.pbxproj` to write the exact XML boolean (`true`/`false`) into the **built** `Runner.app/Info.plist` based on `DART_DEFINES` (`USE_FCM_FID`) or `FIREBASE_MESSAGING_INSTALLATION_ID_ENABLED`.
- Preserved `AppDelegate.swift`, `UNUserNotificationCenter.current().delegate = self`, `chat_messages` notification category (`reply_action`, `mark_read_action`), MethodChannel, `UIBackgroundModes` (`audio`, `voip`, `fetch`, `remote-notification`), default method swizzling (`FirebaseAppDelegateProxyEnabled` unset = enabled), and `IPHONEOS_DEPLOYMENT_TARGET = 15.0`.
- **Pre-existing gap noted:** `ios/Runner.xcodeproj` currently has no `.entitlements` file (`CODE_SIGN_ENTITLEMENTS` unset). Configure the **Push Notifications** capability (`aps-environment`) in Xcode before physical-device / TestFlight iOS push testing.

---

## 8. Dart Implementation & Local Storage Changes

- Introduced `PushRegistrationManager` + `MessagingRegistrationClient` + `PushRegistrationStore` interfaces for full isolation and testability.
- Separated `fcm_device_token` (legacy) and `fcm_installation_id` (FID) storage keys with explicit `push_identifier_type` (`'fcm_token'` | `'fid'`).
- Added `push_synced_identifier`, `push_synced_identifier_type`, `push_synced_user_id`, `push_synced_at_ms`, and `push_sync_pending`.
- Removed raw full-token logging everywhere in `push_notification_service.dart` and `auth_api_service.dart`.
- **Bug caught during testing and fixed:** `initializeAndRegister()` previously launched `retryPendingSync()` concurrently with `triggerRegistration()`, causing duplicate `getAPNSToken()` / `register()` calls when no identifier was cached yet. Fixed via `retryPendingSync(triggerRegistrationIfMissing: false)`.

---

## 9. API Integration Changes

- No breaking changes to existing API contracts or routes.
- Default builds (`USE_FCM_FID=false`) continue sending `{"fcm_token": "<token>"}` to `POST /api/save_fcm_token`.
- FID builds (`USE_FCM_FID=true`) send to `POST /api/save_fcm_token` using `buildPushRegistrationPayload()`, configurable via:
  - `--dart-define=PUSH_TOKEN_FIELD=fid` (default: `fcm_token`)
  - `--dart-define=PUSH_INCLUDE_IDENTIFIER_TYPE=true` (default: `false`)
  - `--dart-define=PUSH_UNREGISTER_ON_LOGOUT=true` (default: `false`)

---

## 10. Removed Deprecated APIs & Remaining Legacy References

- **Removed direct calls** from `auth_api_service.dart` and `push_notification_service.dart` (no longer scattered across services).
- **Retained isolated inside `FirebaseMessagingRegistrationClient`** (`// ignore: deprecated_member_use` scoped strictly to legacy-mode methods):
  - `getToken()`
  - `onTokenRefresh`
  - `deleteToken()`
- **Reason:** Odoo backend source code is not in this repository and `ODOO_BACKEND_REQUIREMENTS.md` documents HTTP v1 `"token"` / `{"fcm_token": ...}`. Per the migration safety policy, legacy mode stays active by default until the backend confirms FID support. Zero legacy calls execute when `USE_FCM_FID=true`.
- **Retained `getAPNSToken()`** because APNs token availability remains required on iOS.

---

## 11. Backend Dependency Status

**PENDING BACKEND SUPPORT.** See `docs/FCM_FID_BACKEND_MIGRATION.md` for full Odoo schema, API, Python `firebase-admin`, HTTP v1, and rollout specifications.

---

## 12. Automated Test & Build Results

| Check | Command | Result |
|---|---|---|
| Baseline Analyzer | `flutter analyze --no-pub` | **PASS** — No issues found (2.3s) |
| Baseline Tests | `flutter test --no-pub` | **PASS** — 85/85 passed |
| Format Check | `dart format --output=none --set-exit-if-changed ...` | **PASS** — 0 changed |
| Post-Migration Analyzer | `flutter analyze --no-pub` | **PASS** — No issues found (2.1s) |
| Post-Migration Tests | `flutter test --no-pub` | **PASS** — 103/103 passed (includes all 20 FID migration scenarios + mode isolation, Dio payload, and masking tests in `test/fcm_fid_migration_test.dart`) |
| Android Debug APK | `flutter build apk --debug --no-pub` | **PASS** — `build/app/outputs/flutter-apk/app-debug.apk` (54.3s) |
| Android Release APK | `flutter build apk --release --no-pub` | **PASS** — `build/app/outputs/flutter-apk/app-release.apk` (103.1 MB, 59.9s) |
| Android Manifest Placeholder | `:app:processDebugMainManifest` (default & base64 `USE_FCM_FID=true`) | **PASS** — `"false"` default, `"true"` with `USE_FCM_FID=true` |
| iOS Build (`--no-codesign`) | `flutter build ios --no-codesign --no-pub` | **PASS** — `build/ios/iphoneos/Runner.app` (43.7 MB, 55.9s) |
| iOS Built `Info.plist` & Sync Script | `plutil -p` / `plutil -lint` / `DART_DEFINES` round-trip | **PASS** — boolean `false` default, boolean `true` with `USE_FCM_FID=true`, absent from `GoogleService-Info.plist` |

*(Note: `flutter doctor -v` reported accepted Android toolchain warning for unaccepted Android licenses; builds succeeded. `open_filex` emits Flutter's informational warning about lacking iOS Swift Package Manager support.)*

---

## 13. Known Limitations & Pending Manual Verification

- Backend source code is unavailable; backend acceptance of FIDs and `UNREGISTERED` cleanup are **unverified**.
- Real FCM/APNs notification delivery, Quick Reply from terminated state, CallKit incoming calls, upgrade from legacy app, and account switching have **not** been tested on physical Android or iOS devices (see `docs/FCM_FID_TESTING_CHECKLIST.md`).
- `ios/Runner.xcodeproj` lacks an `.entitlements` file (`aps-environment`) for signed push delivery on physical iOS devices.
- Production release builds should configure real release signing (currently `android/app/build.gradle.kts` signs release builds with the debug signing config).

---

## 14. Production Rollout & Rollback Strategy

### Safe Rollout Sequence
1. **Phase 1:** Update Odoo backend + `firebase-admin` to accept and dispatch both legacy `fcm_token` and `fid`.
2. **Phase 2:** Test staging build with `--dart-define=USE_FCM_FID=true --dart-define=PUSH_INCLUDE_IDENTIFIER_TYPE=true`.
3. **Phase 3:** Physical Android & iOS QA (foreground, background, terminated, Quick Reply, CallKit, account switch).
4. **Phase 4:** In-place upgrade testing from existing production build (legacy → FID).
5. **Phase 5:** TestFlight and Google Play Internal Testing distribution.
6. **Phase 6:** Flip defaults to `true` and roll out in stages (5% → 25% → 50% → 100%).
7. **Phase 7:** Monitor delivery failures, `UNREGISTERED` (404) rates, `/api/save_fcm_token` error rates, and navigation telemetry.
8. **Phase 8:** Remove legacy `getToken()` / `onTokenRefresh` / `deleteToken()` paths only after legacy app usage is retired.

### Rollback & Recovery Strategy
- **Do NOT assume rolling back an app version reactivates previously invalidated legacy FCM tokens.** Once an app installation enables FID mode and registers with FCM, its prior legacy FCM registration tokens can return `UNREGISTERED` (HTTP `404`).
- If a FID-enabled release must be rolled back to a legacy release:
  1. Ensure the Odoo backend continues accepting **both** `fcm_token` and `fid` payloads during the entire rollback window.
  2. When a rolled-back legacy build starts up with `firebase_messaging_installation_id_enabled=false`, it requests a fresh legacy registration token via `getToken()` and calls `POST /api/save_fcm_token` on launch/login to replace dead mappings — devices recover as soon as the app launches online.
  3. Clean up invalidated rows automatically on `UNREGISTERED` (404) so push fanout stays healthy.
  4. Never restore stale cached tokens from backups over newly registered identifiers.
