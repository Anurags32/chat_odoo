# NOTIFICATION & QUICK REPLY IMPLEMENTATION — Virupaksh IT Solution (`nspl_odoo`)

**Date:** 2026-12-13  
**Infrastructure:** Firebase Cloud Messaging (`firebase_messaging: ^17.0.0`), `flutter_local_notifications: ^22.3.2`, Native Android Kotlin MethodChannel (`MainActivity.kt`), Native iOS Swift Delegate & Categories (`AppDelegate.swift`).

---

## 1. Architecture Overview

| Layer | File | Responsibility |
|---|---|---|
| Local Notification & Quick Reply Engine | `lib/core/services/notification_service.dart` | Channel setup, `MessagingStyle` history, conversation grouping, foreground active-chat suppression, cross-isolate deduplication, background Quick Reply HTTP delivery, 401 refresh, offline queue, Mark-as-Read sync, tap routing. |
| Push / FCM Receiver | `lib/features/call/data/services/push_notification_service.dart` | `firebase_messaging` 17 registration (`register()` / `onRegistered`), masked token logging, FCM token sync (`/api/save_fcm_token`), foreground & background message dispatch, duplicate suppression when FCM includes a `notification` block. |
| Android Native Bridge | `android/app/src/main/kotlin/com/example/nspl_odoo/MainActivity.kt` | MethodChannel `com.example.nspl_odoo/notifications`: `getNotificationCapabilities`, `cancelGroupSummaryIfEmpty`, `clearBadge`. |
| iOS Native Bridge | `ios/Runner/AppDelegate.swift` & `ios/Runner/Info.plist` | Sets `UNUserNotificationCenter.current().delegate = self`, registers `chat_messages` `UNNotificationCategory` with `UNTextInputNotificationAction` (`reply_action`) & `mark_read_action` at startup, exposes `com.example.nspl_odoo/notifications` MethodChannel. |

---

## 2. WhatsApp-Like Notification Features Implemented

1. **Sender Name, Preview & Grouping:**
   - Deterministic per-conversation notification ID (`100000 + channelId % 800000`) ensures multiple messages in the same chat update a single conversation thread rather than flooding the tray.
   - **Android:** Uses `MessagingStyleInformation` with persisted per-channel message history plus `groupKey: "com.example.nspl_odoo.CHAT_MESSAGES"` and summary notification (`999000`, auto-cancelled via native `cancelGroupSummaryIfEmpty` when no child notifications remain).
   - **iOS:** Uses `threadIdentifier: "channel_<id>"` for native Notification Center grouping by conversation.
2. **Duplicate & Active-Chat Suppression:**
   - Tracks `activeChannelId` when a direct or group chat screen is open; suppresses alerts for the open conversation.
   - Respects muted conversation keys stored in `StorageService`.
   - Uses cross-isolate `dedupKey` (`message_id` / fingerprint) so WebSocket + FCM never show duplicate notifications for the same message.
   - On Android, suppresses local display in `firebaseMessagingBackgroundHandler` when an incoming FCM packet already carries a top-level `notification` block (documented in `ODOO_BACKEND_REQUIREMENTS.md` to use data-only Android FCM payloads for full Quick Reply).
3. **Notification Tap Navigation (Safe Back Stack):**
   - Tapping a direct chat, group chat, or call notification routes directly to `/chat`, `/group-chat`, `/audio-call`, or `/video-call` via `AppRouter`.
   - Combined with `AppNavigation.safePop()`, pressing Back after opening a conversation from a notification navigates cleanly to `/home` without crashing (`GoError`) or unexpectedly exiting the app.

---

## 3. Notification Quick Reply Flow (Android & iOS)

### Background Execution Pipeline (`notificationTapBackground`)
1. Calls `WidgetsFlutterBinding.ensureInitialized()` and `StorageService.init()` inside the background `@pragma('vm:entry-point')` isolate.
2. Hydrates the saved Odoo server URL and database from `StorageService` (falling back to centralized `AppEnvironmentConfig.current.baseUrl`: `https://0197-117-204-118-204.ngrok-free.app`).
3. **Duplicate Submission Guard:** Rejects identical `(channelId, replyText)` submissions within a 10-second window (`DirectReplyResult.duplicateIgnored`).
4. **Secure Auth:** Reads `Bearer` token and `session_id` cookie from `FlutterSecureStorage` (Android Keystore / iOS Keychain).
5. **Send Reply:** Issues `POST /api/chat/send` (direct) or `POST /api/chat/group/send` (group) with `ngrok-skip-browser-warning: true`.
6. **Session Expiry Handling (`HTTP 401`):** Attempts silent token + Odoo session refresh and retries once; if credentials are expired/unavailable, returns `DirectReplyResult.sessionExpired` and updates notification prompting sign-in.
7. **Offline Resilience:** On socket/timeout failure, enqueues the reply in `StorageService.enqueuePendingReply()` (`DirectReplyResult.queuedOffline`) so `ConversationsNotifier` automatically flushes it when connectivity returns or the app resumes.
8. **Sync & Update:** Appends the sent reply to local message cache (`_syncSentReplyToLocalCache`) and updates the Android `MessagingStyle` notification thread.
9. **Mark as Read Action:** Calls Odoo 18 `POST /discuss/channel/mark_as_read` (with Odoo 17 fallback) and clears the conversation's notification tray entry.

### Honest Android vs iOS Native OS Differences
- **Android:** Supports full in-place `RemoteInput` inline reply, multi-message `MessagingStyle`, summary grouping, and headless background isolate execution for high-priority data-only FCM pushes even when terminated (subject to OEM battery optimizations).
- **iOS:** Supports inline text input via `UNTextInputNotificationAction` (`category: "chat_messages"`) and `thread-id` grouping when APNs remote notifications include `"aps": {"category": "chat_messages", "thread-id": "channel_<id>", "mutable-content": 1}`. iOS does not provide Android's `MessagingStyle` and restricts terminated-app background processing time (~30 seconds).

---

## 4. Verification Status

- **Automated Loopback HTTP & Logic Tests (`test/notification_and_security_test.dart`, `test/notification_routing_test.dart`):** **PASS** — verifies deterministic channel IDs, active-chat suppression, payload validation, HTTP `401` expiry handling, HTTP `200` delivery, and 10 s duplicate suppression against a real local `HttpServer`.
- **Android Kotlin & iOS Swift Native Compilation:** **PASS** (`flutter build apk --debug` and `flutter build ios --no-codesign` both succeeded cleanly).
- **Physical Device Real-World Push & Terminated Quick Reply Testing:** **BLOCKED** — requires physical Android & iOS test devices with signed APNs/FCM delivery from the live Odoo server. **Quick Reply is NOT claimed as physical-device verified until tested on real Android & iOS hardware.**
