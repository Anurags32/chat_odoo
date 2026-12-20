# FCM Registration Token → Firebase Installation ID (FID) Backend Migration Guide

**Application:** Virupaksh IT Solution (`nspl_odoo` / `chat_odoo`)  
**Backend:** Odoo 18.0 (`mail` / `discuss` / `bus` + custom `/api/*` REST controller)  
**Firebase Project:** `chatodoo-bb62c` (Sender ID: `529326497151`, single primary project)  
**Client SDK:** `firebase_core: ^5.0.0`, `firebase_messaging: ^17.0.0` (Android BoM `35.0.0`, iOS Firebase SDK `12.19.0` via CocoaPods)

> [!IMPORTANT]
> The Odoo backend source code is **not** inside this repository. Items marked **Confirmed** come directly from the Flutter client codebase and `ODOO_BACKEND_REQUIREMENTS.md`. Items marked **Proposed** require confirmation and implementation on the Odoo backend before enabling `USE_FCM_FID=true` in production.

---

## 1. Existing Notification Registration Architecture (Confirmed)

- Single Firebase project (`chatodoo-bb62c`) serves both Android (`com.example.nspl_odoo`, app ID `1:529326497151:android:4eb513c56b62089bda0e4a`) and iOS (`com.example.nsplOdoo`, app ID `1:529326497151:ios:1af40e629c4c81c9da0e4a`).
- No multi-sender setup or named secondary Firebase apps exist in the mobile client, so **no cross-project IAM permissions are required**.
- No topic subscriptions (`subscribeToTopic` / `unsubscribeFromTopic`) are currently used by the mobile client.
- All push registration uploads flow through one centralized Flutter coordinator (`PushRegistrationManager`) calling `POST /api/save_fcm_token`.
- Builds default to **legacy token mode** (`USE_FCM_FID=false`) until the Odoo backend confirms FID support. Passing `--dart-define=USE_FCM_FID=true` flips Dart, Android (`firebase_messaging_installation_id_enabled`), and iOS (`FirebaseMessagingInstallationIdEnabled`) together into FID mode.

---

## 2. Exact APIs Affected in This Project

| Endpoint | Status in Repo | Purpose |
|---|---|---|
| `POST /api/save_fcm_token` | **Confirmed** (`ApiConstants.saveFcmToken`) | Primary endpoint called by `PushRegistrationManager`, `AuthApiService.saveFcmToken()`, and `CallSignalingService.registerDevice()`. |
| `POST /api/login` | **Confirmed** (`ApiConstants.login`) | Client triggers push sync right after login succeeds (does **not** include token inside `/api/login` body). |
| `POST /api/logout` | **Confirmed** (`ApiConstants.logout`) | Must unlink/deactivate the calling user's device push mapping server-side so the previous account does not receive pushes after logout or account switch. |
| `POST /web/session/destroy` | **Confirmed** (`ApiConstants.sessionDestroy`) | Destroys standard Odoo web session during logout. |
| `POST /webrtc/device/register` | **Constant only** (`ApiConstants.webrtcDeviceRegister`) | Defined in `api_constants.dart` but currently unused by the client. Verify whether any server logic expects it. |
| `POST /api/unregister_fcm_token` (or equivalent) | **Proposed / Optional** | Not present today; only needed if the backend wants an explicit unregistration endpoint independent of `/api/logout`. |

---

## 3. Existing API Endpoint Names & Request Parameters (Confirmed)

### `POST /api/save_fcm_token`
- **Headers:** `Authorization: Bearer <session_token>`, `Cookie: session_id=<odoo_session_id>`, `Content-Type: application/json`, `Accept: application/json`
- **Current Request Body (Legacy Token Mode):**
```json
{
  "fcm_token": "eXaMpLe_LeGaCy_FcM_ReGiStRaTiOn_ToKeN_150_plus_chars..."
}
```
- **Expected Success Response (checked by client):** HTTP `200` with JSON map containing `"success": true` or `"status": "success"`.

### `POST /api/logout`
- **Headers:** `Authorization: Bearer <session_token>`, `Cookie: session_id=<odoo_session_id>`
- **Current Request Body:** empty.

---

## 4. Proposed Updated Request Parameters

The mobile client supports **three** compatible contract modes via compile-time `--dart-define` flags (no app refactor required once the backend chooses):

### Option A — Transition Mode (Default when `USE_FCM_FID=true`)
No `--dart-define` override needed:
```json
{
  "fcm_token": "dK8xP9mQ2vR5tW1yZ4bN7c"
}
```
*Note: Firebase accepts FIDs in the deprecated HTTP v1 `token` field temporarily during transition, **but** the Odoo database must not reject 22-character strings or enforce legacy token regex/length constraints.*

### Option B — Recommended Backward-Compatible Explicit Mode
Enable with `--dart-define=USE_FCM_FID=true --dart-define=PUSH_INCLUDE_IDENTIFIER_TYPE=true`:
```json
{
  "fcm_token": "dK8xP9mQ2vR5tW1yZ4bN7c",
  "identifier_type": "fid"
}
```
*(Legacy app builds omit `identifier_type`; backend defaults missing `identifier_type` to `"fcm_token"`.)*

### Option C — Clean Target Contract (Post-Transition)
Enable with `--dart-define=USE_FCM_FID=true --dart-define=PUSH_TOKEN_FIELD=fid --dart-define=PUSH_INCLUDE_IDENTIFIER_TYPE=true`:
```json
{
  "fid": "dK8xP9mQ2vR5tW1yZ4bN7c",
  "identifier_type": "fid",
  "platform": "android"
}
```
*(Optional `platform` is recommended per `ODOO_BACKEND_REQUIREMENTS.md` so Android receives data-only chat messages for Quick Reply while iOS receives APNs alert + `category: "chat_messages"` + `thread-id`. Adding `platform` to client requests is a one-line opt-in once confirmed by the backend.)*

---

## 5. Before and After JSON Examples

### Client → Odoo (`POST /api/save_fcm_token`)
**Before (Legacy app):**
```json
{
  "fcm_token": "c9aB...LONG_LEGACY_FCM_TOKEN_152_CHARS...xY7z"
}
```

**After (FID build, Option B recommended):**
```json
{
  "fcm_token": "dK8xP9mQ2vR5tW1yZ4bN7c",
  "identifier_type": "fid"
}
```

**After (FID build, Option C target):**
```json
{
  "fid": "dK8xP9mQ2vR5tW1yZ4bN7c",
  "identifier_type": "fid"
}
```

---

## 6. Required Database Changes (Proposed Odoo Model)

Replace or extend any single `res.users.fcm_token` column with a one-to-many device table (e.g. `chat.push.device` or extending the existing token model):

| Field | Type | Constraints / Notes |
|---|---|---|
| `user_id` | `Many2one('res.users')` | Indexed, `ondelete='cascade'`, required. |
| `partner_id` | `Many2one('res.partner')` | Related/stored from `user_id.partner_id`, indexed. |
| `identifier` | `Char` (unbounded or `size=512`) | **No min-length / regex restriction** (legacy tokens are ~140–200+ chars; FIDs are typically 22 chars, though clients must never classify by length). |
| `identifier_type` | `Selection([('fcm_token', 'Legacy FCM Token'), ('fid', 'Firebase Installation ID')])` | **Explicitly stored.** Default `'fcm_token'` for existing rows and requests omitting `identifier_type`. |
| `platform` | `Selection([('android', 'Android'), ('ios', 'iOS'), ('web', 'Web')])` | Optional but strongly recommended to route Android data-only vs iOS APNs `category: "chat_messages"`. |
| `device_key` / `app_version` | `Char` | Optional diagnostics & rollout tracking. |
| `active` | `Boolean` | Default `True`. Set `False` on logout or `UNREGISTERED` cleanup. |
| `last_synced_at` | `Datetime` | Updated on every `/api/save_fcm_token` call. |
| `last_error_code` | `Char` | Optional (`UNREGISTERED`, `INVALID_ARGUMENT`, etc.). |

**Uniqueness & Account-Switch Rule:**
- Create a unique index on `(identifier_type, identifier)` (or upsert by `identifier_type + identifier`) so that when **User B** logs in on a device previously used by **User A**, the backend **reassigns** that device row from User A → User B (instead of keeping User A active on the same device!).

---

## 7. Identifier Type Management

- **NEVER** guess whether a string is a legacy token or an FID by checking `len(val) == 22` or character regex.
- Store `identifier_type` explicitly (`"fcm_token"` or `"fid"`).
- Existing legacy rows default to `"fcm_token"`.
- New requests sending `identifier_type: "fid"` or `fid: "..."` store `"fid"`.

---

## 8. Multiple-Device Support

- Do **not** overwrite a single scalar `fcm_token` column on `res.users` if users log in on multiple devices (e.g. Android phone + iOS tablet).
- Store one row per `(identifier_type, identifier)` linked to the active `user_id`.
- When sending a chat or incoming call notification to `partner_id`, query **all** active device rows for that user and send to both legacy tokens (`token`/`tokens`) and FIDs (`fid`/`fids`).

---

## 9. Login and Logout Mapping

### Login Flow
1. Client authenticates via `POST /api/login` and `POST /web/session/authenticate`.
2. Client immediately invokes `POST /api/save_fcm_token` with the active identifier (even if the cached FID did not change from the previous user on that device!).
3. Backend upserts `(identifier_type, identifier)`:
   - Reassigns `user_id` to the newly authenticated user.
   - Sets `active = True`, updates `last_synced_at = now()`.
   - Deactivates any stale record linking the same `identifier` to a previous `user_id`.

### Logout Flow
1. Client invalidates in-flight syncs immediately (`cancelPendingSyncAndClearUserState()`).
2. Client calls `POST /api/logout` and `POST /web/session/destroy` while `Authorization` / `session_id` are still valid.
3. **Backend requirement:** Inside `POST /api/logout`, deactivate the calling user's mapping (if the request carries `identifier`, deactivate that device; otherwise consider tracking session ↔ device mapping or deactivating rows bound to that session token).
4. Client optionally calls `FirebaseMessaging.instance.unregister()` only if `PUSH_UNREGISTER_ON_LOGOUT=true` (disabled by default to match current behavior and avoid disrupting auto-init). Note that `unregister()` does **not** delete the Firebase Installation ID — the same FID can be reused when the next user logs in.

---

## 10. FID Update API Requirements

- Must be **idempotent**: clients routinely re-send the same FID after `register()`, periodic 24-hour freshness windows, app restart with pending sync, or connectivity recovery.
- Must handle **rotation**: if the same device obtains a new FID (app reinstall, clear data, FID rotation), old FIDs will eventually return `UNREGISTERED` (HTTP `404`) and should be deleted/deactivated on send failure.
- Must return HTTP `200` with `{"success": true}` (or `{"status": "success"}`) **only** after the database write succeeds. Clients treat any non-200 or missing confirmation as retryable failure.
- Must return HTTP `401`/`403` on expired auth tokens (client stops retry loop until next login/refresh).

---

## 11. Backward Compatibility Requirements

During rollout, old app versions (legacy FCM registration tokens) and new app versions (FIDs) run **simultaneously** in production:
- Accept `{"fcm_token": "..."}` with no `identifier_type` (treat as `"fcm_token"`).
- Accept `{"fcm_token": "...", "identifier_type": "fid"}` and/or `{"fid": "...", "identifier_type": "fid"}`.
- Store and dispatch **both** identifier types in parallel per user.
- Do **not** reject old clients while rolling out FID builds.

---

## 12. Legacy Token Cleanup

> [!WARNING]
> Once a physical app installation enables FID registration and successfully registers its FID with FCM, its previous **legacy FCM registration tokens become invalid** and return **`UNREGISTERED` / HTTP `404`**.

- On upgrade, a user's old app row (`identifier_type='fcm_token'`) may briefly coexist with the new row (`identifier_type='fid'`).
- When FCM returns `UNREGISTERED` (HTTP `404`) for the old legacy token, immediately deactivate/delete that row.
- Never assume an old token remains a working fallback after rollback!

---

## 13. Invalid FID Cleanup

- When FCM returns `UNREGISTERED` (HTTP `404`) or `INVALID_ARGUMENT` (HTTP `400`, permanent payload/target error) for an FID:
  - Mark `active = False` (or delete the row) and record `last_error_code` + timestamp.
  - Do **not** retry sending to that dead FID.
- When FCM returns transient errors (`UNAVAILABLE` `503`, `INTERNAL` `500`, `QUOTA_EXCEEDED` `429`), retry with exponential backoff and honor `Retry-After` if present.

---

## 14. Firebase Admin SDK Requirements

- Upgrade backend `firebase-admin` (Python for Odoo) to a version supporting `fid` / `fids` on `messaging.Message` and `messaging.MulticastMessage`. Verify installed version with:
  ```bash
  pip show firebase-admin
  ```
- Confirm `messaging.Message(..., fid=...)` and `messaging.MulticastMessage(..., fids=...)` are available in the deployed package version before switching from `token` to `fid`.

---

## 15. FCM HTTP v1 Request Examples (Preserving Exact App Payloads)

### Legacy Token Payload (Existing App Builds)
```json
{
  "message": {
    "token": "LEGACY_FCM_TOKEN",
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

### New FID Payload (Android Data-Only — Preserves `MessagingStyle` + Quick Reply)
```json
{
  "message": {
    "fid": "REGISTERED_FIREBASE_INSTALLATION_ID",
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

### New FID Payload (iOS APNs — Preserves `category: "chat_messages"` + `thread-id`)
```json
{
  "message": {
    "fid": "REGISTERED_FIREBASE_INSTALLATION_ID",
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

### Incoming Call Payload (Preserves Existing CallKit Trigger Keys)
```json
{
  "message": {
    "fid": "REGISTERED_FIREBASE_INSTALLATION_ID",
    "android": { "priority": "HIGH" },
    "data": {
      "action": "incoming_call",
      "call_id": "77",
      "channel_id": "42",
      "call_type": "video",
      "caller_name": "Alice Smith",
      "avatar": ""
    }
  }
}
```
*(Keep existing `action` values for cancellation: `cancel`, `ended`, `rejected`, `hangup`, `end`.)*

---

## 16. Single Notification Delivery (Python `firebase-admin`)

```python
from firebase_admin import messaging

def send_push_to_device(device, data_payload, notification=None, android=None, apns=None):
    kwargs = {
        "data": data_payload,
        "notification": notification,
        "android": android,
        "apns": apns,
    }
    if device.identifier_type == "fid":
        kwargs["fid"] = device.identifier
    else:
        kwargs["token"] = device.identifier

    message = messaging.Message(**kwargs)
    try:
        return messaging.send(message)
    except messaging.UnregisteredError:
        device.sudo().write({"active": False, "last_error_code": "UNREGISTERED"})
        return None
```

---

## 17. Multiple Notification Delivery (Multicast)

`send_each_for_multicast` accepts up to **500 recipients total** across `tokens` and `fids`. Group by platform so Android stays data-only and iOS receives APNs alert + category:

```python
from firebase_admin import messaging

def send_multicast_batch(devices, data_payload, notification=None, android=None, apns=None):
    tokens = [d.identifier for d in devices if d.identifier_type == "fcm_token"]
    fids = [d.identifier for d in devices if d.identifier_type == "fid"]

    # Firebase Admin SDK processes `tokens` first, then `fids`.
    ordered_devices = (
        [d for d in devices if d.identifier_type == "fcm_token"]
        + [d for d in devices if d.identifier_type == "fid"]
    )

    msg = messaging.MulticastMessage(
        tokens=tokens or None,
        fids=fids or None,
        data=data_payload,
        notification=notification,
        android=android,
        apns=apns,
    )
    response = messaging.send_each_for_multicast(msg)

    for idx, send_resp in enumerate(response.responses):
        if not send_resp.success and isinstance(send_resp.exception, messaging.UnregisteredError):
            ordered_devices[idx].sudo().write({
                "active": False,
                "last_error_code": "UNREGISTERED",
            })
    return response
```
*(Split into chunks of `<= 500` total recipients.)*

---

## 18. Topic Notification Compatibility

- This app does **not** currently subscribe to FCM topics.
- If topics are introduced later, `subscribeToTopic()` / `unsubscribeFromTopic()` continue working in FID mode (note: on iOS, APNs token must be present first), and backend topic sends continue using `topic` in HTTP v1.

---

## 19. Existing Production User Migration Plan

1. Upgrade Odoo backend schema + `firebase-admin` to accept & send both `fcm_token` and `fid`.
2. Verify staging backend accepts `{"fcm_token": "<fid>", "identifier_type": "fid"}` and delivers via `fid`.
3. Build dev/staging Flutter apps with `--dart-define=USE_FCM_FID=true --dart-define=PUSH_INCLUDE_IDENTIFIER_TYPE=true`.
4. Test fresh install **and** in-place upgrade from the live legacy app (verify old token returns `UNREGISTERED` 404 and is cleaned up while new FID receives pushes).
5. Run TestFlight + Android Internal Testing.
6. Flip default `USE_FCM_FID` to `true` (and Android/iOS native defaults) in the production release and roll out gradually (5% → 25% → 50% → 100%).
7. Monitor `UNREGISTERED`, `INVALID_ARGUMENT`, `/api/save_fcm_token` error rate, and push delivery latency.
8. Retire legacy `fcm_token` code paths only after active legacy app versions drop to negligible usage.

---

## 20. Error Handling and Retry Requirements

- **Permanent errors (`UNREGISTERED` 404, `INVALID_ARGUMENT` 400):** Do not retry; deactivate device row and log error code (never log full raw FID/token).
- **Transient errors (`UNAVAILABLE` 503, `INTERNAL` 500, `QUOTA_EXCEEDED` 429):** Exponential backoff with jitter; cap retry attempts.
- **Auth errors (`THIRD_PARTY_AUTH_ERROR` 401/403):** Alert ops immediately (APNs key / Firebase service account credential mismatch).
- **DB failures on `/api/save_fcm_token`:** Return non-200 so the Flutter client marks `push_sync_pending=true` and retries automatically.

---

## 21. Testing Requirements (Backend)

- Unit test `/api/save_fcm_token` with: legacy token only, FID with `identifier_type="fid"`, FID with `fid` field, repeated identical FID (idempotent), rotated FID, same FID across two users (reassigns cleanly), and unauthorized session (`401`).
- Integration test FCM HTTP v1 single and multicast delivery with mixed `fcm_token` + `fid` users.
- Verify `UNREGISTERED` (404) automatically deactivates stale tokens without breaking delivery to valid devices.
- Verify `/api/logout` stops subsequent pushes to the logged-out user on that device.

---

## 22. Exact Deployment Sequence

1. **Phase 1:** Deploy backward-compatible Odoo backend changes + upgraded `firebase-admin`.
2. **Phase 2:** Smoke test staging backend with dev Flutter build (`--dart-define=USE_FCM_FID=true --dart-define=PUSH_INCLUDE_IDENTIFIER_TYPE=true`).
3. **Phase 3:** Internal Android & iOS physical-device testing (chat, Quick Reply, CallKit, account switch).
4. **Phase 4:** In-place upgrade testing from existing production build (legacy → FID).
5. **Phase 5:** TestFlight and Google Play Internal Testing distribution.
6. **Phase 6:** Staged production rollout (flip default flags to `true`).
7. **Phase 7:** Monitor delivery rates, `UNREGISTERED` cleanup, sync failures, and navigation metrics.
8. **Phase 8:** Remove legacy `token`/`fcm_token` branches only after migration completion.

---

## 23. Activation Checklist for Mobile Team (After Backend Confirmation)

Once the Odoo team confirms Phases 1–2 are live:
1. Build with `--dart-define=USE_FCM_FID=true` (plus `PUSH_INCLUDE_IDENTIFIER_TYPE=true` / `PUSH_TOKEN_FIELD=fid` matching the confirmed contract).
2. For permanent production activation, change defaults from `false` to `true` in:
   - `lib/core/config/app_environment.dart` (`fcmFidEnabled`, plus `pushTokenField` / `pushIncludeIdentifierType` if confirmed)
   - `android/app/build.gradle.kts` (fallback return value of `fcmFidEnabled`)
   - `ios/Runner/Info.plist` (`FirebaseMessagingInstallationIdEnabled` → `<true/>`)
   - `ios/scripts/sync_fcm_fid_flag.sh` (default `FID_ENABLED="true"`)
3. Also add an iOS `.entitlements` file (`aps-environment`) via Xcode Signing & Capabilities before TestFlight / App Store release (currently missing from `ios/Runner.xcodeproj`).
