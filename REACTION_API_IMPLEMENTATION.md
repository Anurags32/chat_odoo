# REACTION API IMPLEMENTATION — Virupaksh IT Solution (`nspl_odoo`)

**Date:** 2026-12-13  
**Backend Base URL:** `https://0197-117-204-118-204.ngrok-free.app`  
**Verified Endpoint:** `POST /api/chat/message/reaction`

---

## 1. Live Backend Contract Verification

Before implementation, the live endpoint was probed safely (read-only, unauthenticated):
- **Request:** `POST https://0197-117-204-118-204.ngrok-free.app/api/chat/message/reaction`
- **Observed Response:** `HTTP/2 401`, `Content-Type: application/json`, body:
  ```json
  {"status": "error", "message": "Authorization token missing or invalid."}
  ```
- **Confirmed Auth Mechanism:** REST JSON authenticated via `Authorization: Bearer <token>` (and `Cookie: session_id=<sid>` attached automatically by `AuthInterceptor`).

### Exact Request Contract
```json
{
  "message_id": 125,
  "content": "👍",
  "action": "add"
}
```
Supported actions: `"add"` and `"remove"`. Both `message_id` and `content` are always resolved dynamically from the tapped message and selected emoji — never hardcoded.

---

## 2. Clean Architecture Layers Created

### A. `ReactionService` (`lib/features/chat/data/services/reaction_service.dart`)
- Sends `POST /api/chat/message/reaction` through `DioClient` (preserving `Authorization`, `Cookie`, `ngrok-skip-browser-warning`, and 401 single-flight refresh).
- Rejects invalid IDs (`messageId <= 0`) and blank emojis before issuing network traffic.
- Flexibly parses backend response shapes without making rigid schema assumptions:
  - Aggregated list: `{ "reactions": [{ "content": "👍", "count": 2, "partner_ids": [7, 9], "partner_names": ["Alice", "Bob"] }] }`
  - Per-user row list: `{ "reactions": [{ "content": "❤️", "partner_id": 7, "partner_name": "Alice" }] }`
  - Count map: `{ "reactions": { "👍": 2 } }`
  - Nested inside `data`, `result`, or `message` objects.
  - Plain acknowledgment `{ "status": "success" }` without an inline list (`hasServerReactions == false`) -> retains validated optimistic state and reconciles with Odoo Bus events.
- Handles HTTP `401`, `403`, `404`, `500`, HTML proxy errors, and network timeouts via `ApiErrorHandler`.

### B. `ReactionRepository` (`lib/features/chat/data/repositories/reaction_repository.dart`)
- Exposes typed `addReaction()`, `removeReaction()`, and `toggleReaction()`.
- **In-Flight Duplicate Request Guard:** Tracks active `'$messageId:$emoji'` keys in `_inFlightKeys` so rapid double-taps cannot issue duplicate concurrent `POST` mutations (returns HTTP `409` guard cleanly).
- **Shared Optimistic State Helper:** `ReactionRepository.applyOptimisticToggle()` computes deterministic add/remove state transitions used by both `ChatNotifier` (1-to-1 chat) and `GroupMessagesNotifier` (group chats).
- Exposes Riverpod providers `reactionServiceProvider` and `reactionRepositoryProvider`.

### C. State & Real-Time Synchronization
- **Direct Chat (`lib/features/chat/data/providers/chat_api_provider.dart`)** and **Group Chat (`lib/features/groups/data/providers/group_api_provider.dart`)**:
  1. Applies optimistic add/remove immediately for crisp feedback.
  2. Calls `ReactionRepository.toggleReaction(...)` -> `POST /api/chat/message/reaction`.
  3. If backend returns an authoritative `reactions` snapshot, reconciles the message's `reactionDetails` directly from server data.
  4. If backend fails (401/403/500/timeout), rolls back cleanly to the original message state and surfaces the backend error message.
  5. Subscribes to `OdooBusService.instance.reactionEvents` so reactions from other participants synchronize in real time across devices.

---

## 3. Modern Reusable Reaction UI (`lib/features/chat/presentation/widgets/reaction_widgets.dart`)

- **`ReactionEmojiConstants.quickEmojis`:** Includes all 9 required emojis:
  `👍` `❤️` `😂` `😮` `😢` `🙏` `🔥` `👏` `🎉`
- **`ReactionPickerBar`:** Overflow-safe horizontal emoji picker (verified on 320 px screens), highlighting the current user's active selections with `AnimatedContainer` + `AnimatedScale` and primary accent border.
- **`MessageReactionsRow`:**
  - Displays reaction chips beneath message bubbles with `AnimatedSwitcher` scale transitions.
  - Properly aligned right (`Alignment.centerRight`) for sent messages and left (`Alignment.centerLeft`) for received messages.
  - Highlights chips the current user has selected (`hasReacted(currentPartnerId)`).
  - Prevents duplicate chips via keyed map aggregation.
  - Tap a reaction chip to toggle (add/remove) immediately; long-press to open the **Reactors** bottom sheet displaying who reacted.

---

## 4. Verification Summary

- **Automated Unit & Mocked API Tests (`test/reaction_api_test.dart`, 9 tests):** All **PASS** — verifies `add` (`👍`, `❤️`, multiple emojis), `remove`, invalid message ID, HTTP 401, HTTP 500, connection timeout, duplicate concurrent request guard, and optimistic toggle helper.
- **Notifier Integration Test (`test/odoo_bus_and_chat_flow_test.dart`):** **PASS** — verifies `ChatNotifier.toggleReaction` calls `POST /api/chat/message/reaction` with `action: "add"` then `"remove"`, and rolls back cleanly on backend failure.
- **Responsive Widget Tests (`test/responsive_ui_widget_test.dart`):** **PASS** — verifies all 9 emojis render without overflow on a `320x568` screen and `MessageBubble` renders aligned reaction chips.
- **Live Authenticated Reaction Write Test:** **BLOCKED** (no authenticated user credentials supplied in workspace; Rule 18 prohibits mutating live production DB without approval). Live unauthenticated route verification (`HTTP 401` JSON) **PASS**.
