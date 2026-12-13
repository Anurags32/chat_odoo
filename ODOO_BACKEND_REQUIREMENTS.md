# ODOO BACKEND REQUIREMENTS & CONFIGURATION GUIDE

**Target Platform:** Odoo 18.0 (`mail` / `discuss` / `bus` + existing custom `/api/*` & `/webrtc/*` modules)

---

## 1. Compatibility Assessment

The Flutter client was specifically engineered to work **out of the box** with:
1. All existing custom `/api/*` REST endpoints (`login`, `logout`, `save_fcm_token`, `chat/users`, `chat/channel`, `chat/send`, `chat/groups`, `chat/group/*`).
2. Standard **Odoo 18.0** Discuss JSON-RPC routes (`/mail/message/reaction`, `/discuss/channel/notify_typing`, `/discuss/channel/mark_as_read`, `/discuss/channel/messages`, `/mail/message/update_content`, `/discuss/channel/set_message_pin`, `/discuss/channel/mute`, `/web/dataset/call_kw/mail.message/toggle_message_starred`, `/web/dataset/call_kw/discuss.channel/add_members`).
3. Standard **Odoo 18.0** WebSocket Bus (`/websocket?version=18.0-7`).

**No breaking changes to existing Odoo models or parallel messaging tables are required.** However, to enable full WhatsApp-grade background notifications, iOS/Android Quick Reply when terminated, and richer initial REST loads, configure the following on the Odoo server.

---

## 2. Required Odoo 18 Server & Reverse Proxy Configuration (WebSocket Bus)

Real-time chat, typing indicators, reactions, presence, and read receipts rely on Odoo's native WebSocket endpoint (`/websocket`).

### `odoo.conf`
```ini
[options]
proxy_mode = True
workers = 4              ; Must be > 0 in production for gevent WebSocket worker
gevent_port = 8072       ; Odoo 18 WebSocket/longpolling port
max_cron_threads = 2
```

### Nginx Reverse Proxy Snippet
```nginx
upstream odoo {
    server 127.0.0.1:8069;
}
upstream odoo_chat {
    server 127.0.0.1:8072;
}

server {
    listen 443 ssl http2;
    server_name chat.yourdomain.com;

    location /websocket {
        proxy_pass http://odoo_chat;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "Upgrade";
        proxy_set_header Host $http_host;
        proxy_set_header X-Forwarded-Host $http_host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_read_timeout 3600s;
    }

    location / {
        proxy_pass http://odoo;
        proxy_set_header Host $http_host;
        proxy_set_header X-Forwarded-Host $http_host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
}
```

---

## 3. Required Push Notification Payloads (FCM / APNs) for Quick Reply

Because the Flutter app handles notification grouping (`MessagingStyle` on Android, `thread-id` on iOS), active-chat suppression, deduplication, and inline Quick Reply, the Odoo push-sender module should emit the following payloads via Firebase Cloud Messaging HTTP v1 API.

### A. Android — Use **Data-Only** Messages for Chat
**Why:** When an FCM payload includes a top-level `notification` block, Android displays a bare system notification automatically when the app is backgrounded/terminated — without `RemoteInput` Quick Reply or `MessagingStyle` grouping. Sending a **data-only** high-priority message wakes `firebaseMessagingBackgroundHandler` in Flutter so the app renders the full WhatsApp-style grouped notification with inline **Reply** and **Mark as read**.

```json
{
  "message": {
    "token": "<device_fcm_token>",
    "android": {
      "priority": "HIGH"
    },
    "data": {
      "type": "chat_message",
      "channel_id": "42",
      "message_id": "1984",
      "partner_id": "7",
      "sender_name": "Alice Smith",
      "title": "Alice Smith",
      "body": "Are we still on for 3 PM?",
      "is_group": "false",
      "group_name": ""
    }
  }
}
```

### B. iOS (APNs via FCM) — Include `category` and `thread-id`
**Why:** On iOS, when the app is terminated, the system renders the APNs alert directly. Including `"category": "chat_messages"` activates the native `UNTextInputNotificationAction` ("Reply") and `"Mark as read"` buttons registered in `ios/Runner/AppDelegate.swift`, while `"thread-id"` groups messages by conversation in Notification Center.

```json
{
  "message": {
    "token": "<device_fcm_token>",
    "notification": {
      "title": "Alice Smith",
      "body": "Are we still on for 3 PM?"
    },
    "apns": {
      "headers": {
        "apns-priority": "10",
        "apns-push-type": "alert"
      },
      "payload": {
        "aps": {
          "alert": {
            "title": "Alice Smith",
            "body": "Are we still on for 3 PM?"
          },
          "sound": "default",
          "mutable-content": 1,
          "category": "chat_messages",
          "thread-id": "channel_42"
        }
      }
    },
    "data": {
      "type": "chat_message",
      "channel_id": "42",
      "message_id": "1984",
      "partner_id": "7",
      "sender_name": "Alice Smith",
      "is_group": "false",
      "group_name": ""
    }
  }
}
```

*(Recommended: store platform `"android"` / `"ios"` alongside the FCM token in `/api/save_fcm_token` so Android receives data-only chat messages and iOS receives APNs alert + `category: "chat_messages"`.)*

---

## 4. Recommended Optional Enhancements to Custom `/api/*` Controller

The Flutter client already parses all of the optional fields below gracefully when present (and degrades cleanly when absent). Adding these lightweight fields to your existing custom Odoo REST controller brings initial REST load fidelity to 100% parity with live Odoo 18 Bus events:

1. **`POST /api/chat/send` & `POST /api/chat/group/send` — Persist `parent_id` for Replies**
   ```python
   parent_id = kwargs.get('parent_id')
   msg = channel.message_post(
       body=body,
       parent_id=int(parent_id) if parent_id else False,
       message_type='comment',
       subtype_xmlid='mail.mt_comment',
       attachment_ids=attachment_ids,
   )
   ```

2. **`POST /api/chat/channel` & `POST /api/chat/group/messages` — Enrich Serialized Message Dict**
   Include native Odoo 18 `mail.message` fields so reactions, pins, stars, and reply context appear immediately on cold chat open (not only via live Bus):
   ```python
   {
       "id": m.id,
       "body": m.body,
       "date": m.date.strftime('%Y-%m-%d %H:%M:%S') if m.date else False,
       "author_id": m.author_id.id,
       "author_name": m.author_id.name,
       "is_pinned": bool(m.pinned_at),
       "is_starred": request.env.user.partner_id in m.starred_partner_ids,
       "parent_id": m.parent_id.id if m.parent_id else None,
       "reply_to_body": m.parent_id.body if m.parent_id else None,
       "reply_to_author": m.parent_id.author_id.name if m.parent_id else None,
       "reactions": [
           {
               "content": r.content,
               "partner_id": r.partner_id.id,
               "partner_name": r.partner_id.name,
           }
           for r in m.reaction_ids
       ],
   }
   ```
   Also optionally include channel read watermarks at the top level:
   ```python
   "other_seen_message_id": other_member.seen_message_id.id or 0,
   "other_fetched_message_id": other_member.fetched_message_id.id or 0,
   ```

3. **`GET /api/chat/users` — Include Last Message Preview & Unread Count**
   Return optional `channel_id`, `last_message_preview`, `last_message_date`, and `unread_count` per contact using `discuss.channel.member.message_unread_counter` so the Chat List populates previews immediately after fresh install before the first live Bus event arrives.

4. **`GET /api/chat/groups` — Include Member Avatars**
   Include `avatar` (`partner.avatar_128`) inside each `members` entry so `ViewMembersScreen` renders member profile photos immediately.

---

## 5. Permissions & Security Verification Checklist on Odoo

- Ensure every mobile user belongs to `base.group_user` (Internal User) with standard `mail` / `discuss.channel` record rules intact — do **not** bypass `sudo()` on user-facing chat reads/writes/deletes.
- Keep `mail.message` edit/delete ownership rules enabled so `/mail/message/update_content` enforces author/admin permissions server-side.
- Serve Odoo over **HTTPS / WSS** with a valid TLS certificate (avoid ephemeral ngrok tunnels in production).
- Configure token TTL (`expires_at`) on `/api/login` and ensure `/api/logout` revokes both the Bearer token and the Odoo web `session_id`.
