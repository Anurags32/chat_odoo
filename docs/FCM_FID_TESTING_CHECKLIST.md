# FCM Token → FID Manual QA Testing Checklist

**Application:** Virupaksh IT Solution (`nspl_odoo`)  
**Build Flag:** Test FID builds with `--dart-define=USE_FCM_FID=true` (and confirm `PUSH_TOKEN_FIELD` / `PUSH_INCLUDE_IDENTIFIER_TYPE` match staging backend).

---

## Android Physical Device Checklist

- [ ] Fresh installation with `--dart-define=USE_FCM_FID=true` succeeds and registers FID (verify masked log `[FCM][FID] ... (len=22)`).
- [ ] Upgrade in-place from the existing production app (legacy token build → FID build) preserves chats/settings and replaces backend mapping with FID.
- [ ] Merged `AndroidManifest.xml` contains `firebase_messaging_installation_id_enabled="true"` for FID build and `"false"` for legacy build.
- [ ] Foreground chat notification displays with `MessagingStyle`, sender name, avatar, and sound (suppressed when viewing that active chat).
- [ ] Background chat notification (data-only FCM via `fid`) displays grouped notification with inline **Reply** and **Mark as read**.
- [ ] Terminated-state chat notification wakes `firebaseMessagingBackgroundHandler` and renders notification with Quick Reply.
- [ ] Notification click navigation opens `/chat` or `/group-chat` cleanly; pressing Back returns to `/home` without crashing.
- [ ] Data-only notification with no `notification` block renders exactly once (no duplicates).
- [ ] Notification permission denied on Android 13+: app does not crash or loop-prompt; remains usable.
- [ ] Notification permission granted later from Settings/Profile: push notifications resume and FID sync stays valid.
- [ ] Notification channel `chat_messages` and `incoming_calls` preserve importance, sound, and vibration settings.
- [ ] Incoming audio/video call push (`action: incoming_call`) triggers CallKit full-screen UI when Premium entitlement allows, and suppresses when not entitled.
- [ ] Call cancellation push (`action: cancel` / `ended` / `rejected`) dismisses CallKit / call notification.
- [ ] Offline startup / airplane mode: FID is saved locally as pending; turning network back on automatically syncs FID to backend without relaunch.
- [ ] Login → logout → login with a **different account** on the same device: previous user stops receiving notifications and new user immediately receives notifications.
- [ ] Clear app data: app restarts cleanly, generates/registers FID, and syncs after login.
- [ ] App uninstall & reinstall: registers cleanly and receives notifications without stale-token errors.
- [ ] Topic-based notifications (if enabled later): confirm subscription persistence and delivery.

---

## iOS Physical Device Checklist

> [!NOTE]
> Verify Push Notifications capability (`aps-environment`) and APNs Auth Key (`.p8`) in Xcode / Firebase Console before running physical device tests. `ios/Runner.xcodeproj` currently has no `.entitlements` file configured.

- [ ] Built `Runner.app/Info.plist` contains boolean `FirebaseMessagingInstallationIdEnabled = true` for FID build and `false` for legacy build (verify with `plutil -p`).
- [ ] `ios/Runner/GoogleService-Info.plist` does **not** contain `FirebaseMessagingInstallationIdEnabled`.
- [ ] Physical device receives APNs token (log confirms `[FCM] iOS APNs token received (...)`).
- [ ] Fresh installation registers FID via `onRegistered` and syncs to staging backend.
- [ ] Upgrade in-place from existing production app transitions cleanly from legacy token to FID.
- [ ] Foreground notification displays via `NotificationService` (no duplicate OS banner because `alert: false` on foreground presentation options).
- [ ] Background notification arrives via APNs alert with `category: "chat_messages"` and `thread-id: "channel_<id>"`, showing inline **Reply** and **Mark as read**.
- [ ] Terminated-state notification arrives and tapping opens the correct chat / group / call screen.
- [ ] Silent / background data notification (where applicable) invokes background handler cleanly.
- [ ] Notification permission denied: app does not crash or re-prompt repeatedly.
- [ ] Notification permission granted later in iOS Settings: push notifications resume.
- [ ] Custom / default notification sound plays properly.
- [ ] App uninstall & reinstall: obtains APNs token, registers FID, and syncs after login.
- [ ] Login → logout → switch account: new user receives pushes, previous user does not.
- [ ] TestFlight build (production APNs environment) delivers pushes reliably.
- [ ] App Store / production-signed build (production APNs environment) verified before wide rollout.

---

## Backend & Coexistence Checklist

- [ ] Legacy app build sends `{"fcm_token": "<legacy_token>"}` and continues receiving notifications via HTTP v1 `token`.
- [ ] Updated FID build sends FID and receives notifications via HTTP v1 `fid` (or transition `token` if temporarily configured).
- [ ] Both legacy and FID builds running simultaneously for the same user (multiple devices) both receive notifications.
- [ ] Same user with Android + iOS devices receives data-only payload on Android and APNs alert + `category: "chat_messages"` on iOS.
- [ ] After an upgraded device registers its FID, sending to its old legacy token returns `UNREGISTERED` (HTTP `404`) and backend marks the old row inactive.
- [ ] Invalid / unregistered FID returns `UNREGISTERED` (HTTP `404`) and backend cleans it up without retrying endlessly.
- [ ] Account switching reassigns the `(identifier_type, identifier)` row from User A to User B so User A stops receiving pushes.
- [ ] Failed sync (simulated 503 or offline) retries cleanly and succeeds on recovery; `401` waits for session refresh/login.
- [ ] Production logs contain **no** complete FIDs, legacy FCM tokens, APNs tokens, or auth tokens.

---

## App Upgrade & Rollback Drill

- [ ] Simulate rollback from FID build back to legacy build on a test device: verify whether legacy registration is re-requested and confirm old invalidated tokens are **not** assumed valid.
- [ ] Verify Odoo backend continues handling both identifier types throughout rollout and rollback windows.
