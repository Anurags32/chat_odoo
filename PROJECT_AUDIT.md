# PROJECT AUDIT REPORT — Virupaksh IT Solution (`nspl_odoo`)

**Audit Date:** 2026-12-13  
**Workspace:** `/Users/anuragtiwari/Working/nspl_team/chat_odoo`  
**Toolchain:** Flutter `3.50.0-1.0.pre-76` / Dart `3.13.3` / Xcode `27.2` / OpenJDK `21.0.11`  
**Verified Live Backend:** `https://0197-117-204-118-204.ngrok-free.app` — **Odoo 18.0** (`server_version_info: [18, 0, 0, "final", 0, ""]`, Database: **`discuss_app`**)  
**Verified Live Reaction Route:** `POST /api/chat/message/reaction` confirmed active (`HTTP/2 401`, JSON `{"status": "error", "message": "Authorization token missing or invalid."}` on unauthenticated probe, confirming REST JSON + `Authorization: Bearer <token>` auth).

---

## 1. Architecture & Codebase Inventory

- **State Management:** Riverpod (`flutter_riverpod: ^2.6.1`, `StateNotifierProvider`, `Provider`, `FutureProvider`).
- **Routing:** `go_router: ^14.6.2` (`lib/core/router/app_router.dart`) with shell navigation (`HomeShellScreen`: Chats, Calls, Contacts, Profile) and push/deep routes for `/chat`, `/group-chat`, `/audio-call`, `/video-call`, `/group-call`, `/call-history`, `/rtc-connect`, `/rtc-logs`.
- **Networking:**
  - `DioClient` singleton (`lib/core/network/dio_client.dart`) with `AuthInterceptor` attaching `Authorization: Bearer <token>`, `Cookie: session_id=<sid>`, and `ngrok-skip-browser-warning: true`.
  - `OdooBusService` (`lib/core/network/odoo_bus_service.dart`): single shared `dart:io` WebSocket connection to `wss://<host>/websocket?version=18.0-7`.
  - `OdooApi` (`lib/features/call/data/services/odoo_api.dart`): JSON-RPC WebRTC signaling client.
- **Storage:** `StorageService` (`lib/core/storage/storage_service.dart`) combining `FlutterSecureStorage` and `SharedPreferences`.
- **Notifications:** `firebase_messaging: ^17.0.0`, `flutter_local_notifications: ^22.3.2`, `flutter_callkit_incoming: ^3.1.6`.
- **Media:** `image_picker`, `file_picker`, `video_player`, `audioplayers`, `record`, `open_filex`, `share_plus`, `path_provider`.

---

## 2. Complete Gap & Bug Audit (Pre-Remediation Findings)

### A. Initial Baseline Bugs (`BUG-01` – `BUG-22`)
- **`BUG-01` (Critical):** `authenticateOdooSession()` wiped token `expiryTime` with `''`, breaking session expiration enforcement.
- **`BUG-02` (Critical):** Single mutable `OdooBusService.onRawMessages` callback overwritten across listeners and never cleaned up.
- **`BUG-03` (Critical):** Incoming WebSocket messages appended without checking `channelId == activeChannelId` (cross-channel leaks).
- **`BUG-04` (Critical):** Duplicate `wsState.liveMessages` merge resurrected deleted messages; sent messages immediately marked `'read'` without WS deduplication.
- **`BUG-05` (Critical):** Background Quick Reply lacked `WidgetsFlutterBinding.ensureInitialized()`, read `odoo_server_url` from wrong store, lacked duplicate guard / 401 refresh / offline queue.
- **`BUG-06` (Critical):** Deprecated `firebase_messaging` 17 `getToken`/`onTokenRefresh` caused `flutter analyze` failure; duplicate Android notifications on FCM `notification` payloads; no active-chat suppression.
- **`BUG-07` (Critical):** Missing iOS `UNUserNotificationCenterDelegate`, native `chat_messages` category registration, and Photo Library `Info.plist` usage descriptions.
- **`BUG-08` (High):** Local-only reactions & deletions never synced with backend.
- **`BUG-09` (High):** Group chats lacked WebSocket real-time support, discarded replies, and reloaded full history on send.
- **`BUG-10` (High):** Dummy placeholder Forward button (`SnackBar('Forward selected')`); floating reaction pill overlapped adjacent messages.
- **`BUG-11` (High):** Unchecked `e.response?.data['message']` crashed on HTML error pages (Nginx 502 / ngrok errors).
- **`BUG-12` (High):** Unsanitized temp attachment filenames risked collisions/path traversal; no HTML login-redirect corruption check.
- **`BUG-13` (High):** Voice notes restarted from `00:00` on resume and overlapped across multiple bubbles.
- **`BUG-14` (High):** Emoji search matched raw glyphs instead of keywords; backspace corrupted UTF-16 surrogate pairs.
- **`BUG-15` (Medium):** Yesterday calculation failed on the 1st of every month (`now.day - 1`).
- **`BUG-16` (Medium):** Offline logout left `isAuthenticated = true`.
- **`BUG-17` (Medium):** HTML stripping lost newlines/entities; Odoo UTC dates parsed as local time.
- **`BUG-18` (Medium):** Fake profile status dropdown, hardcoded light colors in group screens, hidden group member list.
- **`BUG-19` (Medium):** `OnboardingScreen` overflowed in landscape / small screens.
- **`BUG-20` (Medium):** 12 orphaned mock/legacy files and unused `web_socket_channel` package.
- **`BUG-21` (Medium):** `LoginScreen` overflowed right by 276 px on `360x640` at `1.25x` text scale.
- **`BUG-22` (Medium):** `RtcConnectionScreen` displayed raw `session_id` prefix (`substring(0, 8)`) and lacked `mounted` guards.

### B. Second-Pass Backend, Media, Reaction & Navigation Audit Findings (`BUG-23` – `BUG-28`)
- **`BUG-23` (Critical — Backend Config):** Default base URL pointed to stale offline ngrok domain (`sanitizer-marsupial-delegator.ngrok-free.dev`, DB `test18`) instead of the active Odoo 18 backend (`https://0197-117-204-118-204.ngrok-free.app`, DB `discuss_app`) and lacked centralized `development`/`staging`/`production` environment configuration.
- **`BUG-24` (Critical — Reaction API Mismatch):** Reactions called JSON-RPC `/mail/message/reaction` instead of the custom REST endpoint **`POST /api/chat/message/reaction`** (`{message_id, content, action: "add"|"remove"}`), lacked a dedicated `ReactionService` & `ReactionRepository` with duplicate in-flight protection, and quick reaction picker missed `👏` & `🎉`.
- **`BUG-25` (Critical — Attachment URL & Token Security):** `MessageAttachment` did not parse `access_token`/`download_url`/`duration`, did not construct `{BASE_URL}/web/content/{att.id}?access_token={token}`, and `AuthInterceptor`/`PrettyDioLogger` could log `?access_token=...` query strings; cached temp attachments were not cleared on logout.
- **`BUG-26` (Critical — Navigation / Back Stack Crashes):** `RealChatScreen` called `context.pop()` and `GroupChatScreen` called `Navigator.pop()`, crashing with `GoError` or exiting the app when launched from a notification without a back stack; hardware back on `HomeShellScreen` non-Chats tabs or `ChatsTab` Archived view exited the app instead of navigating back cleanly.
- **`BUG-27` (High — Design System & AppBar Inconsistency):** Missing centralized `AppTextStyles`, `AppDimensions`, `ReusableButtons`, `ReusableAppBars`, `ReusableLoadingWidgets`, `ReusableErrorWidgets`; inconsistent AppBar toolbar heights, back icons, and SafeArea handling across screens; missing upload cancellation UI and Clear Chat option.
- **`BUG-28` (High — Log Redaction Regex Bug):** *(Caught during Phase 15 automated security testing)* `String.replaceAll(regex, r'$1***')` in Dart does not interpolate `$1` capture groups — fixed via `replaceAllMapped(...)` and verified with unit tests.

---

## 3. Remediation Status

All 28 identified defects (`BUG-01` – `BUG-28`) have been remediated, verified with **63 / 63 automated unit/API/widget tests**, **`flutter analyze` (0 issues)**, and clean Android APK + iOS no-codesign builds. See `BUG_FIX_REPORT.md` and `TESTING_REPORT.md` for complete evidence.
