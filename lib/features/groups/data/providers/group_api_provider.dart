import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/network/odoo_bus_service.dart';
import '../../../../core/storage/storage_service.dart';
import '../../../chat/data/repositories/reaction_repository.dart';
import '../../../chat/data/services/odoo_discuss_service.dart';
import '../../../chat/domain/models/channel_model.dart';
import '../../domain/models/group_model.dart';
import '../services/group_api_service.dart';

final groupApiServiceProvider = Provider<GroupApiService>((ref) {
  return GroupApiService();
});

class GroupState {
  final List<GroupModel> groups;
  final bool isLoading;
  final bool isCreating;
  final String? error;

  GroupState({
    this.groups = const [],
    this.isLoading = false,
    this.isCreating = false,
    this.error,
  });

  GroupState copyWith({
    List<GroupModel>? groups,
    bool? isLoading,
    bool? isCreating,
    String? error,
  }) {
    return GroupState(
      groups: groups ?? this.groups,
      isLoading: isLoading ?? this.isLoading,
      isCreating: isCreating ?? this.isCreating,
      error: error,
    );
  }
}

class GroupMessagesState {
  final List<ChatMessageModel> messages;
  final bool isLoading;
  final bool isLoadingMore;
  final bool hasMoreHistory;
  final bool isSending;
  final List<String> typingNames;
  final String? error;
  final int? currentGroupId;

  GroupMessagesState({
    this.messages = const [],
    this.isLoading = false,
    this.isLoadingMore = false,
    this.hasMoreHistory = true,
    this.isSending = false,
    this.typingNames = const [],
    this.error,
    this.currentGroupId,
  });

  List<ChatMessageModel> get pinnedMessages =>
      messages.where((m) => m.isPinned && !m.isDeleted).toList();

  GroupMessagesState copyWith({
    List<ChatMessageModel>? messages,
    bool? isLoading,
    bool? isLoadingMore,
    bool? hasMoreHistory,
    bool? isSending,
    List<String>? typingNames,
    String? error,
    int? currentGroupId,
  }) {
    return GroupMessagesState(
      messages: messages ?? this.messages,
      isLoading: isLoading ?? this.isLoading,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      hasMoreHistory: hasMoreHistory ?? this.hasMoreHistory,
      isSending: isSending ?? this.isSending,
      typingNames: typingNames ?? this.typingNames,
      error: error,
      currentGroupId: currentGroupId ?? this.currentGroupId,
    );
  }
}

class GroupNotifier extends StateNotifier<GroupState> {
  final GroupApiService _groupApiService;
  final OdooDiscussService _discussService;

  GroupNotifier(
    this._groupApiService, {
    OdooDiscussService? discussService,
  }) : _discussService = discussService ?? OdooDiscussService(),
       super(GroupState());

  Future<void> fetchAllGroups() async {
    state = state.copyWith(isLoading: state.groups.isEmpty, error: null);

    final response = await _groupApiService.getAllGroups();

    if (response.success && response.data != null) {
      final groups = response.data!.groups;
      // Subscribe shared Odoo Bus to all groups for live chat-list updates
      for (final g in groups) {
        OdooBusService.instance.subscribeDiscussChannel(g.channelId);
      }
      state = state.copyWith(groups: groups, isLoading: false, error: null);
    } else {
      state = state.copyWith(isLoading: false, error: response.message);
    }
  }

  Future<GroupModel?> createGroup({
    required String groupName,
    required List<int> partnerIds,
    String? description,
  }) async {
    state = state.copyWith(isCreating: true, error: null);

    final response = await _groupApiService.createGroup(
      groupName: groupName,
      partnerIds: partnerIds,
      description: description,
    );

    if (response.success && response.data != null) {
      final newGroup = response.data!.group;
      OdooBusService.instance.subscribeDiscussChannel(newGroup.channelId);
      state = state.copyWith(
        groups: [newGroup, ...state.groups],
        isCreating: false,
      );
      return newGroup;
    } else {
      state = state.copyWith(isCreating: false, error: response.message);
      return null;
    }
  }

  Future<bool> addMembers({
    required int channelId,
    required List<int> partnerIds,
  }) async {
    if (partnerIds.isEmpty) return false;
    final res = await _discussService.addGroupMembers(
      channelId: channelId,
      partnerIds: partnerIds,
    );
    if (res.success) {
      await fetchAllGroups();
      return true;
    }
    state = state.copyWith(error: res.message);
    return false;
  }

  void updateGroupLastMessage({
    required int channelId,
    required int messageId,
    required String body,
    required DateTime date,
    required int authorId,
    required String authorName,
    bool incrementUnread = false,
  }) {
    final idx = state.groups.indexWhere((g) => g.channelId == channelId);
    if (idx == -1) return;
    final existing = state.groups[idx];
    final updated = List<GroupModel>.from(state.groups);
    updated[idx] = existing.copyWith(
      lastMessageInfo: GroupLastMessage(
        id: messageId,
        body: body,
        date: date,
        authorId: authorId,
        authorName: authorName,
      ),
      unreadCount: incrementUnread
          ? existing.unreadCount + 1
          : existing.unreadCount,
    );
    state = state.copyWith(groups: updated);
  }

  void clearGroupUnread(int channelId) {
    final idx = state.groups.indexWhere((g) => g.channelId == channelId);
    if (idx == -1 || state.groups[idx].unreadCount == 0) return;
    final updated = List<GroupModel>.from(state.groups);
    updated[idx] = updated[idx].copyWith(unreadCount: 0);
    state = state.copyWith(groups: updated);
  }

  void addGroup(GroupModel group) {
    state = state.copyWith(groups: [...state.groups, group]);
  }

  void updateGroup(GroupModel updatedGroup) {
    state = state.copyWith(
      groups: state.groups.map((group) {
        return group.channelId == updatedGroup.channelId ? updatedGroup : group;
      }).toList(),
    );
  }

  Future<bool> leaveGroup(int channelId) async {
    state = state.copyWith(isLoading: true, error: null);

    final response = await _groupApiService.leaveGroup(channelId: channelId);

    if (response.success) {
      OdooBusService.instance.removeChannel('discuss.channel_$channelId');
      OdooBusService.instance.removeChannel('channel_$channelId');
      state = state.copyWith(
        groups: state.groups
            .where((group) => group.channelId != channelId)
            .toList(),
        isLoading: false,
      );
      return true;
    } else {
      state = state.copyWith(isLoading: false, error: response.message);
      return false;
    }
  }
}

/// Real-time Group Messages Notifier connected to Odoo 18 Bus and Discuss routes.
class GroupMessagesNotifier extends StateNotifier<GroupMessagesState> {
  final GroupApiService _groupApiService;
  final OdooDiscussService _discussService;
  final ReactionRepository _reactionRepository;
  final StorageService _storage;

  StreamSubscription<OdooBusMessageEvent>? _msgSub;
  StreamSubscription<OdooTypingEvent>? _typingSub;
  StreamSubscription<OdooReactionEvent>? _reactionSub;
  StreamSubscription<OdooMessageUpdateEvent>? _updateSub;
  final Map<int, CancelToken> _activeUploadTokens = {};
  final Map<int, String> _activeTypers = {};
  final Map<int, Timer> _typerTimers = {};
  Timer? _outgoingTypingDebounce;
  bool _isCurrentlyTypingOut = false;
  int? _myPartnerId;
  String? _myName;

  GroupMessagesNotifier(
    this._groupApiService, {
    OdooDiscussService? discussService,
    ReactionRepository? reactionRepository,
    StorageService? storage,
  }) : _discussService = discussService ?? OdooDiscussService(),
       _reactionRepository = reactionRepository ?? ReactionRepository(),
       _storage = storage ?? StorageService.instance,
       super(GroupMessagesState()) {
    _hydrateIdentity();
    _subscribeBus();
  }

  Future<void> _hydrateIdentity() async {
    _myPartnerId = await _storage.getPartnerId();
    _myName = await _storage.getUserName();
  }

  void _subscribeBus() {
    final bus = OdooBusService.instance;

    _msgSub?.cancel();
    _msgSub = bus.incomingMessages.listen((event) {
      if (!mounted) return;
      if (state.currentGroupId == null ||
          event.channelId != state.currentGroupId) {
        return;
      }
      final isMe =
          event.message.isMe ??
          (_myPartnerId != null &&
              _myPartnerId! > 0 &&
              event.message.author.id == _myPartnerId);
      addIncomingMessage(event.message.copyWith(isMe: isMe));
      if (!isMe && event.message.id > 0) {
        unawaited(
          _discussService.markAsRead(
            channelId: event.channelId,
            lastMessageId: event.message.id,
          ),
        );
      }
    });

    _typingSub?.cancel();
    _typingSub = bus.typingEvents.listen((event) {
      if (!mounted) return;
      if (state.currentGroupId == null ||
          event.channelId != state.currentGroupId) {
        return;
      }
      if (_myPartnerId != null && event.partnerId == _myPartnerId) return;

      _typerTimers[event.partnerId]?.cancel();
      if (event.isTyping) {
        _activeTypers[event.partnerId] = event.partnerName;
        _typerTimers[event.partnerId] = Timer(const Duration(seconds: 5), () {
          _activeTypers.remove(event.partnerId);
          if (mounted) {
            state = state.copyWith(typingNames: _activeTypers.values.toList());
          }
        });
      } else {
        _activeTypers.remove(event.partnerId);
      }
      state = state.copyWith(typingNames: _activeTypers.values.toList());
    });

    _reactionSub?.cancel();
    _reactionSub = bus.reactionEvents.listen((event) {
      if (!mounted) return;
      _applyBusReaction(event);
    });

    _updateSub?.cancel();
    _updateSub = bus.messageUpdateEvents.listen((event) {
      if (!mounted) return;
      _updateMessageById(
        event.messageId,
        (m) => m.copyWith(
          body: event.newBody ?? m.body,
          isDeleted: event.isDeleted ?? m.isDeleted,
          isPinned: event.isPinned ?? m.isPinned,
          isStarred: event.isStarred ?? m.isStarred,
          isEdited: (event.newBody != null && event.newBody!.isNotEmpty)
              ? true
              : m.isEdited,
        ),
      );
    });
  }

  Future<void> loadMessages(int channelId) async {
    await _hydrateIdentity();

    // Instant offline cache hydration
    final cached = await _storage.getCachedGroupMessages(channelId);
    if (cached != null && cached.isNotEmpty) {
      final cachedMsgs = cached
          .whereType<Map>()
          .map((m) => ChatMessageModel.fromJson(m.cast<String, dynamic>()))
          .toList();
      if (mounted) {
        state = state.copyWith(
          currentGroupId: channelId,
          messages: _sortMessages(cachedMsgs),
        );
      }
    }

    if (mounted) {
      state = state.copyWith(
        isLoading: state.messages.isEmpty,
        error: null,
        currentGroupId: channelId,
        hasMoreHistory: true,
      );
    }

    OdooBusService.instance.subscribeDiscussChannel(channelId);

    final response = await _groupApiService.getGroupMessages(
      channelId: channelId,
    );

    if (!mounted) return;

    if (response.success && response.data != null) {
      final msgs = _sortMessages(
        response.data!.messages
            .map((m) => m.toChatMessageModel(channelId: channelId))
            .toList(),
      );
      final clearedBefore = await _storage.getChannelClearedBeforeId(channelId);
      final visible = clearedBefore > 0
          ? msgs.where((m) => m.id <= 0 || m.id > clearedBefore).toList()
          : msgs;
      state = state.copyWith(
        messages: visible,
        isLoading: false,
        hasMoreHistory: visible.length >= 20,
        error: null,
      );

      if (msgs.isNotEmpty && msgs.last.id > 0) {
        unawaited(
          _discussService.markAsRead(
            channelId: channelId,
            lastMessageId: msgs.last.id,
          ),
        );
      }
      await _storage.cacheGroupMessages(
        channelId,
        msgs.map((m) => m.toJson()).toList(),
      );
    } else {
      state = state.copyWith(
        isLoading: false,
        error: state.messages.isNotEmpty ? null : response.message,
      );
    }
  }

  Future<void> loadOlderMessages() async {
    final channelId = state.currentGroupId;
    if (channelId == null ||
        state.isLoadingMore ||
        !state.hasMoreHistory ||
        state.messages.isEmpty) {
      return;
    }

    final positiveIds = state.messages
        .where((m) => m.id > 0)
        .map((m) => m.id)
        .toList();
    if (positiveIds.isEmpty) return;
    positiveIds.sort();

    state = state.copyWith(isLoadingMore: true);
    final res = await _discussService.fetchOlderMessages(
      channelId: channelId,
      beforeMessageId: positiveIds.first,
      limit: 30,
    );

    if (!mounted) return;

    if (res.success && res.data != null) {
      final fetched = res.data!;
      if (fetched.isEmpty) {
        state = state.copyWith(isLoadingMore: false, hasMoreHistory: false);
        return;
      }
      final existing = state.messages.map((m) => m.id).toSet();
      final older = fetched
          .where((m) => !existing.contains(m.id))
          .map(
            (m) => m.copyWith(
              isMe:
                  m.isMe ??
                  (_myPartnerId != null &&
                      _myPartnerId! > 0 &&
                      m.author.id == _myPartnerId),
            ),
          )
          .toList();
      state = state.copyWith(
        isLoadingMore: false,
        hasMoreHistory: fetched.length >= 30,
        messages: _sortMessages([...older, ...state.messages]),
      );
    } else {
      state = state.copyWith(isLoadingMore: false, hasMoreHistory: false);
    }
  }

  void addIncomingMessage(ChatMessageModel msg) {
    final existingIdx = state.messages.indexWhere((m) => m.id == msg.id);
    if (existingIdx != -1) return;

    final optimisticIdx = state.messages.indexWhere(
      (m) =>
          m.id < 0 &&
          m.isMe == true &&
          m.cleanBody == msg.cleanBody &&
          m.attachments.length == msg.attachments.length,
    );

    List<ChatMessageModel> updated;
    if (optimisticIdx != -1) {
      final opt = state.messages[optimisticIdx];
      updated = List<ChatMessageModel>.from(state.messages);
      updated[optimisticIdx] = msg.copyWith(
        isMe: true,
        deliveryStatus: 'sent',
        replyToText: msg.replyToText ?? opt.replyToText,
        replyToAuthor: msg.replyToAuthor ?? opt.replyToAuthor,
        replyToId: msg.replyToId ?? opt.replyToId,
        attachments: msg.attachments.isNotEmpty
            ? msg.attachments
            : opt.attachments,
        clearUploadProgress: true,
      );
    } else {
      updated = [...state.messages, msg];
    }

    updated = _sortMessages(updated);
    state = state.copyWith(messages: updated);

    if (state.currentGroupId != null) {
      unawaited(
        _storage.cacheGroupMessages(
          state.currentGroupId!,
          updated.map((m) => m.toJson()).toList(),
        ),
      );
    }
  }

  void onUserTypingChanged(bool hasText) {
    final chId = state.currentGroupId;
    if (chId == null || chId <= 0) return;

    if (hasText && !_isCurrentlyTypingOut) {
      _isCurrentlyTypingOut = true;
      unawaited(_discussService.notifyTyping(channelId: chId, isTyping: true));
    }

    _outgoingTypingDebounce?.cancel();
    if (hasText) {
      _outgoingTypingDebounce = Timer(const Duration(seconds: 4), () {
        if (_isCurrentlyTypingOut && state.currentGroupId != null) {
          _isCurrentlyTypingOut = false;
          unawaited(
            _discussService.notifyTyping(
              channelId: state.currentGroupId!,
              isTyping: false,
            ),
          );
        }
      });
    } else if (_isCurrentlyTypingOut) {
      _isCurrentlyTypingOut = false;
      unawaited(_discussService.notifyTyping(channelId: chId, isTyping: false));
    }
  }

  /// Optimistically send a group message without reloading entire message history.
  Future<bool> sendMessage({
    required int channelId,
    required String body,
    List<MessageAttachment>? attachments,
    String? replyToText,
    String? replyToAuthor,
    int? replyToId,
    bool isForwarded = false,
  }) async {
    onUserTypingChanged(false);

    final tempId = -DateTime.now().microsecondsSinceEpoch;
    final optimistic = ChatMessageModel(
      id: tempId,
      body: body,
      date: DateTime.now().toUtc().toIso8601String(),
      channelId: channelId,
      author: MessageAuthor(id: _myPartnerId ?? 0, name: _myName ?? 'You'),
      isMe: true,
      attachments: attachments ?? const [],
      replyToText: replyToText,
      replyToAuthor: replyToAuthor,
      replyToId: replyToId,
      isForwarded: isForwarded,
      deliveryStatus: 'sending',
      uploadProgress: (attachments != null && attachments.isNotEmpty)
          ? 0.05
          : null,
    );

    state = state.copyWith(
      isSending: true,
      messages: [...state.messages, optimistic],
      error: null,
    );

    final cancelToken = CancelToken();
    _activeUploadTokens[tempId] = cancelToken;

    final response = await _groupApiService.sendGroupMessage(
      channelId: channelId,
      body: body,
      attachments: attachments,
      parentId: replyToId,
      cancelToken: cancelToken,
      onSendProgress: (sent, total) {
        if (!mounted || total <= 0) return;
        _updateMessageById(
          tempId,
          (m) => m.copyWith(uploadProgress: (sent / total).clamp(0.05, 0.99)),
        );
      },
    );
    _activeUploadTokens.remove(tempId);

    if (!mounted) return response.success;

    if (response.success && response.data != null) {
      final serverId = response.data!.messageId;
      final serverMsg = response.data!.message;
      final list = List<ChatMessageModel>.from(state.messages);
      final tempIdx = list.indexWhere((m) => m.id == tempId);
      final wsIdx = serverId > 0
          ? list.indexWhere((m) => m.id == serverId)
          : -1;

      if (wsIdx != -1 && tempIdx != -1) {
        list[wsIdx] = list[wsIdx].copyWith(
          isMe: true,
          deliveryStatus: 'sent',
          replyToText: list[wsIdx].replyToText ?? replyToText,
          replyToAuthor: list[wsIdx].replyToAuthor ?? replyToAuthor,
          replyToId: list[wsIdx].replyToId ?? replyToId,
          isForwarded: isForwarded,
          clearUploadProgress: true,
        );
        list.removeAt(tempIdx);
      } else {
        final finalized = serverMsg != null
            ? serverMsg.copyWith(
                isMe: true,
                deliveryStatus: 'sent',
                attachments: serverMsg.attachments.isNotEmpty
                    ? serverMsg.attachments
                    : (attachments ?? const []),
                replyToText: serverMsg.replyToText ?? replyToText,
                replyToAuthor: serverMsg.replyToAuthor ?? replyToAuthor,
                replyToId: serverMsg.replyToId ?? replyToId,
                isForwarded: isForwarded,
                clearUploadProgress: true,
              )
            : optimistic.copyWith(
                id: serverId > 0 ? serverId : DateTime.now().millisecondsSinceEpoch,
                deliveryStatus: 'sent',
                clearUploadProgress: true,
              );
        if (tempIdx != -1) {
          list[tempIdx] = finalized;
        } else if (!list.any((m) => m.id == finalized.id)) {
          list.add(finalized);
        }
      }

      final sorted = _sortMessages(list);
      state = state.copyWith(isSending: false, messages: sorted, error: null);
      await _storage.cacheGroupMessages(
        channelId,
        sorted.map((m) => m.toJson()).toList(),
      );
      return true;
    } else {
      _updateMessageById(
        tempId,
        (m) => m.copyWith(deliveryStatus: 'failed', clearUploadProgress: true),
      );
      state = state.copyWith(isSending: false, error: response.message);
      return false;
    }
  }

  void cancelUpload(int tempId) {
    final token = _activeUploadTokens.remove(tempId);
    if (token != null && !token.isCancelled) {
      token.cancel('Upload cancelled by user');
    }
    _updateMessageById(
      tempId,
      (m) => m.copyWith(deliveryStatus: 'failed', clearUploadProgress: true),
    );
    state = state.copyWith(isSending: false, error: 'Upload cancelled.');
  }

  Future<void> clearChatHistoryLocally() async {
    final channelId = state.currentGroupId;
    if (channelId == null) return;
    final maxId = state.messages
        .where((m) => m.id > 0)
        .fold<int>(0, (prev, m) => m.id > prev ? m.id : prev);
    if (maxId > 0) {
      await _storage.setChannelClearedBeforeId(channelId, maxId);
    }
    await _storage.clearCachedGroupMessages(channelId);
    if (mounted) {
      state = state.copyWith(messages: const [], hasMoreHistory: false);
    }
  }

  Future<bool> retryFailedMessage(int tempId) async {
    final channelId = state.currentGroupId;
    if (channelId == null) return false;
    final idx = state.messages.indexWhere((m) => m.id == tempId);
    if (idx == -1) return false;
    final failed = state.messages[idx];
    final pruned = List<ChatMessageModel>.from(state.messages)..removeAt(idx);
    state = state.copyWith(messages: pruned);
    return sendMessage(
      channelId: channelId,
      body: failed.body,
      attachments: failed.attachments.isNotEmpty ? failed.attachments : null,
      replyToText: failed.replyToText,
      replyToAuthor: failed.replyToAuthor,
      replyToId: failed.replyToId,
      isForwarded: failed.isForwarded,
    );
  }

  Future<bool> toggleReaction(int messageId, String emoji) async {
    final idx = state.messages.indexWhere((m) => m.id == messageId);
    if (idx == -1) return false;
    if (_reactionRepository.isRequestInFlight(messageId, emoji)) {
      return false;
    }

    final original = state.messages[idx];
    final myId = _myPartnerId ?? -1;
    final myName = _myName ?? 'You';

    final toggled = ReactionRepository.applyOptimisticToggle(
      message: original,
      emoji: emoji,
      myPartnerId: myId,
      myName: myName,
    );

    _updateMessageById(messageId, (_) => toggled.updatedMessage);

    if (messageId > 0) {
      final res = await _reactionRepository.toggleReaction(
        messageId: messageId,
        emoji: emoji,
        currentlyReacted: !toggled.isAdding,
      );
      if (!mounted) return res.success;
      if (!res.success) {
        _updateMessageById(messageId, (_) => original);
        state = state.copyWith(
          error: res.message ?? 'Could not update reaction',
        );
        return false;
      }
      final serverReactions = res.data?.serverReactions;
      if (serverReactions != null) {
        _updateMessageById(
          messageId,
          (m) => m.copyWith(reactionDetails: serverReactions),
        );
      }
    }

    if (state.currentGroupId != null) {
      unawaited(
        _storage.cacheGroupMessages(
          state.currentGroupId!,
          state.messages.map((m) => m.toJson()).toList(),
        ),
      );
    }
    return true;
  }

  Future<bool> editMessage(int messageId, String newBody) async {
    final trimmed = newBody.trim();
    if (trimmed.isEmpty || messageId <= 0) return false;
    final idx = state.messages.indexWhere((m) => m.id == messageId);
    if (idx == -1) return false;
    final original = state.messages[idx];

    _updateMessageById(
      messageId,
      (m) => m.copyWith(body: trimmed, isEdited: true),
    );
    final res = await _discussService.updateMessageContent(
      messageId: messageId,
      newBody: trimmed,
    );
    if (!res.success && mounted) {
      _updateMessageById(messageId, (_) => original);
      state = state.copyWith(error: res.message);
      return false;
    }
    return true;
  }

  Future<bool> deleteMessage(int messageId) async {
    final idx = state.messages.indexWhere((m) => m.id == messageId);
    if (idx == -1) return false;
    final originalList = state.messages;

    if (messageId < 0) {
      state = state.copyWith(
        messages: state.messages.where((m) => m.id != messageId).toList(),
      );
      return true;
    }

    _updateMessageById(
      messageId,
      (m) => m.copyWith(body: '', attachments: const [], isDeleted: true),
    );
    final res = await _discussService.updateMessageContent(
      messageId: messageId,
      newBody: '',
    );
    if (!res.success && mounted) {
      state = state.copyWith(messages: originalList, error: res.message);
      return false;
    }
    return true;
  }

  Future<bool> togglePinMessage(int messageId) async {
    final channelId = state.currentGroupId;
    if (channelId == null || messageId <= 0) return false;
    final idx = state.messages.indexWhere((m) => m.id == messageId);
    if (idx == -1) return false;
    final original = state.messages[idx];
    final nextPinned = !original.isPinned;

    _updateMessageById(messageId, (m) => m.copyWith(isPinned: nextPinned));
    final res = await _discussService.setMessagePin(
      channelId: channelId,
      messageId: messageId,
      pinned: nextPinned,
    );
    if (!res.success && mounted) {
      _updateMessageById(messageId, (_) => original);
      state = state.copyWith(error: res.message);
      return false;
    }
    return true;
  }

  Future<bool> toggleStarMessage(int messageId) async {
    if (messageId <= 0) return false;
    final idx = state.messages.indexWhere((m) => m.id == messageId);
    if (idx == -1) return false;
    final original = state.messages[idx];
    _updateMessageById(
      messageId,
      (m) => m.copyWith(isStarred: !original.isStarred),
    );
    final res = await _discussService.toggleMessageStar(messageId: messageId);
    if (!res.success && mounted) {
      _updateMessageById(messageId, (_) => original);
      state = state.copyWith(error: res.message);
      return false;
    }
    return true;
  }

  void _applyBusReaction(OdooReactionEvent event) {
    final idx = state.messages.indexWhere((m) => m.id == event.messageId);
    if (idx == -1) return;
    final m = state.messages[idx];
    final details = Map<String, MessageReactionDetail>.from(m.reactionDetails);
    if (event.isRemove || (event.count != null && event.count! <= 0)) {
      details.remove(event.emoji);
    } else {
      final cur = details[event.emoji];
      details[event.emoji] = MessageReactionDetail(
        emoji: event.emoji,
        count: event.count ?? ((cur?.count ?? 0) + 1),
        partnerIds: cur?.partnerIds ?? const [],
        partnerNames: cur?.partnerNames ?? const [],
      );
    }
    _updateMessageById(
      event.messageId,
      (msg) => msg.copyWith(reactionDetails: details),
    );
  }

  void _updateMessageById(
    int id,
    ChatMessageModel Function(ChatMessageModel) transform,
  ) {
    final idx = state.messages.indexWhere((m) => m.id == id);
    if (idx == -1) return;
    final updated = List<ChatMessageModel>.from(state.messages);
    updated[idx] = transform(updated[idx]);
    state = state.copyWith(messages: updated);
  }

  List<ChatMessageModel> _sortMessages(List<ChatMessageModel> list) {
    final copy = List<ChatMessageModel>.from(list);
    copy.sort((a, b) {
      final da = a.parsedDate;
      final db = b.parsedDate;
      if (da != null && db != null) {
        final cmp = da.compareTo(db);
        if (cmp != 0) return cmp;
      }
      if (a.id > 0 && b.id > 0) return a.id.compareTo(b.id);
      if (a.id < 0 && b.id > 0) return 1;
      if (a.id > 0 && b.id < 0) return -1;
      return b.id.compareTo(a.id);
    });
    return copy;
  }

  void clearError() => state = state.copyWith(error: null);

  void clearMessages() {
    _outgoingTypingDebounce?.cancel();
    if (_isCurrentlyTypingOut && state.currentGroupId != null) {
      _isCurrentlyTypingOut = false;
      unawaited(
        _discussService.notifyTyping(
          channelId: state.currentGroupId!,
          isTyping: false,
        ),
      );
    }
    _activeTypers.clear();
    for (final t in _typerTimers.values) {
      t.cancel();
    }
    _typerTimers.clear();
    state = GroupMessagesState();
  }

  @override
  void dispose() {
    for (final token in _activeUploadTokens.values) {
      if (!token.isCancelled) token.cancel('disposed');
    }
    _activeUploadTokens.clear();
    _msgSub?.cancel();
    _typingSub?.cancel();
    _reactionSub?.cancel();
    _updateSub?.cancel();
    _outgoingTypingDebounce?.cancel();
    for (final t in _typerTimers.values) {
      t.cancel();
    }
    super.dispose();
  }
}

final groupApiProvider = StateNotifierProvider<GroupNotifier, GroupState>((
  ref,
) {
  final groupApiService = ref.watch(groupApiServiceProvider);
  return GroupNotifier(groupApiService);
});

final groupMessagesProvider =
    StateNotifierProvider<GroupMessagesNotifier, GroupMessagesState>((ref) {
      final groupApiService = ref.watch(groupApiServiceProvider);
      final reactionRepo = ref.watch(reactionRepositoryProvider);
      return GroupMessagesNotifier(
        groupApiService,
        reactionRepository: reactionRepo,
      );
    });
