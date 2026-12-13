# IMPLEMENTATION REPORT — Virupaksh IT Solution (`nspl_odoo`)

**Date:** 2026-12-13  
**Workspace:** `/Users/anuragtiwari/Working/nspl_team/chat_odoo`  
**Toolchain:** Flutter `3.50.0-1.0.pre-76` / Dart `3.13.3` / Xcode `27.2` / OpenJDK `21.0.11`  

---

## 1. Architecture Summary

The existing **Riverpod + `go_router` + Dio + `OdooBusService` + WebRTC** architecture was preserved and strengthened into clean layered modules:

- **Core Layer (`lib/core/`):**
  - `network/`: `ApiConstants` (custom `/api/*` + Odoo 18 Discuss JSON-RPC + WebRTC), `DioClient` (with test constructor & redacted debug-only logging), `AuthInterceptor` (single-flight 401/`SessionExpiredException` refresh + retry + `SessionEvents`), `ApiErrorHandler` (null-safe JSON-RPC/REST/HTML parser), `OdooBusService` (broadcast event streams + connectivity-driven reconnect + Odoo 18 presence), `WebSocketService`.
  - `storage/`: `StorageService` — secrets exclusively in `FlutterSecureStorage` (Android Keystore / iOS Keychain) with one-time migration from legacy plaintext keys; preferences, conversation state (pin/mute/archive/unread/summaries), offline Quick Reply queue, notification deduplication keys, and `MessagingStyle` history in `SharedPreferences`.
  - `services/`: `NotificationService` (Android `MessagingStyle` + `RemoteInput` + conversation grouping + iOS `UNTextInputNotificationAction` + background Quick Reply + real Odoo Mark-as-Read + native MethodChannel `com.example.nspl_odoo/notifications`).
  - `utils/`: `DateTimeUtils` (Odoo UTC→local conversion, calendar-day `isYesterday`), `HtmlUtils` (HTML-to-text newline preservation + entity decoding + escaping).
  - `theme/`: `theme_provider.dart` (persisted System/Light/Dark `ThemeMode`), `app_theme.dart`.
  - `widgets/`: `Base64Avatar` (120-entry static LRU `MemoryImage` cache).
- **Feature Layers (`lib/features/`):**
  - `auth/`: Dual-session login, silent refresh, fail-safe offline logout, responsive `LoginScreen`.
  - `chat/`: `OdooDiscussService` (standard Odoo 18 JSON-RPC), `ChatApiService`, `AttachmentService`, `VoiceService` (+ `AudioPlaybackCoordinator`), `ConversationsNotifier` (central real-time chat list + offline reply queue flusher), `ChatApiNotifier`, `ChatsTab`, `RealChatScreen`, `SharedMediaScreen`, `ForwardMessageSheet`, `InAppVideoPlayerScreen`, upgraded `MessageBubble`, `ChatInput`, `EmojiPickerWidget`, and all media viewers.
  - `groups/`: `GroupApiService`, real-time Bus-backed `GroupChatNotifier`, `GroupChatScreen`, `ViewMembersScreen` (full member roster, Add Members, Shared Media, Mute, Leave Group), `CreateGroupDialog`.
  - `users/`, `profile/`, `home/`, `onboarding/`, `call/`: Adaptive `NavigationRail` on tablet/desktop (`>= 720px`), live unread badge, contact detail sheets, real Odoo Bus presence sync, responsive onboarding, and preserved WebRTC calling.

---

## 2. Newly Implemented & Upgraded Features

### A. WhatsApp-Like Chat List (`lib/features/chat/presentation/pages/chats_tab.dart` & `conversations_provider.dart`)
- Live real-time synchronization via `OdooBusService` without manual refresh.
- Last message preview, normalized local timestamps, per-conversation unread counts, live online/away/offline dots, and live `"typing..."` indicators on conversation tiles.
- **Pin**, **Mute/Unmute** (synced to Odoo `/discuss/channel/mute`), **Archive/Unarchive**, and **Mark as Read** via long-press action sheet.
- Collapsible **Archived** section banner and scrollable filter chips (`All`, `Unread`, `Direct`, `Groups`).
- Pinned-first, then latest-activity sorting; real-time search; Pull-to-refresh; Error+Retry, Loading, and Empty states; lazy `ListView.builder`.

### B. Real-Time Messaging & Odoo 18 Discuss Sync (`chat_api_provider.dart`, `group_api_provider.dart`, `odoo_discuss_service.dart`, `odoo_bus_service.dart`)
- Broadcast streams on `OdooBusService` eliminate single-callback overwrites and cross-channel message leaks.
- Optimistic message sending with WebSocket echo deduplication, `'sending' -> 'sent' -> 'delivered' -> 'read'` ticks (via `fetched`/`seen` bus receipts), and tap-to-retry on failed sends.
- Real-time bidirectional typing indicators (`POST /discuss/channel/notify_typing`, debounced 2.5 s) including multi-typer support in groups.
- **Reply** to specific messages (swipe-right gesture or long-press menu; sends `parent_id`).
- **Forward** messages to any direct chat or group via `ForwardMessageSheet`.
- **Edit** and **Delete** messages backed by Odoo `POST /mail/message/update_content` honoring Odoo permissions with automatic rollback on `AccessError`.
- **Pin** (`POST /discuss/channel/set_message_pin`) with pinned banner in chat header and **Star** (`mail.message.toggle_message_starred`).
- **Message Reactions**: add/toggle/remove via `POST /mail/message/reaction`, real-time Bus sync, counts, and interactive **Reactors** bottom sheet showing who reacted.
- **Pagination**: infinite scroll loading older history via `POST /discuss/channel/messages` (`before: oldestId`).
- **Unread Message Separator** and **In-Conversation Search** + **Shared Media & Documents** screen (Images/Videos, Docs, Audio, Starred tabs).
- Automatic reconnect on network restoration (`connectivity_plus`) and app resume (`WidgetsBindingObserver`), flushing offline queued replies automatically.

### C. Notification System & Native Quick Reply (Android & iOS)
- **Android (`NotificationService`, `PushNotificationService`, `MainActivity.kt`):**
  - High-priority channel (`chat_messages_v2`) with `MessagingStyle` conversation history persisted per channel, deterministic per-channel notification IDs, and `groupKey` (`com.example.nspl_odoo.CHAT_MESSAGES`) + summary notification (`999000`) cleaned up via native `MethodChannel` (`cancelGroupSummaryIfEmpty`).
  - Direct Quick Reply using `AndroidNotificationAction` with `RemoteInput` (`reply_action`) plus `Mark as read` (`mark_read_action`) invoking real Odoo `/discuss/channel/mark_as_read`.
  - Background isolate (`@pragma('vm:entry-point') notificationTapBackground`) initializes `WidgetsFlutterBinding`, hydrates `StorageService` + saved server URL from `FlutterSecureStorage`, sends via `/api/chat/send` or `/api/chat/group/send` with `ngrok-skip-browser-warning`, deduplicates repeat taps (10 s window), handles HTTP 401 with silent session refresh + retry, queues failed offline replies (`enqueuePendingReply`) for automatic send on reconnect, updates local message cache, and refreshes the notification thread.
  - Prevents duplicate notifications when FCM sends a `notification` payload and suppresses alerts for the currently open chat or muted channels.
- **iOS (`AppDelegate.swift`, `Info.plist`, `NotificationService`):**
  - Sets `UNUserNotificationCenter.current().delegate = self` and registers native `UNNotificationCategory("chat_messages")` at app launch with `UNTextInputNotificationAction("reply_action")` and non-destructive `UNNotificationAction("mark_read_action")`.
  - Groups notifications by conversation via `threadIdentifier: 'channel_<id>'`.
  - Exposes `com.example.nspl_odoo/notifications` MethodChannel (`getNotificationCapabilities`, `clearBadge`, `cancelGroupSummaryIfEmpty`).
  - **Honest Native OS Distinction:** Android supports full in-place `MessagingStyle` multi-message expansion and background headless execution for data-only FCM pushes even when terminated; iOS displays `UNTextInputNotificationAction` inline reply when APNs payloads include `"category": "chat_messages"` and `"thread-id"`, uses native iOS notification grouping instead of Android `MessagingStyle`, and enforces iOS background execution time limits (~30 s) when the app is terminated.

### D. Media, Video, Documents & Voice Messages
- **Images:** Gallery/camera capture, pre-send preview, authenticated `/web/content/<id>` fetch with 60-item LRU cache, fullscreen pinch-to-zoom viewer, download with progress, and native share (`share_plus`).
- **Videos:** Gallery video pick & camera video capture in `ChatInput`, video bubble preview, new `InAppVideoPlayerScreen` with `video_player` playback, scrubbing, mute, fullscreen landscape toggle, download progress, native share, and external fallback.
- **Documents:** Supports PDF, DOC, DOCX, XLS, XLSX, PPT, PPTX, TXT, CSV, ZIP; displays filename, extension, size; sanitized `<id>_<safeName>` cache; HTML-redirect corruption guard; atomic `.part` download; progress + cancellation (`CancelToken`); open (`open_filex`) and share (`share_plus`); 25 MB upload limit.
- **Voice Messages:** Microphone permission flow distinguishing `permanentlyDenied` (with Open Settings action), lifecycle-safe interrupted recording cleanup, pre-send inline preview bar (play/pause/discard/send), `AudioPlaybackCoordinator` singleton stopping concurrent players, pause/resume position preservation, and interactive waveform scrubbing.

### E. UI/UX, Responsiveness & Polish
- Upgraded screens: `HomeShellScreen` (adaptive `NavigationRail` >= 720 px + unread badge), `ChatsTab`, `RealChatScreen`, `GroupChatScreen`, `ViewMembersScreen`, `CreateGroupDialog`, `ContactsTab`, `ProfileScreen`, `OnboardingScreen`, `LoginScreen`, `MessageBubble`, `ChatInput`, `EmojiPickerWidget`, plus new `SharedMediaScreen` and `ForwardMessageSheet`.
- Removed 12 orphaned dummy/legacy files and unused `web_socket_channel` package.

---

## 3. Security Improvements

1. Removed plaintext `session_token` and `session_cookie` writes from `SharedPreferences`; migrated legacy plaintext keys into `FlutterSecureStorage` (Android Keystore / iOS Keychain) and deleted them.
2. Stripped hardcoded default credentials (`buddy@example.com`, `admin`, `defaultChannelId = 4`) from `lib/config.dart` (`String.fromEnvironment` empty defaults).
3. Guarded `PrettyDioLogger` behind `kDebugMode` with `requestHeader: false`, `requestBody: false`, and `responseBody: false`; masked FCM token logs; removed `session_id` log & UI prefix exposure (`rtc_connection_screen.dart`).
4. Added centralized single-flight 401 / `SessionExpiredException` refresh and forced session clear/redirect on auth failure.
5. Sanitized attachment cache filenames against path traversal/collisions and rejected HTML login redirects disguised as downloaded files.
6. Enforced real Odoo permissions on message edit/delete/pin/star/add-members (no local bypass).

---

## 4. Performance Improvements

1. **Memoized Base64 Image Decoding:** Static 120-entry LRU cache in `Base64Avatar` and 60-entry LRU cache in `AttachmentService` eliminate per-frame `base64Decode()` jank.
2. **Lazy Chat List Rendering:** Replaced eager `ListView(children: [...])` in `ChatsTab` with `ListView.builder`.
3. **Incremental Message History:** Added pagination (`POST /discuss/channel/messages`) and stopped reloading entire group history on every sent message.
4. **25 MB Upload Guard & Atomic Downloads:** Prevents out-of-memory crashes from unbounded base64 encoding and prevents half-written cached files.
5. **Single Shared Bus Connection:** One persistent WebSocket serves Direct Chat, Group Chat, Chat List, Presence, and WebRTC via broadcast streams.

---

## 5. Configuration & Pre-Deployment Requirements

1. **Firebase Config Files:** Verify `android/app/google-services.json` and `ios/Runner/GoogleService-Info.plist` match your production Firebase project.
2. **iOS Signing & Capabilities:** Configure Team/Provisioning Profile in Xcode (`ios/Runner.xcworkspace`), enable **Push Notifications** and **Background Modes → Remote notifications**, and upload APNs Auth Key (`.p8`) to Firebase Cloud Messaging.
3. **Android Release Signing:** Configure `android/key.properties` / release signing config in `android/app/build.gradle.kts` before Play Store release (debug APK verified).
4. **Build-Time Server Defaults (Optional):** Pass `--dart-define=ODOO_BASE_URL=https://your-odoo.example.com --dart-define=ODOO_DB=your_db` at build time (users can also configure URL/DB dynamically on the Login screen).
5. **Odoo Server Configuration:** Apply the backend settings documented in `ODOO_BACKEND_REQUIREMENTS.md` (especially data-only FCM Android payloads and APNs `category: "chat_messages"` for iOS Quick Reply).
