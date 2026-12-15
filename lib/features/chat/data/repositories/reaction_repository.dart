import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/network/api_response.dart';
import '../../../../core/network/odoo_bus_service.dart';
import '../../domain/models/channel_model.dart';
import '../services/reaction_service.dart';

/// Repository coordinating message reactions with in-flight duplicate guard
/// and pure optimistic state helpers shared across direct and group chats.
class ReactionRepository {
  final ReactionService _service;
  final Set<String> _inFlightKeys = <String>{};

  ReactionRepository({ReactionService? service})
    : _service = service ?? ReactionService();

  bool isRequestInFlight(int messageId, String emoji) {
    return _inFlightKeys.contains(_key(messageId, emoji));
  }

  String _key(int messageId, String emoji) => '$messageId:${emoji.trim()}';

  Future<ApiResponse<ReactionApiResult>> addReaction({
    required int messageId,
    required String emoji,
  }) {
    return _dispatch(
      messageId: messageId,
      emoji: emoji,
      action: ReactionAction.add,
    );
  }

  Future<ApiResponse<ReactionApiResult>> removeReaction({
    required int messageId,
    required String emoji,
  }) {
    return _dispatch(
      messageId: messageId,
      emoji: emoji,
      action: ReactionAction.remove,
    );
  }

  Future<ApiResponse<ReactionApiResult>> toggleReaction({
    required int messageId,
    required String emoji,
    required bool currentlyReacted,
  }) {
    return _dispatch(
      messageId: messageId,
      emoji: emoji,
      action: currentlyReacted ? ReactionAction.remove : ReactionAction.add,
    );
  }

  Future<ApiResponse<ReactionApiResult>> _dispatch({
    required int messageId,
    required String emoji,
    required ReactionAction action,
  }) async {
    final normalizedEmoji = emoji.trim();
    final key = _key(messageId, normalizedEmoji);

    if (_inFlightKeys.contains(key)) {
      return ApiResponse.error(
        'Reaction update already in progress.',
        statusCode: 409,
      );
    }

    _inFlightKeys.add(key);
    try {
      return await _service.sendReaction(
        messageId: messageId,
        content: normalizedEmoji,
        action: action,
      );
    } finally {
      _inFlightKeys.remove(key);
    }
  }

  /// Apply an optimistic add/remove toggle to a message's reaction map.
  /// Returns the updated [ChatMessageModel] and whether the action was `add` (true) or `remove` (false).
  static ({ChatMessageModel updatedMessage, bool isAdding}) applyOptimisticToggle({
    required ChatMessageModel message,
    required String emoji,
    required int myPartnerId,
    required String myName,
  }) {
    final normalizedEmoji = emoji.trim();
    final details = Map<String, MessageReactionDetail>.from(
      message.reactionDetails,
    );
    // Hydrate from legacy reaction counts if reactionDetails was empty
    if (details.isEmpty && message.reactions.isNotEmpty) {
      message.reactions.forEach((k, v) {
        if (v > 0) {
          details[k] = MessageReactionDetail(emoji: k, count: v);
        }
      });
    }

    final existing = details[normalizedEmoji];
    final alreadyReacted =
        existing != null &&
        myPartnerId != 0 &&
        existing.partnerIds.contains(myPartnerId);
    final isAdding = !alreadyReacted;

    if (isAdding) {
      final ids = List<int>.from(existing?.partnerIds ?? const <int>[]);
      final names = List<String>.from(
        existing?.partnerNames ?? const <String>[],
      );
      if (myPartnerId != 0 && !ids.contains(myPartnerId)) {
        ids.add(myPartnerId);
      }
      if (myName.isNotEmpty && !names.contains(myName)) {
        names.add(myName);
      }
      final nextCount = existing != null
          ? (ids.length > existing.count ? ids.length : existing.count + 1)
          : 1;
      details[normalizedEmoji] = MessageReactionDetail(
        emoji: normalizedEmoji,
        count: nextCount,
        partnerIds: ids,
        partnerNames: names,
      );
    } else {
      final ids = List<int>.from(existing.partnerIds)..remove(myPartnerId);
      final names = List<String>.from(existing.partnerNames)..remove(myName);
      final nextCount = existing.count - 1;
      if (nextCount <= 0) {
        details.remove(normalizedEmoji);
      } else {
        details[normalizedEmoji] = existing.copyWith(
          count: nextCount,
          partnerIds: ids,
          partnerNames: names,
        );
      }
    }

    return (
      updatedMessage: message.copyWith(reactionDetails: details),
      isAdding: isAdding,
    );
  }

  /// Pure, idempotent reducer applying a real-time WebSocket [OdooReactionEvent]
  /// (`message_reaction`, `mail.message/reaction`, or Odoo 18 `mail.message.reaction`)
  /// onto [message] without duplicating counts or overwriting other users' reactions.
  static ChatMessageModel applyRealtimeReactionEvent({
    required ChatMessageModel message,
    required OdooReactionEvent event,
  }) {
    final emoji = event.emoji.trim();
    if (emoji.isEmpty) return message;

    final details = Map<String, MessageReactionDetail>.from(
      message.reactionDetails,
    );
    // Hydrate from legacy count map if reactionDetails was empty
    if (details.isEmpty && message.reactions.isNotEmpty) {
      message.reactions.forEach((k, v) {
        if (v > 0) {
          details[k] = MessageReactionDetail(emoji: k, count: v);
        }
      });
    }

    final existing = details[emoji];

    // Case A: Authoritative Odoo 18 Store snapshot carrying full `partnerIds`
    if (event.partnerIds.isNotEmpty &&
        event.partnerId == null &&
        !event.isRemove) {
      final count = (event.count != null && event.count! >= event.partnerIds.length)
          ? event.count!
          : event.partnerIds.length;
      if (count <= 0) {
        details.remove(emoji);
      } else {
        details[emoji] = MessageReactionDetail(
          emoji: emoji,
          count: count,
          partnerIds: List<int>.from(event.partnerIds),
          partnerNames: List<String>.from(event.partnerNames),
        );
      }
      return message.copyWith(reactionDetails: details);
    }

    // Case B: Remove reaction (`action == "remove"` or explicit count == 0)
    if (event.isRemove || (event.count != null && event.count! <= 0)) {
      if (existing == null) return message;

      if (event.count != null && event.count! <= 0 && event.partnerId == null) {
        details.remove(emoji);
        return message.copyWith(reactionDetails: details);
      }

      final pIds = List<int>.from(existing.partnerIds);
      final pNames = List<String>.from(existing.partnerNames);

      if (event.partnerId != null && event.partnerId! > 0) {
        // Idempotent guard: only skip if we already hold a complete reactor list
        // for `existing.count` AND this partner was already removed (e.g. optimistic
        // toggle + WS echo), AND the server didn't report a lower authoritative count.
        final hasCompletePartnerList =
            pIds.isNotEmpty && pIds.length >= existing.count;
        final serverCountLower =
            event.count != null && event.count! < existing.count;
        if (hasCompletePartnerList &&
            !pIds.contains(event.partnerId!) &&
            !serverCountLower) {
          return message;
        }
        pIds.remove(event.partnerId!);
        if (event.partnerName != null && event.partnerName!.isNotEmpty) {
          pNames.remove(event.partnerName!);
        }
      }

      final computedCount = event.count != null
          ? event.count!
          : (existing.count - 1).clamp(0, 9999);
      final nextCount =
          pIds.isNotEmpty && computedCount < pIds.length
              ? pIds.length
              : computedCount;

      if (nextCount <= 0) {
        details.remove(emoji);
      } else {
        details[emoji] = existing.copyWith(
          count: nextCount,
          partnerIds: pIds,
          partnerNames: pNames,
        );
      }
      return message.copyWith(reactionDetails: details);
    }

    // Case C: Add reaction (`action == "add"`)
    final pIds = List<int>.from(existing?.partnerIds ?? const <int>[]);
    final pNames = List<String>.from(existing?.partnerNames ?? const <String>[]);

    var partnerAdded = false;
    if (event.partnerId != null && event.partnerId! > 0) {
      if (pIds.contains(event.partnerId!)) {
        // Idempotent guard: partner already reacted (e.g. optimistic update
        // followed by WebSocket echo) — update name/count if richer, never double-count!
        if (event.partnerName != null &&
            event.partnerName!.isNotEmpty &&
            !pNames.contains(event.partnerName!)) {
          pNames.add(event.partnerName!);
        }
        final reconciledCount =
            (event.count != null && event.count! >= pIds.length)
                ? event.count!
                : (existing!.count >= pIds.length
                      ? existing.count
                      : pIds.length);
        details[emoji] = existing!.copyWith(
          count: reconciledCount,
          partnerIds: pIds,
          partnerNames: pNames,
        );
        return message.copyWith(reactionDetails: details);
      }
      pIds.add(event.partnerId!);
      partnerAdded = true;
      if (event.partnerName != null &&
          event.partnerName!.isNotEmpty &&
          !pNames.contains(event.partnerName!)) {
        pNames.add(event.partnerName!);
      }
    } else if (event.partnerIds.isNotEmpty) {
      for (final pid in event.partnerIds) {
        if (!pIds.contains(pid)) {
          pIds.add(pid);
          partnerAdded = true;
        }
      }
      for (final name in event.partnerNames) {
        if (name.isNotEmpty && !pNames.contains(name)) {
          pNames.add(name);
        }
      }
    }

    final baseCount = existing?.count ?? 0;
    final nextCount = event.count != null
        ? (event.count! >= pIds.length ? event.count! : pIds.length)
        : (partnerAdded
              ? (baseCount + 1 >= pIds.length ? baseCount + 1 : pIds.length)
              : (baseCount + 1));

    details[emoji] = MessageReactionDetail(
      emoji: emoji,
      count: nextCount,
      partnerIds: pIds,
      partnerNames: pNames,
    );
    return message.copyWith(reactionDetails: details);
  }
}

final reactionServiceProvider = Provider<ReactionService>((ref) {
  return ReactionService();
});

final reactionRepositoryProvider = Provider<ReactionRepository>((ref) {
  return ReactionRepository(service: ref.watch(reactionServiceProvider));
});
