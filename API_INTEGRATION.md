# ODOO API INTEGRATION REFERENCE — Virupaksh IT Solution (`nspl_odoo`)

**Target Backend:** Odoo 18.0 (`discuss.channel`, `mail.message`, `ir.attachment`, `bus.bus`, WebSocket protocol `18.0-7`)  
**Client Stack:** Flutter / Dart (`Dio` + `AuthInterceptor` + `OdooBusService` WebSocket)

---

## 1. Dual Authentication & Session Architecture

The app preserves **100% backward compatibility** with the existing custom Odoo REST `/api/*` module while seamlessly leveraging standard Odoo 18 Discuss JSON-RPC routes and the Odoo Bus WebSocket:

1. **Custom REST Token Login** — `POST /api/login`
   - Request: `{ "login": "<email>", "password": "<password>", "db": "<db>" }`
   - Response: `token`, `user_id`, `partner_id`, `name`, `email`, `expires_at`
   - Stored securely in `FlutterSecureStorage` (Android Keystore / iOS Keychain) — **never** mirrored to plaintext `SharedPreferences`.
   - Injected as `Authorization: Bearer <token>` by `AuthInterceptor`.

2. **Standard Odoo Web Session** — `POST /web/session/authenticate`
   - Request: JSON-RPC 2.0 `{ "jsonrpc": "2.0", "params": { "db": "<db>", "login": "<email>", "password": "<password>" } }`
   - Captures `Set-Cookie: session_id=<sid>` into `FlutterSecureStorage`.
   - Injected as `Cookie: session_id=<sid>` on all HTTP requests, attachment downloads, and the WebSocket handshake.
   - `StorageService.saveUserData()` preserves the Bearer token's `expiryTime` when updating session metadata.

3. **401 / Odoo `SessionExpiredException` Handling (`lib/core/network/auth_interceptor.dart`)**
   - Detects both HTTP `401 Unauthorized` and JSON-RPC `SessionExpiredException` (`code: 100`).
   - Uses a single-flight lock (`_refreshCompleter`) to call `AuthApiService.refreshSession()` once and retry the failed request (marked `x-retried` to avoid loops).
   - If refresh fails (expired/revoked credentials), clears secure session state and broadcasts `SessionEvents.onSessionExpired`, triggering automatic redirect to `/login` in `lib/main.dart`.

4. **Proxy Compatibility**
   - All HTTP and WebSocket requests include `ngrok-skip-browser-warning: true` so ngrok-hosted Odoo instances return JSON rather than HTML interstitials.
   - `ApiErrorHandler` safely handles non-JSON HTML error bodies (e.g., Nginx 502/504, ngrok `ERR_NGROK_3200`) without throwing parse exceptions.

---

## 2. Preserved Custom `/api/*` Endpoints

All pre-existing custom Odoo REST endpoints remain intact and operational (`lib/core/network/api_constants.dart`):

| Method & Path | Service | Purpose |
|---|---|---|
| `POST /api/login` | `AuthApiService.login` | Authenticate user and retrieve Bearer token + user/partner IDs |
| `POST /api/logout` | `AuthApiService.logout` | Invalidate server session (always clears local state even offline) |
| `POST /api/save_fcm_token` | `AuthApiService` / `PushNotificationService` | Register/update device FCM token for push notifications |
| `GET /api/chat/users` | `AuthApiService.getUsers` | Fetch authorized Odoo contacts, avatars, `im_status`, last activity |
| `POST /api/chat/channel` | `ChatApiService.openChannel` | Open or create 1-to-1 `discuss.channel` with target user and load recent messages |
| `POST /api/chat/send` | `ChatApiService.sendMessage` / `NotificationService.sendDirectReply` | Send text and/or base64 attachment (supports optional `parent_id` for replies & upload progress `onSendProgress`) |
| `GET /api/chat/groups` | `GroupApiService.getGroups` | List authorized group channels (with offline cache fallback) |
| `POST /api/chat/group/create` | `GroupApiService.createGroup` | Create group channel (`name`, `member_ids`, optional `description`) |
| `POST /api/chat/group/messages` | `GroupApiService.getGroupMessages` | Load group channel history (with offline message cache fallback) |
| `POST /api/chat/group/send` | `GroupApiService.sendGroupMessage` | Send text/attachment to group (supports optional `parent_id` & progress) |
| `POST /api/chat/group/leave` | `GroupApiService.leaveGroup` | Leave a group channel |

---

## 3. Standard Odoo 18 Discuss JSON-RPC Endpoints (`lib/features/chat/data/services/odoo_discuss_service.dart`)

Authenticated via `Cookie: session_id=<sid>`, honoring native Odoo ACLs, record rules, and Bus notifications:

| Endpoint | Method in `OdooDiscussService` | Request Params | Purpose |
|---|---|---|---|
| `POST /mail/message/reaction` | `toggleReaction` | `{ message_id, content, action: "add" \| "remove" }` | Add or remove emoji reaction on `mail.message` |
| `POST /discuss/channel/notify_typing` | `notifyTyping` | `{ channel_id, is_typing }` | Broadcast real-time typing status (debounced 2.5 s) |
| `POST /discuss/channel/mark_as_read` | `markAsRead` | `{ channel_id, last_message_id, sync: true }` | Mark messages read & emit read receipt (falls back to Odoo 17 `/discuss/channel/set_last_seen_message` on HTTP 404) |
| `POST /discuss/channel/messages` | `fetchOlderMessages` | `{ channel_id, before, limit }` | Paginate older messages (parses both Odoo 18 normalized Store `data["mail.message"]` + `res.partner`/`ir.attachment` maps and flat lists) |
| `POST /mail/message/update_content` | `updateMessageContent` | `{ message_id, body, attachment_ids: [] }` | Edit message HTML body (`<p>...</p>`) or soft-delete (`body: ""`) subject to Odoo author/admin permissions |
| `POST /discuss/channel/set_message_pin` | `setMessagePin` | `{ channel_id, message_id, pinned }` | Pin or unpin a message in a channel |
| `POST /discuss/channel/mute` | `muteChannel` | `{ channel_id, minutes }` | Mute (`-1` forever) or unmute (`0`) a channel in Odoo |
| `POST /web/dataset/call_kw/mail.message/toggle_message_starred` | `toggleMessageStar` | `{ model: "mail.message", method: "toggle_message_starred", args: [[messageId]], kwargs: {} }` | Star / unstar important messages |
| `POST /web/dataset/call_kw/discuss.channel/add_members` | `addGroupMembers` | `{ model: "discuss.channel", method: "add_members", args: [[channelId], partnerIds], kwargs: {} }` | Add partners to an existing group channel |

---

## 4. Attachment & Media URLs

| URL Pattern | Used By | Auth & Safety |
|---|---|---|
| `GET /web/content/<attachmentId>?download=true` | `AttachmentService.downloadAttachment` | Authenticated via `Cookie` + `Bearer`; validates response is not HTML login page; atomic `.part` write; sanitized filename `<id>_<safeName>`; supports progress callback and `CancelToken` |
| `GET /web/image/<attachmentId>/<w>x<h>` or `GET /web/content/<attachmentId>` | `AttachmentService.fetchImageBytes`, `ImageBubbleWidget`, `FullScreenImageViewer` | Authenticated Dio binary fetch cached in bounded 60-item LRU memory cache |

---

## 5. Preserved WebRTC & Call Signaling Endpoints

Unchanged and preserved for full voice/video call compatibility:
- `/discuss/channel/ping`
- `/mail/rtc/*` (handled in `lib/features/call/data/services/odoo_api.dart`)
- `/webrtc/ice_servers`, `/webrtc/device/register`, `/webrtc/call/start`, `/webrtc/call/accept`, `/webrtc/call/reject`, `/webrtc/call/cancel`, `/webrtc/call/end`, `/webrtc/signal`, `/webrtc/call/history`

---

## 6. Real-Time Odoo 18 WebSocket Bus (`lib/core/network/odoo_bus_service.dart`)

- **Endpoint:** `wss://<host>/websocket?version=18.0-7` (or `ws://` for local HTTP dev)
- **Headers:** `Cookie: session_id=<sid>`, `Origin: <serverUrl>`, `ngrok-skip-browser-warning: true`
- **Subscribe Frame:**
  ```json
  {
    "event_name": "subscribe",
    "data": { "channels": ["discuss.channel_12", ...], "last": 42 }
  }
  ```
- **Presence Frame:**
  ```json
  {
    "event_name": "update_presence",
    "data": { "inactivity_period": 0, "im_status_ids_by_model": {} }
  }
  ```
- **Keepalive:** Single `0x00` byte every 50 seconds.
- **Auto-Reconnect:** Exponential backoff (`2s -> 4s -> 8s ... capped at 30s`), plus immediate reconnect trigger via `connectivity_plus` when network returns and via `WidgetsBindingObserver` on app resume. Emits `onReconnected` to flush any offline Quick Reply queue and refresh active state.
- **Parsed Inbound Notification Types:**
  - `discuss.channel/new_message` & `mail.record/insert` -> `incomingMessages` (with full Odoo 18 normalized Store `res.partner` & `ir.attachment` hydration)
  - `discuss.channel.member/typing_status` -> `typingEvents`
  - `mail.message/reaction` & `mail.record/insert` (`MessageReactions`) -> `reactionEvents`
  - `discuss.channel.member/seen` & `discuss.channel.member/fetched` -> `readReceiptEvents`
  - `mail.message/delete`, `mail.record/insert` (edit/pin/star updates) -> `messageUpdateEvents`
  - `bus.bus/im_status_updated` & `res.partner` `im_status` -> `presenceEvents`
  - `mail.record/insert` (`discuss.channel.rtc.session`) & `discuss.channel.rtc.session/peer_notification` -> WebRTC signaling streams (`rtcSessions`, `peerNotifications`)
