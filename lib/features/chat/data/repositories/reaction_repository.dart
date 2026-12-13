import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/network/api_response.dart';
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
}

final reactionServiceProvider = Provider<ReactionService>((ref) {
  return ReactionService();
});

final reactionRepositoryProvider = Provider<ReactionRepository>((ref) {
  return ReactionRepository(service: ref.watch(reactionServiceProvider));
});
