import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/network/odoo_bus_service.dart';
import '../../../../core/services/notification_service.dart';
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
      // Auto-hydrate missing partner_id from group membership list if needed
      final existingPid = await StorageService.instance.getPartnerId();
      if (existingPid == null || existingPid <= 0) {
        final myName =
            (await StorageService.instance.getUserName())?.trim().toLowerCase();
        if (myName != null && myName.isNotEmpty) {
          for (final g in groups) {
            final members = g.members;
            if (members == null) continue;
            for (final member in members) {
              if (member.partnerId > 0 &&
                  member.name.trim().toLowerCase() == myName) {
                await StorageService.instance.savePartnerId(member.partnerId);
                break;
              }
            }
          }
        }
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
  StreamSubscription<ChatMessageModel>? _directReplySub;
  StreamSubscription<OdooTypingEvent>? _typingSub;
  StreamSubscription<OdooReactionEvent>? _reactionSub;
  StreamSubscription<OdooMessageUpdateEvent>? _updateSub;
  final Map<int, CancelToken> _activeUploadTokens = {};
  final Map<int, String> _activeTypers = {};
  final Map<int, Timer> _typerTimers = {};
  Timer? _outgoingTypingDebounce;
  Timer? _outgoingTypingHeartbeat;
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

  bool? _resolveGroupIsMe(ChatMessageModel msg) {
    if (msg.isMe != null) return msg.isMe!;
    if (_myPartnerId != null && _myPartnerId! > 0 && msg.author.id > 0) {
      return msg.author.id == _myPartnerId;
    }
    final cleanMyName = _myName?.trim().toLowerCase() ?? '';
    final cleanAuthorName = msg.author.name.trim().toLowerCase();
    if (cleanMyName.isNotEmpty &&
        cleanAuthorName.isNotEmpty &&
        cleanAuthorName != 'user') {
      return cleanAuthorName == cleanMyName;
    }
    return null;
  }

  Future<void> _persistDiscoveredPartnerId(int partnerId) async {
    if (partnerId <= 0 || _myPartnerId == partnerId) return;
    _myPartnerId = partnerId;
    await _storage.savePartnerId(partnerId);
  }

  void _subscribeBus() {
    final bus = OdooBusService.instance;

    _directReplySub?.cancel();
    _directReplySub = NotificationService.onDirectReplySent.listen((msg) {
      if (!mounted) return;
      if (state.currentGroupId == null ||
          msg.channelId != state.currentGroupId) {
        return;
      }
      if (msg.author.id > 0 && (_myPartnerId == null || _myPartnerId! <= 0)) {
        unawaited(_persistDiscoveredPartnerId(msg.author.id));
      }
      addIncomingMessage(msg.copyWith(isMe: true, deliveryStatus: 'sent'));
    });

    _msgSub?.cancel();
    _msgSub = bus.incomingMessages.listen((event) {
      if (!mounted) return;
      if (state.currentGroupId == null ||
          event.channelId != state.currentGroupId) {
        return;
      }
      final resolvedIsMe = _resolveGroupIsMe(event.message);
      if (resolvedIsMe == true &&
          event.message.author.id > 0 &&
          (_myPartnerId == null || _myPartnerId! <= 0)) {
        unawaited(_persistDiscoveredPartnerId(event.message.author.id));
      }
      addIncomingMessage(
        resolvedIsMe != null
            ? event.message.copyWith(isMe: resolvedIsMe)
            : event.message,
      );
      if (resolvedIsMe == false && event.message.id > 0) {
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
        _typerTimers[event.partnerId] = Timer(const Duration(seconds: 8), () {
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
    await StorageService.reloadForBackgroundIsolate();
    await _hydrateIdentity();

    // Instant offline cache hydration + retain cached reply metadata
    final cachedReplyMetaById = <int, ChatMessageModel>{};
    final cached = await _storage.getCachedGroupMessages(channelId);
    if (cached != null && cached.isNotEmpty) {
      final cachedMsgs = ChatMessageModel.hydrateReplyQuotes(
        cached
            .whereType<Map>()
            .map((m) => ChatMessageModel.fromJson(m.cast<String, dynamic>()))
            .toList(),
      );
      for (final cm in cachedMsgs) {
        if (cm.id > 0 &&
            (cm.replyToId != null ||
                (cm.replyToText != null && cm.replyToText!.isNotEmpty))) {
          cachedReplyMetaById[cm.id] = cm;
        }
      }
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
      final rawMsgs = response.data!.messages
          .map((m) => m.toChatMessageModel(channelId: channelId))
          .toList();
      if (_myPartnerId == null || _myPartnerId! <= 0) {
        for (final m in rawMsgs) {
          if (m.isMe == true && m.author.id > 0) {
            await _persistDiscoveredPartnerId(m.author.id);
            break;
          }
        }
      }
      final msgs = ChatMessageModel.hydrateReplyQuotes(
        _sortMessages(
          rawMsgs.map((m) {
            final cachedMeta = cachedReplyMetaById[m.id];
            final withReply = cachedMeta == null
                ? m
                : m.copyWith(
                    replyToId: m.replyToId ?? cachedMeta.replyToId,
                    replyToText:
                        (m.replyToText != null && m.replyToText!.isNotEmpty)
                            ? m.replyToText
                            : cachedMeta.replyToText,
                    replyToAuthor:
                        (m.replyToAuthor != null &&
                                m.replyToAuthor!.isNotEmpty)
                            ? m.replyToAuthor
                            : cachedMeta.replyToAuthor,
                  );
            final isMe = _resolveGroupIsMe(withReply);
            return isMe != null ? withReply.copyWith(isMe: isMe) : withReply;
          }).toList(),
        ),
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
      unawaited(_enrichGroupReplyQuotesFromOdooDiscuss(channelId));
    } else {
      state = state.copyWith(
        isLoading: false,
        error: state.messages.isNotEmpty ? null : response.message,
      );
    }
  }

  Future<void> _enrichGroupReplyQuotesFromOdooDiscuss(int channelId) async {
    if (channelId <= 0 || state.messages.isEmpty) return;
    final res = await _discussService.fetchChannelMessages(
      channelId: channelId,
      limit: state.messages.length.clamp(30, 80),
    );
    if (!mounted || !res.success || res.data == null) return;
    if (state.currentGroupId != channelId) return;

    final discussById = <int, ChatMessageModel>{
      for (final m in res.data!)
        if (m.id > 0 &&
            (m.replyToId != null ||
                (m.replyToText != null && m.replyToText!.isNotEmpty) ||
                m.reactionDetails.isNotEmpty))
          m.id: m,
    };
    if (discussById.isEmpty) return;

    var changed = false;
    final patched = state.messages.map((m) {
      final d = discussById[m.id];
      if (d == null) return m;
      final nextReplyId = m.replyToId ?? d.replyToId;
      final nextReplyText =
          (m.replyToText != null && m.replyToText!.isNotEmpty)
              ? m.replyToText
              : d.replyToText;
      final nextReplyAuthor =
          (m.replyToAuthor != null && m.replyToAuthor!.isNotEmpty)
              ? m.replyToAuthor
              : d.replyToAuthor;
      final needsReactionDetails =
          d.reactionDetails.isNotEmpty &&
          (m.reactionDetails.isEmpty ||
              m.reactionDetails.values.any((r) => r.partnerIds.isEmpty));
      if (nextReplyId != m.replyToId ||
          nextReplyText != m.replyToText ||
          nextReplyAuthor != m.replyToAuthor ||
          needsReactionDetails) {
        changed = true;
        return m.copyWith(
          replyToId: nextReplyId,
          replyToText: nextReplyText,
          replyToAuthor: nextReplyAuthor,
          reactionDetails: needsReactionDetails ? d.reactionDetails : null,
        );
      }
      return m;
    }).toList();

    if (!changed) return;
    final hydrated = ChatMessageModel.hydrateReplyQuotes(patched);
    state = state.copyWith(messages: hydrated);
    unawaited(
      _storage.cacheGroupMessages(
        channelId,
        hydrated.map((m) => m.toJson()).toList(),
      ),
    );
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
    final resolvedIncomingIsMe = _resolveGroupIsMe(msg);
    final normalizedMsg = resolvedIncomingIsMe != null && msg.isMe == null
        ? msg.copyWith(isMe: resolvedIncomingIsMe)
        : msg;

    final existingIdx = state.messages.indexWhere(
      (m) => m.id == normalizedMsg.id,
    );
    if (existingIdx != -1) {
      final existing = state.messages[existingIdx];
      final updated = List<ChatMessageModel>.from(state.messages);
      final upgradedAuthor =
          (existing.author.id <= 0 && normalizedMsg.author.id > 0) ||
                  (existing.author.name == 'User' &&
                      normalizedMsg.author.name.isNotEmpty &&
                      normalizedMsg.author.name != 'User')
              ? normalizedMsg.author
              : existing.author;
      bool? upgradedIsMe;
      if (existing.isMe == true || normalizedMsg.isMe == true) {
        upgradedIsMe = true;
      } else if (existing.author.id <= 0 && upgradedAuthor.id > 0) {
        upgradedIsMe = _resolveGroupIsMe(
          existing.copyWith(author: upgradedAuthor),
        );
      } else {
        upgradedIsMe = existing.isMe ?? normalizedMsg.isMe;
      }
      updated[existingIdx] = existing.copyWith(
        body: normalizedMsg.body.isNotEmpty ? normalizedMsg.body : existing.body,
        author: upgradedAuthor,
        isMe: upgradedIsMe,
        replyToId: existing.replyToId ?? normalizedMsg.replyToId,
        replyToText:
            (existing.replyToText != null && existing.replyToText!.isNotEmpty)
                ? existing.replyToText
                : normalizedMsg.replyToText,
        replyToAuthor:
            (existing.replyToAuthor != null &&
                    existing.replyToAuthor!.isNotEmpty)
                ? existing.replyToAuthor
                : normalizedMsg.replyToAuthor,
        attachments: normalizedMsg.attachments.isNotEmpty
            ? normalizedMsg.attachments
            : existing.attachments,
        reactionDetails: normalizedMsg.reactionDetails.isNotEmpty
            ? normalizedMsg.reactionDetails
            : existing.reactionDetails,
        deliveryStatus: existing.deliveryStatus == 'sending'
            ? 'sent'
            : existing.deliveryStatus,
      );
      final hydratedExisting = ChatMessageModel.hydrateReplyQuotes(updated);
      state = state.copyWith(messages: hydratedExisting);
      if (state.currentGroupId != null) {
        unawaited(
          _storage.cacheGroupMessages(
            state.currentGroupId!,
            hydratedExisting.map((m) => m.toJson()).toList(),
          ),
        );
      }
      return;
    }

    final optimisticIdx = state.messages.indexWhere(
      (m) =>
          m.id < 0 &&
          m.isMe == true &&
          m.cleanBody == normalizedMsg.cleanBody &&
          m.attachments.length == normalizedMsg.attachments.length,
    );

    List<ChatMessageModel> updated;
    if (optimisticIdx != -1) {
      final opt = state.messages[optimisticIdx];
      updated = List<ChatMessageModel>.from(state.messages);
      updated[optimisticIdx] = normalizedMsg.copyWith(
        isMe: true,
        deliveryStatus: 'sent',
        replyToText: normalizedMsg.replyToText ?? opt.replyToText,
        replyToAuthor: normalizedMsg.replyToAuthor ?? opt.replyToAuthor,
        replyToId: normalizedMsg.replyToId ?? opt.replyToId,
        attachments: normalizedMsg.attachments.isNotEmpty
            ? normalizedMsg.attachments
            : opt.attachments,
        clearUploadProgress: true,
      );
    } else {
      updated = [...state.messages, normalizedMsg];
    }

    updated = ChatMessageModel.hydrateReplyQuotes(_sortMessages(updated));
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
      _outgoingTypingHeartbeat?.cancel();
      _outgoingTypingHeartbeat = Timer.periodic(const Duration(seconds: 4), (_) {
        if (_isCurrentlyTypingOut && state.currentGroupId != null) {
          unawaited(
            _discussService.notifyTyping(
              channelId: state.currentGroupId!,
              isTyping: true,
            ),
          );
        }
      });
    }

    _outgoingTypingDebounce?.cancel();
    if (hasText) {
      _outgoingTypingDebounce = Timer(const Duration(seconds: 4), () {
        _outgoingTypingHeartbeat?.cancel();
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
      _outgoingTypingHeartbeat?.cancel();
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
    final activeGroupId = state.currentGroupId;
    if (event.channelId != null &&
        event.channelId! > 0 &&
        activeGroupId != null &&
        event.channelId != activeGroupId) {
      return; // Prevent cross-channel reaction leaks
    }

    final idx = state.messages.indexWhere((m) => m.id == event.messageId);
    if (idx == -1) return;

    _updateMessageById(
      event.messageId,
      (msg) => ReactionRepository.applyRealtimeReactionEvent(
        message: msg,
        event: event,
      ),
    );

    if (activeGroupId != null) {
      unawaited(
        _storage.cacheGroupMessages(
          activeGroupId,
          state.messages.map((m) => m.toJson()).toList(),
        ),
      );
    }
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
    _directReplySub?.cancel();
    _typingSub?.cancel();
    _reactionSub?.cancel();
    _updateSub?.cancel();
    _outgoingTypingDebounce?.cancel();
    _outgoingTypingHeartbeat?.cancel();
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
