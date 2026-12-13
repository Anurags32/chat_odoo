# MEDIA & DOCUMENT VIEWING IMPLEMENTATION — Virupaksh IT Solution (`nspl_odoo`)

**Date:** 2026-12-13  
**Primary URL Pattern:** `{BASE_URL}/web/content/{att.id}?access_token={token}`  
**Default Base URL:** `https://0197-117-204-118-204.ngrok-free.app`

---

## 1. Centralized URL Construction (`lib/core/network/attachment_url_builder.dart`)

All attachment viewing and download URLs flow through a single centralized builder (`AttachmentUrlBuilder`), avoiding duplicated URL assembly across widgets:

```dart
AttachmentUrlBuilder.buildAttachmentUrl(
  attachmentId: attachmentId,
  accessToken: accessToken,
)
// => https://0197-117-204-118-204.ngrok-free.app/web/content/{att.id}?access_token={encodedToken}
```

### Resolution Priority (`AttachmentUrlBuilder.resolveAttachmentUrl`)
1. **Per-attachment `access_token`:** Reads `access_token`, `accessToken`, or `token` from the Odoo attachment JSON (or extracts `?access_token=...` if embedded inside `url`/`download_url`).
2. **Active auth access token fallback:** When an attachment object has a valid `id > 0` without a per-attachment token, supplies the valid session access token retrieved from `FlutterSecureStorage` (never the user's login password) to construct `{BASE_URL}/web/content/{att.id}?access_token={token}`.
3. **Session-cookie fallback:** `AttachmentService` attaches `Authorization: Bearer` and `Cookie: session_id` headers via `DioClient` and, if a fallback-token query returns HTTP `401`/`403`/`404` on standard Odoo `ir.attachment` endpoints, automatically retries once against session-authenticated `{BASE_URL}/web/content/{att.id}` so both custom token-checked routes and standard Odoo binary controllers succeed transparently.

---

## 2. Attachment Model & Security (`lib/features/chat/domain/models/channel_model.dart`)

`MessageAttachment` parses actual Odoo & custom REST fields dynamically:
- `id` (`int?`) — Odoo `ir.attachment` ID
- `filename` (`filename` or `name`)
- `mimetype` (`mimetype` or `content_type`)
- `fileSize` (`file_size` or `size`)
- `accessToken` (`access_token`, `accessToken`, `token`, or extracted from URL)
- `downloadUrl` (`download_url`) & `url` (`url`)
- `messageId` (`message_id` or `res_id`)
- `durationSeconds` (`duration_seconds` or `duration`) -> `formattedDuration` (`MM:SS`)

### Security Safeguards
- **Never Persist Access Tokens in Plaintext Cache:** `MessageAttachment.toJson()` strips `access_token` and query strings before writing message history to `SharedPreferences`.
- **Zero Token Leakage in Logs:** `AttachmentUrlBuilder.redactAccessToken()` masks `access_token=...` -> `access_token=***` inside `AuthInterceptor`, `DioClient` (`PrettyDioLogger`), and `AttachmentService`.
- **Path Traversal & Collision Prevention:** `AttachmentService.sanitizeFilename()` strips path separators (`../`, `/`, `\`), replaces unsafe characters, and prefixes `<attachmentId>_<safeName>` inside an isolated `chat_attachments/` temp directory.
- **Corrupted HTML-Redirect Guard:** Rejects HTTP 200 `text/html` / `<!DOCTYPE html>` login redirects so expired tokens never save corrupt files as PDFs/images.
- **Logout Cleanup:** `AuthApiService.logout()` invokes `AttachmentService.instance.clearCachedAttachments()`, wiping both the 60-item LRU image memory cache and all cached temp files on disk.

---

## 3. Media & Document Viewer Capabilities

### A. Images (`ImageBubbleWidget` & `FullScreenImageViewer`)
- Supports JPEG, JPG, PNG, WEBP, GIF, BMP, HEIC.
- Works for both sent (local path / base64 / server ID) and received (`/web/content/{id}?access_token={token}`) attachments.
- In-bubble loading spinner, upload progress overlay, and tap-to-reload error placeholder.
- Full-screen viewer: pinch-to-zoom (`0.8x`–`5.0x`), **focal-point double-tap zoom**, pan, download with progress + Open action, native Share (`share_plus`), Retry on error, and safe Back button.

### B. Videos (`VideoBubbleWidget` & `InAppVideoPlayerScreen`)
- Supports gallery pick & camera video recording in `ChatInput` (25 MB upload limit guard).
- Displays video format badge (`MP4`/`MOV`/etc.), duration badge (`MM:SS` when available), file size, upload progress, and play button.
- Full-screen in-app `video_player` playback with download progress, scrubbing progress bar, play/pause, mute toggle, landscape fullscreen rotation, native Share, Retry, and Open External fallback for unsupported codecs.

### C. Documents (`DocumentBubbleWidget` & `AttachmentService`)
- Supports **PDF, DOC, DOCX, XLS, XLSX, PPT, PPTX, TXT, CSV, ZIP**.
- Displays color-coded file icon, filename, extension pill, file size, live upload/download progress bar, Ready/Error status, Cancel Download button, inline Retry icon on failure, and native Share button.
- Atomic `.part` download writes prevent partial corrupt cache files.
- Surfaces clear errors for expired/unauthorized tokens (`401`/`403`), deleted/missing attachments (`404`), and unsupported viewer apps (with direct Share / Open-with fallback).

### D. Audio / Voice Messages (`VoiceService`, `AudioPlaybackCoordinator`, `VoiceNoteBubbleWidget`)
- Pre-send inline voice preview bar (play/pause/discard/send) in `ChatInput`.
- Single-active-player `AudioPlaybackCoordinator` prevents overlapping playback, preserves pause/resume position, supports waveform scrubbing, and downloads remote voice attachments via `AttachmentService` (`{BASE_URL}/web/content/{att.id}?access_token={token}`).

### E. Upload Progress, Cancellation & Retry
- Both `ChatNotifier` and `GroupMessagesNotifier` track per-upload `CancelToken`s (`cancelUpload(tempId)`) and surface an inline **Cancel upload** control while uploading and **Failed — Tap to retry** if cancelled or interrupted by network loss.

---

## 4. Verification Summary

- **Automated Unit & Mocked Binary Tests (`test/media_attachment_url_test.dart`, 7 tests + `test/core_utils_and_error_handler_test.dart`):** **PASS** — verifies exact `{BASE_URL}/web/content/{att.id}?access_token={token}` encoding, token extraction, cache stripping, log redaction, binary image fetch, HTML corruption rejection, and HTTP 401/404 handling.
- **Native Plugin Builds (`video_player`, `share_plus`, `open_filex`, `file_picker`, `image_picker`, `record`, `audioplayers`):** **PASS** on both Android APK and iOS `.app`.
- **Live Authenticated Upload/Download on Physical Device:** **BLOCKED** pending authenticated test account credentials & physical device connection.
