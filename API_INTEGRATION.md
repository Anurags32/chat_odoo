# ODOO API INTEGRATION REFERENCE — Virupaksh IT Solution (`nspl_odoo`)

**Verified Live Backend:** `https://0197-117-204-118-204.ngrok-free.app`  
**Verified Odoo Version:** Odoo `18.0` (`[18, 0, 0, "final", 0, ""]`, Bus WebSocket `18.0-7`)  
**Verified Database:** `discuss_app`

---

## 1. Centralized Environment Configuration (`lib/core/config/app_environment.dart`)

Base URL and database are configured in **one centralized place** (`AppEnvironmentConfig`) supporting `development`, `staging`, and `production`:

```bash
# Development (defaults to https://0197-117-204-118-204.ngrok-free.app, DB discuss_app)
flutter run --dart-define=APP_ENV=development

# Staging / Production overrides without modifying code
flutter run --dart-define=APP_ENV=production \
            --dart-define=ODOO_BASE_URL=https://chat.yourcompany.com \
            --dart-define=ODOO_DB=production_db
```

Users can also override the server URL & database dynamically from the Login screen Settings drawer, persisted securely in `StorageService`.

---

## 2. Authentication & Session Flow

1. **Custom REST Login (`POST /api/login`)** -> returns Bearer access token + `user_id`, `partner_id`, `name`, `expires_at` -> stored exclusively in `FlutterSecureStorage` (Android Keystore / iOS Keychain) and sent via `Authorization: Bearer <token>`.
2. **Standard Odoo Web Session (`POST /web/session/authenticate`)** -> captures `Set-Cookie: session_id=<sid>` into `FlutterSecureStorage` -> sent via `Cookie: session_id=<sid>` on HTTP and WebSocket connections.
3. **401 & `SessionExpiredException` Handling (`lib/core/network/auth_interceptor.dart`)** -> single-flight silent refresh + one-time retry; broadcasts `SessionEvents.onSessionExpired` to sign out cleanly and redirect to `/login` when credentials expire.
4. **Log Security:** `AuthInterceptor` and `DioClient` redact `?access_token=...` -> `?access_token=***`, disable header/body logging, and gate debug output on `kDebugMode && AppEnvironmentConfig.current.enableDebugLogs`.

---

## 3. Custom REST `/api/*` Endpoints

| Method & Endpoint | Service / Repository | Request / Behavior |
|---|---|---|
| `POST /api/login` | `AuthApiService.login` | `{ login, password, db }` -> Bearer token & identity |
| `POST /api/logout` | `AuthApiService.logout` | Revokes session, disconnects Bus, wipes secure storage & cached attachments |
| `POST /api/save_fcm_token` | `AuthApiService` / `PushNotificationService` | Syncs device FCM token for push notifications |
| `GET /api/chat/users` | `AuthApiService.getUsers` | Fetches authorized Odoo contacts, avatars, `im_status` |
| `POST /api/chat/channel` | `ChatApiService.createChannel` | Opens/creates 1-to-1 `discuss.channel` and loads messages |
| `POST /api/chat/send` | `ChatApiService.sendMessage` / `NotificationService.sendDirectReply` | Sends text and/or attachments (`parent_id`, upload progress, `CancelToken`) |
| **`POST /api/chat/message/reaction`** | **`ReactionService` / `ReactionRepository`** | **Exact payload: `{ "message_id": <int>, "content": "<emoji>", "action": "add" \| "remove" }`. Authenticated via Bearer token (live-verified `HTTP 401` JSON on unauth probe). Parses returned `reactions` snapshot or reconciles via optimistic state + Bus.** |
| `GET /api/chat/groups` | `GroupApiService.getAllGroups` | Lists authorized group channels (with offline cache) |
| `POST /api/chat/group/create` | `GroupApiService.createGroup` | Creates group channel (`name`, `member_ids`, optional `description`) |
| `POST /api/chat/group/messages` | `GroupApiService.getGroupMessages` | Loads group messages (with offline cache) |
| `POST /api/chat/group/send` | `GroupApiService.sendGroupMessage` | Sends group message/attachments (`parent_id`, progress, `CancelToken`) |
| `POST /api/chat/group/leave` | `GroupApiService.leaveGroup` | Leaves group channel |

---

## 4. Attachment & Media Retrieval Pattern (`lib/core/network/attachment_url_builder.dart`)

- **Primary URL Pattern:**
  ```
  {BASE_URL}/web/content/{att.id}?access_token={token}
  ```
  Example:
  ```
  https://0197-117-204-118-204.ngrok-free.app/web/content/{att.id}?access_token={token}
  ```
- Constructed exclusively via `AttachmentUrlBuilder.buildAttachmentUrl()` / `AttachmentUrlBuilder.resolveAttachmentUrl()`:
  - Uses actual dynamic `att.id` and `att.accessToken` (parsed from `access_token`/`accessToken`/`token` or embedded URL query param), or active session access token from `FlutterSecureStorage` if no per-attachment token was returned.
  - Automatic session-cookie fallback to `{BASE_URL}/web/content/{att.id}` when standard Odoo binary auth is used.
  - Never persists `access_token` in local `SharedPreferences` cache and never logs raw tokens.
  - See `MEDIA_DOCUMENT_IMPLEMENTATION.md` for full viewer & download pipeline details.

---

## 5. Standard Odoo 18 Discuss JSON-RPC Endpoints (`lib/features/chat/data/services/odoo_discuss_service.dart`)

| Endpoint | Purpose |
|---|---|
| `POST /discuss/channel/notify_typing` | Broadcast real-time typing status (debounced) |
| `POST /discuss/channel/mark_as_read` | Mark channel read & emit read receipt (Odoo 17 `/discuss/channel/set_last_seen_message` 404 fallback) |
| `POST /discuss/channel/messages` | Infinite-scroll older message pagination (`before`, `limit`) |
| `POST /mail/message/update_content` | Edit message body or soft-delete (`body: ""`) respecting Odoo permissions |
| `POST /discuss/channel/set_message_pin` | Pin / unpin messages |
| `POST /discuss/channel/mute` | Mute / unmute channel |
| `POST /web/dataset/call_kw/mail.message/toggle_message_starred` | Star / unstar messages |
| `POST /web/dataset/call_kw/discuss.channel/add_members` | Add members to group channel |

---

## 6. Preserved WebRTC & Odoo Bus WebSocket (`wss://<host>/websocket?version=18.0-7`)

- **WebSocket Bus (`lib/core/network/odoo_bus_service.dart`):** Single shared connection parsing `discuss.channel/new_message`, `mail.record/insert`, `discuss.channel.member/typing_status`, `mail.message/reaction`, `discuss.channel.member/seen`, `discuss.channel.member/fetched`, `mail.message/delete`, `bus.bus/im_status_updated`, and WebRTC `discuss.channel.rtc.session` frames, with 50 s `0x00` keepalive and connectivity-driven auto-reconnect.
- **WebRTC Signaling (`/mail/rtc/*`, `/webrtc/*`, `/discuss/channel/ping`):** Preserved intact with zero breaking changes.
