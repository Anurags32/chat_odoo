# PROJECT AUDIT REPORT — Virupaksh IT Solution (`nspl_odoo`)

**Audit Date:** 2026-12-13  
**Workspace:** `/Users/anuragtiwari/Working/nspl_team/chat_odoo`  
**Flutter / Dart Toolchain:** Flutter `3.50.0-1.0.pre-76` / Dart `3.13.3` / Xcode `27.2` / OpenJDK `21.0.11`  
**Odoo Backend Target:** Odoo 18.0 (`wsVersion = 18.0-7`, Discuss + custom `/api/*` & `/webrtc/*` controllers)  
**Baseline Static Analysis:** `flutter analyze` **FAILED** (exit code 1 — 2 deprecated API usages in `push_notification_service.dart`)  
**Baseline Automated Tests:** `flutter test` **PASSED** (11 unit tests across 4 files)  
**Live Server Reachability:** Configured default URL (`https://sanitizer-marsupial-delegator.ngrok-free.dev`) returned `ERR_NGROK_3200` (offline) during audit.

---

## 1. Architecture & Codebase Overview

- **State Management:** Riverpod (`flutter_riverpod: ^2.6.1`, `StateNotifierProvider`, `Provider`, `FutureProvider`, `ChangeNotifierProvider`).
- **Routing:** `go_router: ^14.6.2` (`lib/core/router/app_router.dart`) with shell-style bottom navigation (`HomeShellScreen`: Chats, Calls, Contacts, Profile) and push routes for `/chat`, `/group-chat`, `/audio-call`, `/video-call`, `/group-call`, `/call-history`, `/rtc-connect`, `/rtc-logs`.
- **Networking:**
  - `DioClient` singleton (`lib/core/network/dio_client.dart`) with `AuthInterceptor` injecting both `Authorization: Bearer <token>` and `Cookie: session_id=<sid>`.
  - `OdooBusService` (`lib/core/network/odoo_bus_service.dart`): single shared `dart:io` `WebSocket` connection to `wss://<host>/websocket?version=18.0-7` with 50s `0x00` keepalive.
  - `WebSocketService` (`lib/core/network/websocket_service.dart`): thin facade over `OdooBusService`.
  - `OdooApi` (`lib/features/call/data/services/odoo_api.dart`): dedicated JSON-RPC client for Odoo 18 `/mail/rtc/*` calls.
- **Storage:** `StorageService` (`lib/core/storage/storage_service.dart`) combining `FlutterSecureStorage` and `SharedPreferences`.
- **Notifications:** `firebase_messaging: ^17.0.0`, `flutter_local_notifications: ^22.3.2`, `flutter_callkit_incoming: ^3.1.6`.
- **Media:** `image_picker`, `file_picker`, `audioplayers`, `record`, `open_filex`, `path_provider`.

---

## 2. Feature Matrix (Pre-Remediation Baseline)

### Existing Working Features
- Splash → Onboarding → Login → Home shell navigation flow.
- Dual Odoo login: custom `POST /api/login` (Bearer token) + standard `POST /web/session/authenticate` (`session_id` cookie).
- Dynamic Server URL & Database configuration on Login screen.
- Fetching contacts (`GET /api/chat/users`) with offline cache fallback.
- Direct 1-to-1 channel open (`POST /api/chat/channel`) and text/base64 attachment sending (`POST /api/chat/send`).
- Group list (`GET /api/chat/groups`), group creation (`POST /api/chat/group/create`), group messages (`POST /api/chat/group/messages`), group send (`POST /api/chat/group/send`).
- WebRTC 1-to-1 & Group call integration with CallKit / Odoo 18 `/mail/rtc/*` and diagnostic logs.
- Connectivity banner (`connectivity_plus`).

### Partially Working Features
- **Real-time Messaging:** Works only for a single `RealChatScreen` instance; breaks when multiple listeners exist (`onRawMessages` single callback overwrite), leaks messages across channels, and is completely absent in `GroupChatScreen` and `ChatsTab`.
- **Notifications & Quick Reply:** Basic `flutter_local_notifications` RemoteInput exists, but fails in background/terminated isolates due to missing `WidgetsFlutterBinding.ensureInitialized()`, wrong storage lookup (`odoo_server_url` only in secure storage, not SharedPreferences), hardcoded ngrok fallback URL, missing duplicate suppression, missing conversation grouping/history, missing 401/offline handling, and missing iOS `UNUserNotificationCenterDelegate` + category registration in `AppDelegate.swift`.
- **Media Sharing:** Image gallery/camera pick & document pick work for base64 only; images/voice notes from Odoo `/web/content/<id>` fail auth; video has no picker entry in `ChatInput` and no in-app video player; voice notes have no preview-before-send, restart from `00:00` on pause/resume, and allow overlapping multi-bubble playback; no native share or download progress.
- **Chat List (`ChatsTab`):** Lists users & groups statically without sorting by latest activity, without direct-chat last message preview or unread counts, without real-time updates, and without pin/mute/archive controls.
- **Group Info (`ViewMembersScreen`):** Displays only member count and channel ID — does not list `group.members`, does not expose `leaveGroup`, and breaks in dark mode.

### Missing Features (Required for Production WhatsApp-Like UX)
- Real Odoo-backed reactions (`POST /mail/message/reaction` add/remove + who reacted).
- Real typing emission (`POST /discuss/channel/notify_typing`) & per-channel typing indicators.
- Real read/delivered receipts (`POST /discuss/channel/mark_as_read`, bus `seen`/`fetched`) and unread message separator.
- Real message forwarding, editing (where supported), pinning, starring, and Odoo-backed deletion (`POST /mail/message/update_content`).
- Chat list pin, mute/unmute, archive/unarchive, sort by latest activity, live updates, error state.
- Message history pagination (`POST /discuss/channel/messages` with `before`).
- Shared Media & Documents viewer per conversation.
- Contact Details sheet and full Group Member Management.
- In-app Video Player with fullscreen, download progress, and Share action.
- Voice note preview-before-send, seekable waveform, and single-active-player audio coordinator.
- Theme switcher (System / Light / Dark) and real presence update via Odoo Bus.

---

## 3. Critical Bugs Identified

| ID | Severity | Location | Description |
|---|---|---|---|
| **BUG-01** | Critical | `auth_api_service.dart:218`, `odoo_api.dart:155` | `authenticateOdooSession` calls `saveUserData(..., expiryTime: '')`, overwriting valid token `expiryTime` with empty string and breaking `StorageService.isLoggedIn()` expiry enforcement. |
| **BUG-02** | Critical | `websocket_service.dart:43`, `odoo_bus_service.dart:69` | `OdooBusService.onRawMessages` is a single mutable callback overwritten by each `WebSocketService` instance and never cleared on dispose. |
| **BUG-03** | Critical | `websocket_provider.dart:114-166` | Incoming bus messages are appended to `chatApiProvider` without verifying `channelId == activeChannelId`, leaking messages from other conversations into the open chat. |
| **BUG-04** | Critical | `real_chat_screen.dart:195`, `chat_api_provider.dart:134` | Redundant merge of `chatState.messages` + `wsState.liveMessages` causes deleted messages to reappear; `sendMessage` does not deduplicate against WebSocket echo and marks sent messages immediately as `'read'`. |
| **BUG-05** | Critical | `notification_service.dart:10,326-367` | Background Quick Reply lacks `WidgetsFlutterBinding.ensureInitialized()`, reads `odoo_server_url` from `SharedPreferences` (where it is never saved) falling back to hardcoded ngrok URL, omits `ngrok-skip-browser-warning`, ignores 401/offline failures, and does not deduplicate or update conversation history. |
| **BUG-06** | Critical | `push_notification_service.dart:103-128,177,185` | Uses deprecated `firebase_messaging` 17 APIs (`getToken`, `onTokenRefresh`) causing `flutter analyze` failure; shows duplicate notifications on Android when FCM includes `notification` payload; notifies even when the target chat is currently open; uses non-grouped notification IDs. |
| **BUG-07** | Critical | `ios/Runner/AppDelegate.swift`, `ios/Runner/Info.plist` | Missing `UNUserNotificationCenter.current().delegate = self` and native `chat_messages` `UNNotificationCategory` registration (breaking iOS foreground alerts & Quick Reply); missing `NSPhotoLibraryUsageDescription` / `NSPhotoLibraryAddUsageDescription` (iOS gallery/save crash). |
| **BUG-08** | High | `chat_api_provider.dart:189-216` | `addReaction` and `deleteMessage` are local-only (never call Odoo), and `addReaction` only increments counts without allowing toggle/remove. |
| **BUG-09** | High | `group_chat_screen.dart`, `group_api_provider.dart` | Zero WebSocket real-time support in group chats; reply banner state is silently discarded on send; `sendMessage` reloads entire group history on every message; no reactions/delete/forward/leave UI. |
| **BUG-10** | High | `message_bubble.dart:101-110,382` | Forward button is a dummy placeholder (`SnackBar('Forward selected')`); reactions badge uses `Positioned(bottom: -10)` without vertical reservation, overlapping adjacent messages. |
| **BUG-11** | High | `auth_api_service.dart`, `chat_api_service.dart`, `group_api_service.dart` | `e.response?.data['message']` throws `TypeError`/`NoSuchMethodError` when server returns HTML error pages (e.g., Nginx 502 / ngrok 3200) or null bodies. |
| **BUG-12** | High | `attachment_service.dart:150-185`, `image_bubble_widget.dart`, `voice_note_bubble_widget.dart` | Attachment cache path `${tempDir.path}/${attachment.filename}` causes filename collisions & path traversal risk; no validation against HTML login-page corruption; Odoo attachment URLs (`/web/content/<id>`) lack auth cookies/headers in image & audio widgets. |
| **BUG-13** | High | `voice_note_bubble_widget.dart:66-86` | Resuming a paused voice note calls `play(BytesSource(...))` restarting from `00:00`; multiple voice bubbles play simultaneously; attachments without inline base64 fail silently. |
| **BUG-14** | High | `emoji_picker_widget.dart:177`, `chat_input.dart:110` | Emoji search matches raw Unicode characters instead of keywords (always returns empty for text queries); backspace uses `selection.start - 1`, corrupting multi-code-unit UTF-16 emojis/ZWJ sequences. |
| **BUG-15** | Medium | `chats_tab.dart:60` | `_formatTileTime` checks `date.day == now.day - 1`, failing on the 1st of every month. |
| **BUG-16** | Medium | `auth_api_provider.dart:76-89` | `AuthNotifier.logout()` keeps `isAuthenticated = true` if remote logout fails offline, despite `StorageService.clearAll()` already wiping credentials. |
| **BUG-17** | Medium | `channel_model.dart:88`, `group_model.dart:56` | `cleanBody`/`plainBody` strips HTML tags without decoding entities (`&amp;`, `&lt;`, `&nbsp;`, `<br>`) and timestamps are parsed without UTC→Local normalization. |
| **BUG-18** | Medium | `profile_screen.dart:216-256`, `create_group_dialog.dart`, `view_members_screen.dart` | Status dropdown in Profile is local-only; `CreateGroupDialog` collects description & avatar then discards them and hardcodes light theme colors; `ViewMembersScreen` hardcodes light colors and hides member list. |
| **BUG-19** | Medium | `onboarding_screen.dart:130` | Fixed `height * 0.38` inside non-scrollable `Column` overflows in landscape or on compact screens / large font scales. |
| **BUG-20** | Medium | `lib/features/chat/data/providers/chat_provider.dart`, `lib/features/users/data/providers/users_provider.dart`, legacy screens | Unused dummy providers & dead legacy screens (`chat_screen.dart`, `api_users_screen.dart`, `groups_list_screen.dart`, `users_list_screen.dart`, `group_message_bubble.dart`) left in codebase; unused `web_socket_channel` dependency in `pubspec.yaml`. |

---

## 4. Security Audit Findings

1. **Sensitive Log Leakage (`dio_client.dart`, `auth_api_service.dart`, `push_notification_service.dart`):** `PrettyDioLogger` logs `Authorization`, `Cookie`, passwords, and message payloads even in release builds; `session_id` and FCM token are printed directly.
2. **Plaintext Token Storage (`storage_service.dart`):** `session_token` and `session_cookie` are mirrored into unencrypted `SharedPreferences`.
3. **Hardcoded Credentials (`lib/config.dart`):** `defaultLogin = 'buddy@example.com'`, `defaultPassword = 'admin'`, `defaultChannelId = 4` committed in source control.
4. **Missing 401/Session Expiry Interception (`auth_interceptor.dart`):** Expired sessions fail silently per request instead of refreshing or redirecting cleanly to login.
5. **Attachment Filename Sanitization (`attachment_service.dart`):** Unsanitized server filenames written directly into temp directory paths.

---

## 5. Performance Audit Findings

1. **Per-Build Base64 Decoding (`base64_avatar.dart`, `image_bubble_widget.dart`, `full_screen_image_viewer.dart`):** `base64Decode()` + `MemoryImage(...)` run inside `build()` on every frame/rebuild, causing UI jank and memory churn.
2. **Eager List Construction (`chats_tab.dart`):** Uses `ListView(children: [...])` instead of lazy `ListView.builder`.
3. **Full History Reload on Group Send (`group_api_provider.dart`):** Re-fetches all group messages after every single outgoing message.
4. **Unbounded Base64 Upload Risk (`attachment_service.dart`):** Videos and large documents read completely into memory and base64-encoded with zero file-size guard.
5. **No Message Pagination:** All channel history loaded in a single call with no incremental older-message loading.

---

## 6. Remediation Plan

1. **Core Infrastructure, Auth & Security:** Fix session expiry persistence, remove plaintext token storage, strip hardcoded credentials, redact/guard logs, add `ApiErrorHandler`, 401 session expiration handling, clean unused dummy code/deps (`web_socket_channel`), add `video_player` & `share_plus`.
2. **Odoo 18 Integration & Real-Time Bus:** Upgrade `OdooBusService` (broadcast event streams, connectivity-driven auto-reconnect, Odoo 18 `update_presence`, full Store/Discuss event parsing), add `OdooDiscussService` for standard Odoo 18 Discuss routes (reactions, typing, mark_as_read, pagination, edit/delete, pin, star, mute, add_members), and build a central `ConversationsCoordinator` so Chat List, Direct Chat, and Group Chat stay 100% in sync without duplicates or cross-channel leaks.
3. **WhatsApp-Like Notifications & Native Quick Reply:** Upgrade `NotificationService`, `PushNotificationService` (fixing `firebase_messaging` 17 deprecations), `MainActivity.kt`, and `AppDelegate.swift` + `Info.plist` for grouped `MessagingStyle` notifications, active-chat suppression, deduplication, background Quick Reply with secure auth + 401 refresh + offline queue, and real Mark-as-Read sync.
4. **Media, Video, Documents & Voice:** Memoized base64/authenticated image provider, in-app `VideoPlayerScreen`, video picker/recorder, download progress + corruption guard + sanitized cache + `share_plus` sharing, voice preview-before-send + `AudioPlaybackManager` singleton with pause/resume/seek.
5. **WhatsApp-Grade UI/UX, Responsiveness & Polish:** Upgraded `ChatsTab`, `RealChatScreen`, `GroupChatScreen`, `MessageBubble`, `ChatInput`, `EmojiPickerWidget`, `ViewMembersScreen`, `CreateGroupDialog`, `ContactsTab`, `ProfileScreen`, `OnboardingScreen`, `LoginScreen`, plus new `SharedMediaScreen` and `ForwardMessageSheet`.
6. **Testing & Verification:** Expand unit, mocked API, notifier, notification, and responsive widget test suites; run `flutter pub get`, `flutter analyze`, `flutter test`, Android debug APK build, and iOS no-codesign build; deliver all 6 final documentation reports.
